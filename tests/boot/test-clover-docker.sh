#!/usr/bin/env bash
set -euo pipefail

package=$(realpath -- "${1:?usage: test-clover-docker.sh BUSYBOX_DEB [--bridge]}")
case "${2:-}" in ''|--bridge) ;; *) exit 2 ;; esac
[[ $# -le 2 ]]
printf '%s  %s\n' d96535e0402c011e0ee43449799df2f4504d44b842e4f2b3a6cbc845508eaafc "$package" | sha256sum -c -
[[ $(uname -m) = aarch64 && $(id -u) = 0 ]]
[[ $(docker info --format '{{.CgroupVersion}}') = 2 ]]
[[ $(cat /sys/module/apparmor/parameters/enabled) = Y ]]

stage=$(mktemp -d /tmp/clover-docker.XXXXXX)
tag=clover-offline-smoke:${stage##*.}
volume=clover-offline-smoke-${stage##*.}
network=$volume
image=
created_volume=
created_network=
server=
cleanup() {
    status=$?
    if [[ -n $server ]]; then docker rm -f "$server" >/dev/null || status=1; fi
    if [[ -n $created_network ]]; then docker network rm "$created_network" >/dev/null || status=1; fi
    if [[ -n $created_volume ]]; then docker volume rm "$volume" >/dev/null || status=1; fi
    if [[ -n $image ]]; then docker image rm "$tag" >/dev/null || status=1; fi
    find "$stage" -depth -delete || status=1
    exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
test -z "$(docker image ls -q "$tag")"
test -z "$(docker volume ls -q --filter "name=^${volume}$")"
dpkg-deb -x "$package" "$stage/package"
binary=$(find "$stage/package" -type f -name busybox -print)
install -D -m 0755 "$binary" "$stage/root/bin/busybox"
tar -C "$stage/root" --owner=0 --group=0 -cf - bin | docker import --platform linux/arm64 - "$tag"
image=$(docker image inspect --format '{{.Id}}' "$tag")
[[ $(docker image inspect --format '{{.Os}}/{{.Architecture}}' "$tag") = linux/arm64 ]]
created_volume=$(docker volume create "$volume")
[[ $created_volume = "$volume" ]]

run=(docker run --rm --pull never --network none --read-only --memory 64m --cpus 0.5 --pids-limit 32
    --security-opt no-new-privileges --mount "type=volume,src=$volume,dst=/state"
    "$tag" /bin/busybox sh -euc)
"${run[@]}" '
    test "$(/bin/busybox uname -m)" = aarch64
    test "$(/bin/busybox cat /sys/fs/cgroup/memory.max)" = 67108864
    read -r quota period < /sys/fs/cgroup/cpu.max
    test "$((quota * 2))" = "$period"
    test "$(/bin/busybox cat /sys/fs/cgroup/pids.max)" = 32
    /bin/busybox grep -qx "docker-default (enforce)" /proc/self/attr/current
    /bin/busybox grep -Eq "^NoNewPrivs:[[:space:]]+1$" /proc/self/status
    if /bin/busybox touch /should-not-be-writable 2>/dev/null; then exit 1; fi
    printf "clover-docker-ok\n" > /state/probe
'
"${run[@]}" 'test "$(/bin/busybox cat /state/probe)" = clover-docker-ok'
printf 'ARM64 OCI, AppArmor, read-only root, CPU/memory/PID limits and Docker volume passed.\n'

if [[ ${2:-} = --bridge ]]; then
    wlan_routes=$(ip -4 route show dev wlan0)
    created_network=$(docker network create --driver bridge "$network")
    server=$(docker run -d --pull never --network "$network" --network-alias clover-probe \
        --publish 127.0.0.1::8080 --read-only --memory 64m --pids-limit 32 \
        --security-opt no-new-privileges --mount "type=volume,src=$volume,dst=/state,readonly" \
        "$tag" /bin/busybox httpd -f -p 8080 -h /state)
    [[ $(docker inspect --format '{{.State.Running}}' "$server") = true ]]
    published=$(docker port "$server" 8080/tcp)
    [[ $published =~ ^127\.0\.0\.1:([0-9]+)$ ]]
    port=${BASH_REMATCH[1]}
    client=(docker run --rm --pull never --network "$network" --read-only --memory 64m --pids-limit 32
        --security-opt no-new-privileges "$tag" /bin/busybox wget -T 3 -qO- http://clover-probe:8080/probe)
    [[ $("${client[@]}") = clover-docker-ok ]]
    python3 - "$port" <<'PY'
from http.client import HTTPConnection
from sys import argv

connection = HTTPConnection('127.0.0.1', int(argv[1]), timeout=4)
try:
    connection.request('GET', '/probe')
    response = connection.getresponse()
    assert response.status == 200 and response.read(64) == b'clover-docker-ok\n'
finally:
    connection.close()
PY
    [[ $(ip -4 route show dev wlan0) = "$wlan_routes" ]]
    printf 'Docker bridge, embedded DNS, inter-container HTTP and loopback publish passed.\n'
fi
printf 'External connectivity and reboot persistence not tested.\n'
