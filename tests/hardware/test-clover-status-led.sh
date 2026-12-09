#!/bin/sh
set -eu

led=/sys/class/leds/white:status
test "$(id -u)" = 0
test "$(tr '\000' '\n' </proc/device-tree/compatible | head -1)" = xiaomi,clover-lte
test "$(cat "$led/uevent" | sed -n 's/^OF_FULLNAME=//p')" = /soc@0/spmi@800f000/pmic@3/pwm/led@3
original=$(sed -n 's/.*\[\([^]]*\)\].*/\1/p' "$led/trigger")
test "$original" = qcom-battery-charging-or-full
level=$(($(cat "$led/max_brightness") / 3))
test "$level" -gt 0

restore() {
    printf '%s\n' "$original" > "$led/trigger"
    grep -Fq "[$original]" "$led/trigger"
}
trap restore EXIT
trap 'exit 130' HUP INT TERM
printf 'none\n' > "$led/trigger"
printf 'Look for three pulses from the tablet status LED.\n'
for pulse in 1 2 3; do
    printf '%s\n' "$level" > "$led/brightness"
    test "$(cat "$led/brightness")" = "$level"
    printf 'Pulse %s: on (%s)\n' "$pulse" "$level"
    sleep 1
    printf '0\n' > "$led/brightness"
    test "$(cat "$led/brightness")" = 0
    sleep 1
done
printf 'LED class readback passed. Optical output requires observation.\n'
