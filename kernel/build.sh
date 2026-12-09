#!/usr/bin/env bash
set -euo pipefail

# Cross-compile mainline SDM660 kernel, Clover 8-inch LTE DTB, and signed modules from source.
# Usage: kernel/build.sh <workspace> <output-dir>

repo_root=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
# shellcheck source=../config/versions.env
source "$repo_root/config/versions.env"

workspace=$(realpath -- "${1:?pass workspace containing downloads/}")
output=$(realpath -m -- "${2:?pass output directory for kernel artifacts}")
disable_touch=${CLOVER_DISABLE_TOUCH:-no}
scratch_root=${CLOVER_BUILD_ROOT:-/var/tmp/clover-build}
jobs=${CLOVER_JOBS:-$(nproc)}
if (( jobs > 8 )); then jobs=8; fi

case "$disable_touch" in yes|no) ;; *) echo "CLOVER_DISABLE_TOUCH must be yes or no" >&2; exit 2 ;; esac

archive="$workspace/downloads/$LINUX_ARCHIVE"
test -f "$archive" || { echo "Missing $archive; run make fetch first." >&2; exit 1; }
printf '%s  %s\n' "$LINUX_SHA256" "$archive" | sha256sum -c -

command -v aarch64-linux-gnu-gcc >/dev/null
command -v fdtget >/dev/null
command -v zstd >/dev/null

unset MAKEFLAGS MFLAGS GNUMAKEFLAGS KCONFIG_CONFIG LOCALVERSION
mkdir -p "$scratch_root" "$(dirname -- "$output")"
stage=$(mktemp -d "$scratch_root/kernel.XXXXXX")
publish=$(mktemp -d "$(dirname -- "$output")/.kernel-out.XXXXXX")
cleanup() {
    rm -rf "$publish" "$stage"
}
trap cleanup EXIT

echo "[kernel] Extracting $LINUX_ARCHIVE into $stage (jobs=$jobs)..."
tar -xf "$archive" -C "$stage"
src="$stage/linux-$LINUX_REV"
kbuild="$stage/kbuild"
mkdir -p "$kbuild"

echo "[kernel] Applying patch series..."
while IFS= read -r line; do
    [[ -z $line || $line == \#* ]] && continue
    patch_file="$repo_root/kernel/$line"
    if [[ $line == patches/iio/qcom-smgr-buffer-scan.patch ]]; then
        git -C "$src" apply --recount "$patch_file"
    else
        git -C "$src" apply "$patch_file"
    fi
done < "$repo_root/kernel/series"

if [[ $disable_touch == yes ]]; then
    echo "[kernel] Applying optional DT patch: clover-disable-touch.patch"
    git -C "$src" apply "$repo_root/kernel/patches/input/clover-disable-touch.patch"
fi

board_dts="$src/arch/arm64/boot/dts/qcom/sdm660-xiaomi-clover.dts"
cat "$repo_root/kernel/dts/clover-speakers.dtsi" \
    "$repo_root/kernel/dts/clover-status-led.dtsi" \
    "$repo_root/kernel/dts/clover-cpufreq.dtsi" >> "$board_dts"

build=(make -C "$src" O="$kbuild" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-)
"${build[@]}" sdm660_defconfig

# Merge declarative Kconfig fragment and append apparmor to LSM list
"$src/scripts/kconfig/merge_config.sh" -m -O "$kbuild" "$kbuild/.config" "$repo_root/kernel/config/clover.fragment"
config_tool=("$src/scripts/config" --file "$kbuild/.config")
lsms=$("${config_tool[@]}" --state LSM)
if [[ ",$lsms," != *,apparmor,* ]]; then
    "${config_tool[@]}" --set-str LSM "${lsms%,bpf},apparmor,bpf"
fi
"${build[@]}" olddefconfig

for opt in CONFIG_SECURITY_APPARMOR=y CONFIG_SECURITY_NETWORK=y CONFIG_SECURITYFS=y \
           CONFIG_AUDIT=y CONFIG_SWAP=y CONFIG_ZRAM=y \
           CONFIG_QCOM_CPR3=y CONFIG_QCOM_SPM=y CONFIG_ARM_QCOM_CPUFREQ_HW=y; do
    grep -qx "$opt" "$kbuild/.config" || { echo "Missing required kconfig: $opt" >&2; exit 1; }
done
grep -q '^CONFIG_LSM=".*[,\"]apparmor[,\"]' "$kbuild/.config"

dtb="sdm660-xiaomi-clover.dtb"
echo "[kernel] Building $dtb, Image.gz, and modules..."
"${build[@]}" -j"$jobs" "qcom/$dtb" Image.gz modules

compiled_dtb="$kbuild/arch/arm64/boot/dts/qcom/$dtb"
test "$(fdtget -t s "$compiled_dtb" / compatible)" = "xiaomi,clover-lte qcom,sdm660"
test "$(fdtget -t s "$compiled_dtb" /soc@0/spmi@800f000/pmic@3/pwm/led@3 linux,default-trigger)" = "qcom-battery-charging-or-full"
test "$(fdtget -t s "$compiled_dtb" /soc@0/cpufreq@179c1000 compatible)" = "qcom,sdm660-cpufreq-hw"
test "$(fdtget -t s "$compiled_dtb" /soc@0/power-controller@179c8000 compatible)" = "qcom,sdm660-cprh qcom,cprh"
for codec in 4c 4e; do
    test "$(fdtget -t s "$compiled_dtb" "/soc@0/i2c@c1b6000/audio-codec@$codec" compatible)" = "ti,tas2557"
done

actual_release=$(cat "$kbuild/include/config/kernel.release")
test "$actual_release" = "$LINUX_RELEASE" || {
    echo "Unexpected kernel release: $actual_release (expected $LINUX_RELEASE)" >&2
    exit 1
}

"${build[@]}" -j"$jobs" INSTALL_MOD_PATH="$stage/modules" INSTALL_MOD_STRIP=1 modules_install
moddir="$stage/modules/lib/modules/$actual_release"
for driver in panel-novatek-nt51021 msm venus-enc venus-dec ath10k_core ath10k_snoc \
              qcom_smgr qcom_smgr_accel qcom_smgr_gyro qcom_smgr_mag qcom_smgr_pressure qcom_smgr_prox; do
    mod=$(find "$moddir/kernel" -name "$driver.ko*" -print -quit)
    test -n "$mod" || { echo "Missing expected module: $driver" >&2; exit 1; }
done

install -m 0644 "$kbuild/arch/arm64/boot/Image.gz" "$publish/Image-$actual_release.gz"
install -m 0644 "$compiled_dtb" "$publish/$dtb"
install -m 0644 "$kbuild/.config" "$publish/config-$actual_release"
tar -C "$stage/modules" --exclude="./lib/modules/$actual_release/build" \
    --exclude="./lib/modules/$actual_release/source" \
    -czf "$publish/modules-$actual_release.tar.gz" ./lib/modules

printf 'revision=%s\nrelease=%s\ndisable_touch=%s\n' "$LINUX_REV" "$actual_release" "$disable_touch" > "$publish/KERNEL-PROFILE"
(
    cd "$publish"
    sha256sum "Image-$actual_release.gz" "$dtb" "config-$actual_release" "modules-$actual_release.tar.gz" KERNEL-PROFILE > KERNEL-SHA256SUMS
    sha256sum -c KERNEL-SHA256SUMS
)

rm -rf "$output"
mv -T "$publish" "$output"
echo "[kernel] Built kernel artifacts in $output"
