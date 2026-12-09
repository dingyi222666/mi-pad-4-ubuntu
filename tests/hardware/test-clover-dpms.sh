#!/usr/bin/env bash
set -euo pipefail

manifest=${1:?pass the candidate BUILD-IDS file}
cycles=${2:-5}
[[ $(id -u) = 0 && $cycles =~ ^([3-9]|10)$ ]]
candidate=$(awk '$1 == "candidate" {print $2}' "$manifest")
[[ $candidate =~ ^[0-9a-f]{40}$ ]]
actual=$(od -An -j16 -tx1 /sys/module/msm/notes/.note.gnu.build-id | tr -d ' \n')
if [[ $actual != "$candidate" ]]; then
    printf 'Expected loaded MSM Build ID %s; found %s. Not changing DPMS.\n' "$candidate" "$actual" >&2
    exit 2
fi
[[ -f /etc/clover-local-trial ]] || [[ $(findmnt -n -o LABEL /) = clover-sd ]]
pid=$(pgrep -u desktop -f '^Hyprland --watchdog-fd')
ui=$(pgrep -u desktop -f 'python -O hypryou_ui.py$')
[[ $pid =~ ^[0-9]+$ && $ui =~ ^[0-9]+$ ]]
runtime=/run/user/$(id -u desktop)
instance=$(tr '\0' '\n' < "/proc/$ui/environ" | sed -n 's/^HYPRLAND_INSTANCE_SIGNATURE=//p')
[[ $instance =~ ^[a-zA-Z0-9_]+$ ]]
hyprctl=$(dirname "$(readlink "/proc/$pid/exe")")/hyprctl
session() {
    timeout 8s nsenter -t "$pid" -m -- runuser -u desktop -- env XDG_RUNTIME_DIR="$runtime" \
        HYPRLAND_INSTANCE_SIGNATURE="$instance" "$hyprctl" "$@"
}
connector=(/sys/class/drm/card*-DSI-1)
[[ ${#connector[@]} = 1 && $(cat "${connector[0]}/status") = connected ]]
backlight=(/sys/class/backlight/*/bl_power)
[[ ${#backlight[@]} = 1 && -r ${backlight[0]} ]]
session -j clients | python3 -c 'import json,sys; assert not any(window["mapped"] for window in json.load(sys.stdin)), "close all windows before running the panel test"'

state() { printf '%s/%s\n' "$(cat "${connector[0]}/dpms")" "$(cat "${backlight[0]}")"; }
initial=$(state)
case "$initial" in
    On/0) restore=on ;;
    Off/4) restore=off ;;
    *) printf 'Inconsistent initial panel state: %s. Not changing DPMS.\n' "$initial" >&2; exit 2 ;;
esac
cursor=$(journalctl -k -b -n 1 --show-cursor -o cat --no-pager | sed -n 's/^-- cursor: //p')
test -n "$cursor"
stage=$(mktemp -d /tmp/clover-dpms.XXXXXX)
action() { [[ $(session dispatch "hl.dsp.dpms({ action = \"$1\", monitor = \"DSI-1\" })") = ok ]]; }
wait_state() {
    local expected=$1 current consecutive=0
    for attempt in {1..28}; do
        current=$(state)
        if [[ $current == "$expected" ]]; then
            consecutive=$((consecutive + 1))
            if [[ $consecutive == 9 ]]; then return 0; fi
        elif [[ $consecutive != 0 ]]; then
            printf 'Panel left %s during the hold (now %s).\n' "$expected" "$current" >&2
            return 1
        fi
        sleep .25
    done
    printf 'Timed out waiting for stable panel state %s (last %s).\n' "$expected" "$current" >&2
    return 1
}
cleanup() {
    local status=$? grep_status=0
    if [[ $(state) != "$initial" ]]; then action "$restore" || status=1; fi
    if ! wait_state "$initial"; then status=1; fi
    if journalctl -k -b --after-cursor "$cursor" --no-pager -o short-monotonic > "$stage/kernel.log"; then
        grep -Ei '\[dpu error\]|vblank timeout|wait for commit done returned|CTL_FLUSH=.*timeout|flip_done timed out' "$stage/kernel.log" || grep_status=$?
        case "$grep_status" in
            0) printf 'DPU errors during the DPMS test or restoration.\n' >&2; status=1 ;;
            1) ;;
            *) printf 'Could not inspect the captured kernel log.\n' >&2; status=1 ;;
        esac
    else
        printf 'Could not capture the kernel log.\n' >&2
        status=1
    fi
    printf 'Kernel evidence: %s\n' "$stage/kernel.log"
    if [[ $status == 0 ]]; then
        printf 'No DPU errors detected; verify the actual panel and touch in person.\n'
    fi
    exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
if [[ $initial == Off/4 ]]; then action on; fi
wait_state On/0
for ((cycle = 1; cycle <= cycles; cycle++)); do
    action off
    wait_state Off/4
    action on
    wait_state On/0
    session -j monitors | python3 -c 'import json,sys; panel=next(m for m in json.load(sys.stdin) if m["name"]=="DSI-1"); assert panel["dpmsStatus"] and (panel["width"],panel["height"],panel["scale"],panel["transform"])==(1200,1920,2,1)'
    printf 'DPMS cycle %s/%s: display and backlight returned\n' "$cycle" "$cycles"
done
