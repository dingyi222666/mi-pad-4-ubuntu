#!/bin/sh
set -eu

playback=no
if [ "${1:-}" = --playback ]; then playback=yes; shift; fi
test "$#" -eq 2 || { printf 'Usage: %s [--playback] h264-1080p30.mp4 hevc-720p30.mp4\n' "$0" >&2; exit 2; }
ffmpeg=${FFMPEG:-ffmpeg}
ffplay=${FFPLAY:-ffplay}
if [ "$playback" = yes ]; then : "${WAYLAND_DISPLAY:?run playback in the authorized Wayland session}"; fi
trial=$(mktemp -d)
trap 'cd /; find "$trial" -depth -delete' EXIT
trap 'exit 130' HUP INT TERM

verify() {
    codec=$1 file=$2 expected=$3
    for decoder in "$codec" "${codec}_v4l2m2m"; do
        if ! timeout 20s "$ffmpeg" -hide_banner -nostdin -v info -xerror -threads 2 \
            -c:v "$decoder" -i "$file" -map 0:v:0 -pix_fmt yuv420p -f framemd5 - \
            > "$trial/$decoder.frames" 2> "$trial/$decoder.log"; then
            cat "$trial/$decoder.log" >&2
            return 1
        fi
        [ "$(awk '!/^#/ { count++ } END { print count+0 }' "$trial/$decoder.frames")" -eq "$expected" ]
    done
    grep -F "driver 'qcom-venus' on card 'Qualcomm Venus video decoder'" "$trial/${codec}_v4l2m2m.log"
    cmp "$trial/$codec.frames" "$trial/${codec}_v4l2m2m.frames"
    printf '%s: %s matching hardware/software frames\n' "$codec" "$expected"
    if [ "$playback" = yes ]; then
        if ! SDL_VIDEODRIVER=wayland SDL_RENDER_DRIVER=opengles2 timeout -k 2s 20s \
            "$ffplay" -hide_banner -v verbose -autoexit -an -x 640 -y 360 \
            -vcodec "${codec}_v4l2m2m" "$file" > "$trial/$codec.playback" 2>&1; then
            cat "$trial/$codec.playback" >&2
            return 1
        fi
        grep -q -F "driver 'qcom-venus' on card 'Qualcomm Venus video decoder'" "$trial/$codec.playback"
        grep -q -F 'Initialized opengles2 renderer' "$trial/$codec.playback"
        printf '%s: Venus decode + SDL OpenGL ES presentation\n' "$codec"
    fi
}

verify h264 "$1" 90
verify hevc "$2" 60
