#!/bin/sh
set -eu

test "$(id -u)" -eq 0
candidate=${1:?pass the verified candidate module path}
expected=${2:?pass the candidate SHA-256}
profile=${3:?pass a non-autoconnect Wi-Fi profile}
stock=${4:?pass the baseline module SHA-256 from the build host}
candidate_debug=${5:-0}
case "$candidate_debug" in 0|2) ;; *) exit 2 ;; esac
test "$(uname -r)" = 7.2.15-sdm660
printf '%s  %s\n' "$stock" "$(modinfo -n ath10k_core)" | sha256sum -c -
printf '%s  %s\n' "$expected" "$candidate" | sha256sum -c -
test "$(nmcli -g connection.autoconnect con show "$profile")" = no
test "$(nmcli -g 802-11-wireless-security.psk-flags con show "$profile")" = 2
test "$(nmcli radio wifi)" = enabled
test "$(nmcli -g GENERAL.STATE device show wlan0 | cut -d ' ' -f 1)" = 30
systemctl is-active --quiet clover-tftp-v2
systemctl is-active --quiet clover-diag-v2
systemctl is-active --quiet clover-rmtfs-v2

trace=/sys/kernel/tracing
group=clover_bundle_$$
instance=$trace/instances/$group
secret=$(mktemp /run/clover-auth.XXXXXX)
reload=0

clear_probes() {
    if [ -d "$instance" ]; then
        printf '0\n' > "$instance/tracing_on"
        if [ -d "$instance/events/$group" ]; then
            printf '0\n' > "$instance/events/$group/enable"
        fi
        rmdir "$instance"
    fi
    for event in single bundle tx_complete; do
        if [ -d "$trace/events/$group/$event" ]; then
            printf '%s\n' "-:$group/$event" >> "$trace/kprobe_events"
        fi
    done
}

remove_wifi_modules() {
    nmcli radio wifi off || return
    if [ -d /sys/module/ath10k_snoc ]; then rmmod ath10k_snoc || return; fi
    if [ -d /sys/module/ath10k_core ]; then rmmod ath10k_core || return; fi
}

cleanup() {
    set +e
    rm -f "$secret"
    clear_probes
    if [ "$reload" -eq 1 ]; then
        remove_wifi_modules && modprobe ath10k_snoc || printf 'Could not restore stock Wi-Fi module\n' >&2
    fi
    nmcli radio wifi on
}

capture() {
    printf '\n=== %s ===\n' "$1"
    mkdir "$instance"
    printf 'p:%s/single ath10k_core:ath10k_wmi_event_mgmt_tx_compl\n' "$group" >> "$trace/kprobe_events"
    printf 'p:%s/bundle ath10k_core:ath10k_wmi_event_mgmt_tx_bundle_compl+0x6c count=+16(%%sp):u32 first_desc=+0(+24(%%sp)):u32 first_status=+0(+32(%%sp)):u32\n' "$group" >> "$trace/kprobe_events"
    printf 'p:%s/tx_complete ath10k_core:wmi_process_mgmt_tx_comp.isra.0 desc=+0(%%x1):u32 status=+4(%%x1):u32\n' "$group" >> "$trace/kprobe_events"
    printf '1\n' > "$instance/events/$group/enable"
    nmcli --wait 17 con up id "$profile" ifname wlan0 passwd-file "$secret" >/dev/null || :
    iw dev wlan0 link | awk '/Not connected|freq:|signal:/'
    ip -4 addr show dev wlan0 | awk '/inet / { found=1 } END { print "IPv4 assigned=" (found ? "yes" : "no") }'
    nmcli --wait 3 con down id "$profile" >/dev/null 2>&1 || :
    printf '0\n' > "$instance/tracing_on"
    sed -n '/: bundle:/p; /: single:/p; /: tx_complete:/p' "$instance/trace"
    clear_probes
}

trap cleanup EXIT
trap 'exit 130' HUP INT TERM
cat > "$secret"

capture stock
reload=1
remove_wifi_modules
insmod "$candidate" "debug_mask=$candidate_debug"
modprobe ath10k_snoc
nmcli radio wifi on
for attempt in $(seq 1 20); do
    if nmcli -g GENERAL.STATE device show wlan0 2>/dev/null | grep -q '^30 '; then break; fi
    sleep 1
done
nmcli -g GENERAL.STATE device show wlan0 | grep '^30 '
capture candidate
ip -4 -br addr show usb0
