#!/usr/bin/env bash
set -euo pipefail
payload=${1:?pass the isolated Mesa payload}
payload=$(cd -- "$payload" && pwd)
shift
[[ $# -gt 0 ]]
for mode in "$@"; do [[ $mode =~ ^(stock|[a-z][a-z0-9-]*)(:(buffer|finish|framebuffer))?$ ]]; done
here=$(cd -- "$(dirname -- "$0")" && pwd)
host=(ssh -T -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=yes
      -o "UserKnownHostsFile=${CLOVER_KNOWN_HOSTS_FILE:-$here/../outputs/.clover-trial-known-hosts}"
      -o HostKeyAlias=172.16.42.1 "${CLOVER_SSH_USER:-cloveradmin}@${CLOVER_SSH_HOST:-172.16.42.1}")
remote=$("${host[@]}" -n 'sudo -n mktemp -d /run/clover-blit.XXXXXX')
[[ $remote =~ ^/run/clover-blit\.[A-Za-z0-9]+$ ]]
trap '"${host[@]}" -n "sudo -n rm -rf -- $remote"' EXIT
tar --no-xattrs --no-mac-metadata -cf - -C "$here" probe-clover-a512-blit.py -C "$payload" SHA256SUMS src |
    "${host[@]}" "sudo -n tar --no-same-owner -xf - -C $remote && sudo -n chmod 755 $remote"
"${host[@]}" "sudo -n bash -s -- $remote $*" <<'TABLET'
set -euo pipefail
cd "$1"
shift
sha256sum -c SHA256SUMS
gallium=(src/gallium/targets/dri/libgallium-*.so)
[[ ${#gallium[@]} == 1 && -f ${gallium[0]} ]]
install -d -m 755 mesa/gbm
install -m 644 src/egl/libEGL.so.1.0.0 mesa/libEGL.so.1
install -m 644 src/gbm/libgbm.so.1.0.0 mesa/libgbm.so.1
install -m 644 src/gbm/backends/dri/dri_gbm.so mesa/gbm/
install -m 644 "${gallium[0]}" mesa/
for test in "$@"; do
    echo "PROBE $test"
    probe=${test%%:*}
    envs=()
    args=()
    case "$test" in
        *:buffer) args+=(--buffer) ;;
        *:finish) args+=(--finish-before-copy) ;;
        *:framebuffer) args+=(--framebuffer) ;;
    esac
    if [[ $probe != stock ]]; then
        envs=(LD_LIBRARY_PATH="$PWD/mesa" GBM_BACKENDS_PATH="$PWD/mesa/gbm" CLOVER_A512_BLIT_PROBE="$probe")
    fi
    rc=0
    runuser -u desktop -- env "${envs[@]}" timeout 45 python3 -B ./probe-clover-a512-blit.py "${args[@]}" 2> "$PWD/stderr" || rc=$?
    head -9 "$PWD/stderr"
    blits=$(grep -c '^CLOVER_BLIT ' "$PWD/stderr" || :)
    printf 'rc=%d driver_blits=%s\n' "$rc" "$blits"
    if [[ $probe == upstream* ]]; then test "$rc" -eq 0; fi
    if [[ $probe == upstream-trace ]]; then
        case "$test" in
            *:buffer) test "$blits" -eq 4 ;;
            *:framebuffer) ;;
            *) test "$blits" -eq 56 ;;
        esac
    fi
done
TABLET
