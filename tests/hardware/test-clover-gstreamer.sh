#!/usr/bin/env bash
set -euo pipefail

fixture=$(realpath -e -- "${1:?pass a local H.264 MP4 fixture}")
expected=${2:?pass the expected frame count}
[[ $expected =~ ^[1-9][0-9]*$ && -r $fixture && -n ${WAYLAND_DISPLAY:-} && $EUID -ne 0 ]]
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
export GST_REGISTRY="$scratch/registry.bin" GST_DEBUG_NO_COLOR=1 LC_ALL=C

run() {
    local log=$1 frames=$2
    shift 2
    if ! timeout 30 gst-launch-1.0 -v "$@" ! identity name=frames silent=false ! fakesink sync=false > "$log" 2>&1; then
        tail -25 "$log" >&2
        return 1
    fi
    grep -q 'Got EOS from element' "$log"
    test "$(grep -c 'GstIdentity:frames: last-message = chain' "$log")" -eq "$frames"
}

run "$scratch/decode.log" "$expected" filesrc "location=$fixture" ! qtdemux ! decodebin
grep -E 'GstDecodeBin:[^/]+/v4l2h264dec:[^/]+\.GstPad:src: caps =' "$scratch/decode.log"
printf 'Automatic V4L2 H.264 decode: %s frames\n' "$expected"

GST_DEBUG=glcontext:5 run "$scratch/gl.log" 32 videotestsrc num-buffers=32 \
    ! video/x-raw,format=NV12,width=320,height=240 ! glupload ! glcolorconvert \
    ! 'video/x-raw(memory:GLMemory),format=RGBA'
grep -E 'GL_RENDERER: (FD512|Adreno \(TM\) 512)' "$scratch/gl.log"
printf 'GPU GLMemory colour conversion: 32 frames\n'
