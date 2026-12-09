#!/usr/bin/env bash
set -euo pipefail
stage=${1:?pass a private local evidence directory}
transport=${2:?pass the existing test-clover-chrome-gpu.py}
shift 2
[[ $# -ge 1 && -d $stage && -f $transport && ${transport##*/} == test-clover-chrome-gpu.py ]]
for mode in "$@"; do [[ $mode =~ ^(default|cpu-raster|full-raster|sysmem|nobin|nofp16|noblit|inorder|installed)$ ]]; done
here=$(cd -- "$(dirname -- "$0")" && pwd)
hosts=${CLOVER_KNOWN_HOSTS_FILE:-$here/../outputs/.clover-trial-known-hosts}
host=(ssh -T -o BatchMode=yes -o ConnectTimeout=6 -o StrictHostKeyChecking=yes
      -o "UserKnownHostsFile=$hosts" -o HostKeyAlias=172.16.42.1 "${CLOVER_SSH_USER:-cloveradmin}@${CLOVER_SSH_HOST:-172.16.42.1}")
remote=$("${host[@]}" -n 'sudo -n mktemp -d /run/clover-labels.XXXXXX')
[[ $remote =~ ^/run/clover-labels\.[A-Za-z0-9]+$ ]]
trap '"${host[@]}" -n "sudo -n rm -rf -- $remote"' EXIT
tar --no-xattrs --no-mac-metadata -cf - -C "$here" probe-clover-bilibili-labels.py \
    -C "$(dirname -- "$transport")" test-clover-chrome-gpu.py |
    "${host[@]}" "sudo -n tar --no-same-owner -xf - -C $remote && sudo -n chmod 755 $remote"
if [[ -n ${CLOVER_MESA_PROBE_PAYLOAD:-} ]]; then
    payload=$(cd -- "$CLOVER_MESA_PROBE_PAYLOAD" && pwd)
    (cd "$payload"; shasum -a 256 -c SHA256SUMS >&2)
    libraries=("$payload"/src/gallium/targets/dri/libgallium-*.so)
    [[ ${#libraries[@]} == 1 && -f ${libraries[0]} ]]
    gallium=${libraries[0]#"$payload/"}
    tar --no-xattrs --no-mac-metadata -cf - -C "$payload" src/egl/libEGL.so.1.0.0 \
        "$gallium" src/gbm/libgbm.so.1.0.0 src/gbm/backends/dri/dri_gbm.so |
        "${host[@]}" "sudo -n tar --no-same-owner -xf - -C $remote"
    "${host[@]}" -n "sudo -n bash -ceu 'cd \"\$1\"; install -d -m755 mesa/gbm; \
        install -m644 src/egl/libEGL.so.1.0.0 mesa/libEGL.so.1; \
        install -m644 src/gbm/libgbm.so.1.0.0 mesa/libgbm.so.1; \
        install -m644 src/gallium/targets/dri/libgallium-*.so mesa/; \
        install -m644 src/gbm/backends/dri/dri_gbm.so mesa/gbm/' clover-mesa $remote"
fi
umask 077
tag=${CLOVER_LABEL_EVIDENCE_TAG:-$1}
[[ $tag =~ ^[A-Za-z0-9_-]+$ ]]
"${host[@]}" "sudo -n bash -s -- $remote $*" > "$stage/bilibili-labels-$tag.jsonl" <<'TABLET'
set -euo pipefail
remote=$1
shift
compositor=$(pgrep -u desktop -f '^Hyprland --watchdog-fd')
runtime=/run/user/$(id -u desktop)
wayland=$(runuser -u desktop -- env XDG_RUNTIME_DIR="$runtime" systemctl --user show-environment | sed -n 's/^WAYLAND_DISPLAY=//p')
[[ $wayland =~ ^wayland-[0-9]+$ ]]
if pgrep -x 'hyprlock|sunshine|rustdesk|wayvnc' >/dev/null; then
    echo 'Do not interrupt a locked desktop or active remote-control process' >&2
    exit 1
fi
panel=(/sys/class/drm/card*-DSI-1/dpms)
[[ ${#panel[@]} == 1 ]]
wayland_exec=(nsenter -t "$compositor" -m -- runuser -u desktop -- env XDG_RUNTIME_DIR="$runtime" WAYLAND_DISPLAY="$wayland")
if [[ $(cat "${panel[0]}") == Off ]]; then
    trap '"${wayland_exec[@]}" timeout 4 wlopm --off DSI-1' EXIT
    "${wayland_exec[@]}" timeout 4 wlopm --on DSI-1
fi
for attempt in {1..20}; do [[ $(cat "${panel[0]}") == On ]] && break; sleep .2; done
[[ $(cat "${panel[0]}") == On ]]
mesa=()
if [[ -d $remote/mesa ]]; then mesa=(--mesa "$remote/mesa"); fi
for mode in "$@"; do
    "${wayland_exec[@]}" timeout -k 7 45 python3 -B "$remote/probe-clover-bilibili-labels.py" "$remote/test-clover-chrome-gpu.py" "$mode" "${mesa[@]}"
done
TABLET
