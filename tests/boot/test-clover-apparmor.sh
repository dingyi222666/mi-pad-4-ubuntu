#!/bin/sh
set -eu
export LC_ALL=C

test "$(id -u)" = 0
test "$(uname -r)" = 7.2.15-sdm660-apparmor
grep -Eq '(^|,)apparmor(,|$)' /sys/kernel/security/lsm
aa-status --enabled

scratch=$(mktemp -d /var/tmp/clover-aa-smoke.XXXXXX)
name=clover-aa-smoke-${scratch##*.}
loaded=0
cleanup() {
    result=$?
    trap - EXIT
    if [ "$loaded" = 1 ]; then
        apparmor_parser -R "$scratch/profile" || result=1
    fi
    find "$scratch" -depth -delete
    exit "$result"
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP
printf 'ok\n' > "$scratch/allow"
printf 'private\n' > "$scratch/block"
cat > "$scratch/profile" <<EOF
profile $name {
    file,
    deny "$scratch/block" r,
}
EOF
apparmor_parser -a "$scratch/profile"
loaded=1
grep -Fx "$name (enforce)" /sys/kernel/security/apparmor/profiles
test "$(aa-exec -p "$name" -- /usr/bin/cat "$scratch/allow")" = ok
if aa-exec -p "$name" -- /usr/bin/cat "$scratch/block" > "$scratch/stdout" 2> "$scratch/stderr"; then
    printf 'AppArmor allow/deny test failed: blocked file was readable.\n' >&2
    exit 1
fi
test ! -s "$scratch/stdout"
grep -q 'Permission denied' "$scratch/stderr"
printf 'PASS: AppArmor LSM active; temporary enforcing profile allowed one file and denied another.\n'
