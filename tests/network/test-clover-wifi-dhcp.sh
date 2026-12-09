#!/bin/sh
set -eu

ssid=${1:?pass a test Wi-Fi SSID}
busybox=${2:?pass the absolute path to a verified BusyBox with udhcpc}
case "$busybox" in /*/busybox) ;; *) exit 2 ;; esac
[ -x "$busybox" ]
[ "$(id -u)" = 0 ]
[ -n "$(ip -4 -br addr show dev usb0)" ]
[ "$(nmcli -g GENERAL.STATE device show wlan0 | cut -d ' ' -f 1)" = 30 ]

state=$(mktemp -d /run/clover-dhcp-test.XXXXXX)
profile=${state##*/}
drop_profile() {
    if nmcli -g NAME connection show | grep -Fxq "$profile"; then
        nmcli --wait 5 connection delete id "$profile" >/dev/null
    fi
}
cleanup() {
    [ ! -e "$state/key" ] || unlink "$state/key"
    if drop_profile; then systemctl stop "$profile-expire.timer" >/dev/null 2>&1 || :; fi
    find "$state" -depth -delete
}
trap cleanup EXIT
trap 'exit 130' HUP INT TERM
systemd-run --quiet --unit="$profile-expire" --on-active=200s /bin/sh -c '
    /usr/bin/nmcli --wait 5 connection delete id "$1" >/dev/null 2>&1 || :
    [ ! -d "$2" ] || find "$2" -depth -delete
' expire "$profile" "$state"
IFS= read -r passphrase
[ "${#passphrase}" -ge 8 ] && [ "${#passphrase}" -le 63 ]
printf '802-11-wireless-security.psk:%s\n' "$passphrase" > "$state/key"
unset passphrase

nmcli -t -e no -f SIGNAL,BSSID,FREQ,SSID device wifi list --rescan yes ifname wlan0 |
    CLOVER_TEST_SSID="$ssid" awk -F: '$8 ~ /^5[0-9][0-9][0-9] MHz$/ && substr($0, length($1) + 21 + length($8)) == ENVIRON["CLOVER_TEST_SSID"] {
        print $1, substr($0, length($1) + 2, 17)
    }' | sort -rn > "$state/bss"
[ "$(wc -l < "$state/bss")" -eq 2 ] || { printf 'Expected two matching 5 GHz BSSes.\n' >&2; exit 2; }

create_profile() {
    nmcli connection add save no type wifi ifname wlan0 con-name "$profile" ssid "$ssid" \
        connection.autoconnect no wifi.band a wifi.bssid "$bssid" wifi.cloned-mac-address permanent wifi.powersave 2 \
        wifi-sec.key-mgmt wpa-psk wifi-sec.proto rsn wifi-sec.psk-flags 2 wifi-sec.wps-method disabled \
        ipv4.method "$1" ipv4.never-default yes ipv6.method disabled >/dev/null
}
activate() {
    nmcli --wait "$1" connection up id "$profile" ifname wlan0 passwd-file "$state/key" >/dev/null 2>&1
}

for label in stronger weaker; do
    case "$label" in stronger) record=$(head -1 "$state/bss");; weaker) record=$(tail -1 "$state/bss");; esac
    bssid=${record#* }
    printf '%s BSS (%s%% scan quality)\n' "$label" "${record%% *}"
    for client_id in default mac none; do
        create_profile auto
        if [ "$client_id" != default ]; then
            nmcli connection modify --temporary id "$profile" ipv4.dhcp-client-id "$client_id"
        fi
        if activate 16 && [ -n "$(ip -4 -br address show dev wlan0 scope global)" ]; then
            printf 'NetworkManager client-id=%s: got an IPv4 address\n' "$client_id"
        else
            printf 'NetworkManager client-id=%s: no IPv4 address, ' "$client_id"
            nmcli -g GENERAL.STATE device show wlan0
        fi
        drop_profile
    done

    create_profile disabled
    activate 15
    iw dev wlan0 link | awk '/freq:|signal:/{print}'
    for mode in normal broadcast; do
        set --
        if [ "$mode" = broadcast ]; then set -- -B; fi
        printf 'udhcpc %s: ' "$mode"
        result=0
        timeout 9s "$busybox" udhcpc -f -q -n -R -i wlan0 -s /bin/true -t 3 -T 2 "$@" > "$state/result" 2>&1 || result=$?
        printf 'exit=%s; lease not configured\n' "$result"
        sed -E 's/([[:xdigit:]]{2}:){5}[[:xdigit:]]{2}/[MAC]/g; s/([0-9]{1,3}\.){3}[0-9]{1,3}/[IPv4]/g' "$state/result"
    done
    drop_profile
done
