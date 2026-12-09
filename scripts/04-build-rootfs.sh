#!/usr/bin/env bash
set -euo pipefail

# Reproducibly build a clean from-scratch Ubuntu 24.04 ARM64 rootfs for Xiaomi Mi Pad 4 (clover LTE).
# Integrates both patched Mesa stacks (Ubuntu 25.2.8 + Nix 26.3.1 MR !45483), Venus VA-API driver,
# Hyprland + HyprYou default desktop (Labwc fallback), and zero hacky wrapper daemons.
#
# Usage: scripts/04-build-rootfs.sh <workspace> <kernel-dir> <admin-user> <ssh-ed25519-pubkey>

repo_root=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
# shellcheck source=../config/versions.env
source "$repo_root/config/versions.env"

workspace=$(realpath -- "${1:?pass workspace containing downloads/ and artifacts/}")
kernel_dir=$(realpath -- "${2:?pass built kernel artifact directory}")
admin=${3:?pass SSH admin username}
pubkey=$(realpath -- "${4:?pass Ed25519 SSH public key file}")

target=${CLOVER_ROOT_TARGET:-emmc}
size_gib=${CLOVER_ROOT_SIZE_GIB:-12}
install_chrome=${CLOVER_INSTALL_CHROME:-yes}
usb_gadget=${CLOVER_USB_GADGET:-yes}
local_firmware=${CLOVER_LOCAL_FIRMWARE:-}
wifi_profile=${CLOVER_DEFAULT_WIFI_PROFILE:-}
wallpaper=${CLOVER_WALLPAPER:-$repo_root/assets/wallpapers/blue-archive-mela-arona.jpg}

hypryou_dir=${CLOVER_HYPRYOU_DIR:-$workspace/artifacts/hypryou-nix}
mesa_ubuntu_dir=${CLOVER_MESA_UBUNTU_DIR:-$workspace/artifacts/mesa-ubuntu}
vaapi_dir=${CLOVER_VAAPI_DIR:-$workspace/artifacts/qcom-va-driver}
wifi_daemons_dir=${CLOVER_WIFI_DAEMONS_DIR:-$workspace/artifacts/wifi-daemons}
sensor_proxy_dir=${CLOVER_SENSOR_PROXY_DIR:-$workspace/artifacts/iio-sensor-proxy}

test "$(id -u)" = 0 || { echo "Run 04-build-rootfs.sh as root (inside WSL/Linux)." >&2; exit 2; }
[[ $target =~ ^(emmc|sd)$ ]] || { echo "CLOVER_ROOT_TARGET must be emmc or sd" >&2; exit 2; }
[[ $admin =~ ^[a-z][a-z0-9_-]{0,30}$ && $admin != root && $admin != desktop ]]
[[ $size_gib =~ ^([8-9]|1[0-9]|2[0-4])$ ]]

# Verify mandatory inputs
ssh-keygen -lf "$pubkey" >/dev/null
grep -Eq '^ssh-ed25519 [A-Za-z0-9+/=]+( |$)' "$pubkey"
printf '%s  %s\n' "$UBUNTU_BASE_SHA256" "$workspace/downloads/$UBUNTU_BASE_ARCHIVE" | sha256sum -c -
(cd "$kernel_dir" && sha256sum -c KERNEL-SHA256SUMS)
(cd "$hypryou_dir" && sha256sum -c HYPRYOU-RUNTIME-SHA256SUMS)
(cd "$mesa_ubuntu_dir" && sha256sum -c SHA256SUMS)
(cd "$vaapi_dir" && sha256sum -c SHA256SUMS)
test -s "$workspace/downloads/PUBLIC-FIRMWARE-SHA256SUMS"

out_dir="$workspace/artifacts/rootfs-$target"
mkdir -p "$(dirname -- "$out_dir")"
stage=$(mktemp -d "${CLOVER_BUILD_ROOT:-/var/tmp}/clover-rootfs.XXXXXX")
publish=$(mktemp -d "$(dirname -- "$out_dir")/.rootfs-$target.XXXXXX")
root="$stage/root"
root_uuid=$(cat /proc/sys/kernel/random/uuid)

cleanup() {
    if mountpoint -q "$root/proc"; then umount "$root/proc" || true; fi
    if mountpoint -q "$root/dev";  then umount "$root/dev"  || true; fi
    rm -rf "$stage" "$publish"
}
trap cleanup EXIT

mkdir -p "$root"
chmod 0755 "$root"
tar --numeric-owner -xzf "$workspace/downloads/$UBUNTU_BASE_ARCHIVE" -C "$root"
install -d -m 0755 "$root/dev" "$root/proc" "$root/run" "$root/run/sshd"
mount --bind /dev "$root/dev"
mount -t proc proc "$root/proc"
install -m 0644 -T /etc/resolv.conf "$root/etc/resolv.conf"
printf '#!/bin/sh\nexit 101\n' > "$root/usr/sbin/policy-rc.d"
chmod 0755 "$root/usr/sbin/policy-rc.d"

inside=(chroot "$root" env DEBIAN_FRONTEND=noninteractive)
test "$("${inside[@]}" dpkg --print-architecture)" = arm64

if [[ -n ${UBUNTU_PORTS_MIRROR:-} && -f $root/etc/apt/sources.list.d/ubuntu.sources ]]; then
    sed -i "s|http://ports.ubuntu.com/ubuntu-ports|${UBUNTU_PORTS_MIRROR}|g" "$root/etc/apt/sources.list.d/ubuntu.sources"
fi

"${inside[@]}" apt-get -o Acquire::Retries=2 update
packages=(
    systemd-sysv systemd-timesyncd systemd-resolved systemd-zram-generator
    udev dbus sudo openssh-server apparmor kmod iproute2 ca-certificates
    network-manager wpasupplicant iw bluez alsa-utils alsa-ucm-conf
    pipewire-audio dbus-user-session libpam-systemd
    greetd labwc alacritty foot waybar wofi thunar swaybg mako-notifier
    adwaita-icon-theme swayidle wlopm upower iio-sensor-proxy
    libgl1-mesa-dri libegl-mesa0 libgbm1 mesa-libgallium libva2 libva-drm2
    fonts-dejavu-core fonts-noto-cjk fonts-noto-color-emoji
    gstreamer1.0-tools gstreamer1.0-gl gstreamer1.0-plugins-base
    gstreamer1.0-plugins-good gstreamer1.0-plugins-bad
    docker.io docker-compose-v2 qrtr-tools rmtfs
)
"${inside[@]}" apt-get -o Acquire::Retries=2 install -y --no-install-recommends "${packages[@]}"

# 1. Install patched Ubuntu Mesa 25.2.8 (+clover1 A512 blit backport) cleanly via dpkg
echo "[rootfs] Installing patched Ubuntu Mesa 25.2.8 (${UBUNTU_MESA_VERSION}${UBUNTU_MESA_LOCAL_SUFFIX})..."
mesa_version="${UBUNTU_MESA_VERSION}${UBUNTU_MESA_LOCAL_SUFFIX}"
mesa_debs=()
install -d -m 0700 "$root/tmp/clover-debs"
while IFS=$'\t' read -r status pkg src _; do
    [[ $status == ii* && $src == mesa ]] || continue
    name=${pkg%:arm64}
    arch=$(dpkg-query --admindir="$root/var/lib/dpkg" -W -f='${Architecture}' "$pkg")
    deb="${name}_${mesa_version}_${arch}.deb"
    test -f "$mesa_ubuntu_dir/$deb" || { echo "Missing patched Mesa package: $deb" >&2; exit 1; }
    install -m 0644 "$mesa_ubuntu_dir/$deb" "$root/tmp/clover-debs/$deb"
    mesa_debs+=("/tmp/clover-debs/$deb")
done < <(dpkg-query --admindir="$root/var/lib/dpkg" -W -f='${db:Status-Abbrev}\t${binary:Package}\t${source:Package}\t${Version}\n')
[[ ${#mesa_debs[@]} -ge 4 ]]
"${inside[@]}" dpkg -i "${mesa_debs[@]}"
"${inside[@]}" dpkg --audit
rm -rf "$root/tmp/clover-debs"

# 2. Install optional patched iio-sensor-proxy .deb (cleanly replaces upstream package, no systemd drop-in!)
if [[ -d $sensor_proxy_dir && -f $sensor_proxy_dir/SHA256SUMS ]]; then
    (cd "$sensor_proxy_dir" && sha256sum -c SHA256SUMS)
    install -d -m 0700 "$root/tmp/clover-debs"
    cp "$sensor_proxy_dir"/iio-sensor-proxy_*.deb "$root/tmp/clover-debs/"
    "${inside[@]}" dpkg -i /tmp/clover-debs/iio-sensor-proxy_*.deb
    rm -rf "$root/tmp/clover-debs"
fi

# 3. Install Qualcomm Venus VA-API driver (H.264 encode + decode)
install -D -m 0644 "$vaapi_dir/msm_drv_video.so" "$root/usr/lib/aarch64-linux-gnu/dri/msm_drv_video.so"
install -D -m 0644 "$vaapi_dir/LICENSE" "$root/usr/local/share/doc/clover-vaapi/LICENSE"

# 4. Install unified Hyprland + patched Mesa 26.3.1 (MR !45483) + HyprYou Nix closure
echo "[rootfs] Installing unified Hyprland + patched Mesa 26.3.1 + HyprYou runtime..."
runtime="$root/opt/clover-hypryou"
install -d -m 0755 "$runtime"
tar --no-same-owner -xzf "$hypryou_dir/hypryou-mesa-runtime.tar.gz" -C "$runtime"
for comp in hyprland mesa hypryou; do
    store_path=$(cat "$hypryou_dir/$comp.path")
    [[ $store_path =~ ^/nix/store/[0-9a-z]{32}-[a-zA-Z0-9._+-]+$ ]]
    test -d "$runtime$store_path"
    install -m 0644 "$hypryou_dir/$comp.path" "$runtime/$comp.path"
done
install -m 0644 "$hypryou_dir/HYPRYOU-RUNTIME-SHA256SUMS" "$runtime/HYPRYOU-RUNTIME-SHA256SUMS"
ln -sfn /opt/clover-hypryou/nix "$root/nix"
if [[ -f $wallpaper ]]; then
    install -m 0644 "$wallpaper" "$runtime/default-wallpaper.jpg"
fi

# 5. Users, SSH, sudo, hostname
"${inside[@]}" useradd -m -s /bin/bash "$admin"
"${inside[@]}" useradd -m -s /bin/bash -G sudo,video,input,render desktop
"${inside[@]}" install -d -m 0700 -o "$admin" -g "$admin" "/home/$admin/.ssh"
install -m 0600 "$pubkey" "$root/home/$admin/.ssh/authorized_keys"
"${inside[@]}" chown "$admin:$admin" "/home/$admin/.ssh/authorized_keys"
printf '%s ALL=(ALL:ALL) NOPASSWD: ALL\n' "$admin" > "$root/etc/sudoers.d/90-clover-admin"
chmod 0440 "$root/etc/sudoers.d/90-clover-admin"
printf 'PasswordAuthentication no\nKbdInteractiveAuthentication no\nPermitRootLogin no\nAllowUsers %s\n' "$admin" \
    > "$root/etc/ssh/sshd_config.d/10-clover.conf"
chmod 0644 "$root/etc/ssh/sshd_config.d/10-clover.conf"
printf '%s\n' "$CLOVER_HOSTNAME" > "$root/etc/hostname"
printf '127.0.0.1 localhost\n127.0.1.1 %s\n::1 localhost ip6-localhost ip6-loopback\n' "$CLOVER_HOSTNAME" > "$root/etc/hosts"

# 6. Apply declarative rootfs/ overlay (configs, UCM2, session scripts, Labwc fallback)
# Use --no-preserve=mode,ownership so builds from WSL/NTFS (/mnt/g) never leak uid=1000 or 0777 permissions.
echo "[rootfs] Applying declarative rootfs overlay..."
cp -r --no-preserve=mode,ownership "$repo_root/rootfs/etc/." "$root/etc/"
cp -r --no-preserve=mode,ownership "$repo_root/rootfs/usr/." "$root/usr/"
chown -R 0:0 "$root/etc/sudoers.d" "$root/etc/systemd" "$root/etc/NetworkManager" "$root/etc/udev" \
    "$root/etc/wireplumber" "$root/etc/greetd" "$root/etc/xdg" "$root/etc/skel" \
    "$root/usr/local" "$root/usr/share/alsa/ucm2"
chmod 0755 "$root/etc/sudoers.d" "$root/etc/systemd/system/greetd.service.d"
find "$root/etc/systemd" "$root/etc/NetworkManager/conf.d" "$root/etc/udev/rules.d" \
     "$root/etc/wireplumber" "$root/etc/greetd" "$root/etc/xdg" "$root/usr/share/alsa/ucm2" \
     -type f -exec chmod 0644 {} +
chmod 0440 "$root/etc/sudoers.d/90-clover-admin" "$root/etc/sudoers.d/93-clover-desktop-admin"
chmod 0755 "$root/usr/local/bin/clover-"* "$root/usr/local/sbin/clover-"*
cp -r --no-preserve=mode,ownership "$repo_root/rootfs/etc/skel/.config" "$root/home/desktop/"
"${inside[@]}" chown -R desktop:desktop /home/desktop/.config

# Match distro greetd user name cleanly
greeter=$(getent passwd _greetd >/dev/null 2>&1 && echo _greetd || echo greeter)
if chroot "$root" id _greetd >/dev/null 2>&1; then greeter=_greetd; else greeter=greeter; fi
sed -i "s/\"_greetd\"/\"$greeter\"/" "$root/etc/greetd/config.toml"

# 7. Optional Google Chrome ARM64 (without FD_MESA_DEBUG=noblit!)
if [[ $install_chrome == yes ]]; then
    if [[ -n ${CLOVER_CHROME_DEB:-} && -f ${CLOVER_CHROME_DEB} ]]; then
        echo "[rootfs] Installing Google Chrome ARM64 from local .deb..."
        install -m 0644 "$CLOVER_CHROME_DEB" "$root/tmp/clover-chrome.deb"
        "${inside[@]}" apt-get -o Acquire::Retries=2 install -y --no-install-recommends /tmp/clover-chrome.deb
        rm -f "$root/tmp/clover-chrome.deb"
    else
        echo "[rootfs] Installing Google Chrome ARM64 from official repo..."
        curl --fail --location --retry 2 --proto '=https' \
            https://dl.google.com/linux/linux_signing_key.pub -o "$stage/google.asc"
        fpr=$(gpg --batch --show-keys --with-colons "$stage/google.asc" |
            awk -F: '$1 == "pub" { keys++ } $1 == "fpr" && !first++ { print $10 } END { if (keys != 1) exit 1 }')
        test "$fpr" = "$GOOGLE_CHROME_GPG_FPR"
        gpg --batch --dearmor < "$stage/google.asc" > "$stage/google.gpg"
        install -D -m 0644 "$stage/google.gpg" "$root/usr/share/keyrings/clover-google-chrome.gpg"
        printf '%s\n' 'deb [arch=arm64 signed-by=/usr/share/keyrings/clover-google-chrome.gpg] https://dl.google.com/linux/chrome/deb/ stable main' \
            > "$root/etc/apt/sources.list.d/clover-google-chrome.list"
        printf '%s\n' 'repo_add_once="false"' 'repo_reenable_on_distupgrade="false"' > "$root/etc/default/google-chrome"
        "${inside[@]}" apt-get -o Acquire::Retries=2 update
        "${inside[@]}" apt-get -o Acquire::Retries=2 install -y --no-install-recommends google-chrome-stable
    fi
fi

# 8. Kernel modules and firmware
echo "[rootfs] Installing kernel modules and firmware..."
install -d -m 0755 "$root/usr/lib/modules" "$root/usr/lib/firmware"
tar --no-same-owner --strip-components=3 -xzf "$kernel_dir/modules-$LINUX_RELEASE.tar.gz" -C "$root/usr/lib/modules"
test -s "$root/usr/lib/modules/$LINUX_RELEASE/modules.dep"

# Public redistributable firmware
cp -r --no-preserve=mode,ownership "$workspace/downloads/firmware/." "$root/usr/lib/firmware/"
install -d -m 0755 "$root/usr/local/share/doc/clover-firmware"
cp -r --no-preserve=mode,ownership "$workspace/downloads/firmware-licenses/." "$root/usr/local/share/doc/clover-firmware/"

# Optional private device-extracted firmware (modem/venus/speakers/sensors/ath10k board-2.bin)
if [[ -n $local_firmware ]]; then
    test -d "$local_firmware"
    cp -r --no-preserve=mode,ownership "$local_firmware/." "$root/usr/lib/firmware/"
fi
chown -R 0:0 "$root/usr/lib/firmware" "$root/usr/local/share/doc/clover-firmware"
if [[ -s "$root/usr/lib/firmware/venus.mdt" && ! -e "$root/usr/lib/firmware/qcom/venus-4.4/venus.mdt" ]]; then
    install -d -m 0755 "$root/usr/lib/firmware/qcom/venus-4.4"
    for blob in venus.{mdt,b00,b01,b02,b03,b04}; do
        test -s "$root/usr/lib/firmware/$blob"
        ln -s "../../$blob" "$root/usr/lib/firmware/qcom/venus-4.4/$blob"
    done
fi
if [[ -s "$root/usr/lib/firmware/qcom/sensors/sns.reg-xiaomi,clover-lte" ]]; then
    install -d -m 0755 "$root/etc/modules-load.d"
    printf 'qcom_sns_reg\nqcom_smgr\n' > "$root/etc/modules-load.d/clover-sensors.conf"
fi

# 9. Filesystem table & standard Qualcomm Wi-Fi helpers (no custom shell polling!)
printf 'UUID=%s / ext4 defaults,noatime 0 1\n' "$root_uuid" > "$root/etc/fstab"
if [[ -d $wifi_daemons_dir && -f $wifi_daemons_dir/SHA256SUMS ]]; then
    (cd "$wifi_daemons_dir" && sha256sum -c SHA256SUMS)
    install -d -m 0755 "$root/lib/firmware/qcom/modem"
    printf 'PARTLABEL=modem /lib/firmware/qcom/modem vfat ro,nofail,nodev,nosuid,noexec 0 0\n' >> "$root/etc/fstab"
    install -D -m 0755 "$wifi_daemons_dir/tqftpserv"   "$root/usr/local/libexec/tqftpserv"
    install -D -m 0755 "$wifi_daemons_dir/diag-router" "$root/usr/local/libexec/diag-router"
    install -D -m 0644 "$repo_root/rootfs/opt/clover-optional/wifi/tqftpserv.service"   "$root/etc/systemd/system/tqftpserv.service"
    install -D -m 0644 "$repo_root/rootfs/opt/clover-optional/wifi/diag-router.service" "$root/etc/systemd/system/diag-router.service"
    install -D -m 0644 "$repo_root/rootfs/opt/clover-optional/wifi/rmtfs-dropin.conf"   "$root/etc/systemd/system/rmtfs.service.d/10-clover.conf"
    install -d -m 0755 "$root/etc/modules-load.d"
    printf 'qcom_q6v5_mss\nath10k_snoc\n' > "$root/etc/modules-load.d/clover-wifi.conf"
    systemctl --root="$root" enable rmtfs.service tqftpserv.service diag-router.service
fi
if [[ -n $wifi_profile ]]; then
    test -f "$wifi_profile"
    install -D -m 0600 "$wifi_profile" "$root/etc/NetworkManager/system-connections/$(basename -- "$wifi_profile")"
fi

# 10. Optional minimal USB Ethernet gadget (IP managed by systemd-networkd)
if [[ $usb_gadget == yes ]]; then
    install -D -m 0755 "$repo_root/rootfs/opt/clover-optional/usb-gadget/clover-usb-gadget"         "$root/usr/local/sbin/clover-usb-gadget"
    install -D -m 0644 "$repo_root/rootfs/opt/clover-optional/usb-gadget/clover-usb-gadget.service" "$root/etc/systemd/system/clover-usb-gadget.service"
    systemctl --root="$root" enable clover-usb-gadget.service systemd-networkd.service
fi

# Enable standard system services
systemctl --root="$root" enable ssh.service NetworkManager.service \
    systemd-resolved.service systemd-timesyncd.service apparmor.service docker.service greetd.service
systemctl --root="$root" set-default graphical.target

# Record root & kernel identity markers
sha256sum "$kernel_dir/KERNEL-SHA256SUMS" | awk '{print $1}' > "$root/etc/clover-kernel-id"
printf '%s\n' "${root_uuid//-/}" > "$root/etc/clover-root-uuid"
printf '%s\n' "$LINUX_RELEASE"   > "$root/etc/clover-release"

# Final offline sanity checks inside rootfs
"${inside[@]}" /usr/sbin/sshd -t
"${inside[@]}" visudo -c
test "$(stat -c '%u:%a' "$root/usr/bin/sudo")" = 0:4755
ssh-keygen -lf "$root/etc/ssh/ssh_host_ed25519_key.pub" | awk '{print $2}' > "$publish/SSH-HOST-FINGERPRINT"
"${inside[@]}" dpkg-query -W -f='${binary:Package}\t${Version}\n' > "$publish/PACKAGES.tsv"
"${inside[@]}" apt-get clean
unlink "$root/usr/sbin/policy-rc.d"
ln -sfn /run/systemd/resolve/stub-resolv.conf "$root/etc/resolv.conf"
"${inside[@]}" /sbin/ldconfig -X
"${inside[@]}" /usr/lib/systemd/systemd-update-done
umount "$root/proc"
umount "$root/dev"

# Pack ext4 image & zstd archive
img_name="clover-${target}.ext4"
img="$stage/$img_name"
label=$( [[ $target == sd ]] && echo clover-sd || echo clover-emmc )
echo "[rootfs] Creating ${size_gib}G ext4 image ($img_name, UUID=$root_uuid)..."
truncate -s "${size_gib}G" "$img"
mke2fs -q -t ext4 -F -L "$label" -U "$root_uuid" -O ^orphan_file,^metadata_csum_seed -d "$root" "$img"
e2fsck -fn "$img"
zstd -q -T4 -3 -o "$publish/${img_name}.zst" "$img"
zstd -q -t "$publish/${img_name}.zst"

printf '%s\n' "$root_uuid" > "$publish/ROOTFS-UUID"
install -m 0644 "$kernel_dir/KERNEL-SHA256SUMS" "$publish/KERNEL-SHA256SUMS"
(
    cd "$publish"
    sha256sum "${img_name}.zst" ROOTFS-UUID PACKAGES.tsv SSH-HOST-FINGERPRINT KERNEL-SHA256SUMS > ROOTFS-SHA256SUMS
    sha256sum -c ROOTFS-SHA256SUMS
)

rm -rf "$out_dir"
mv -T "$publish" "$out_dir"
echo "[rootfs] Built clean $target rootfs in $out_dir (UUID=$root_uuid)"
