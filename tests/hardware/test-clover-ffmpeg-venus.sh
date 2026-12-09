#!/usr/bin/env bash
set -euo pipefail

if [[ $(uname -m) != aarch64 || $# != 2 ]]; then
    printf 'On ARM64 Clover: %s <verified-artifact-directory> <new-result-directory>\n' "$0" >&2
    exit 2
fi
artifacts=$(cd -- "$1" && pwd)
(cd "$artifacts" && sha256sum -c SHA256SUMS)
mkdir -- "$2"
cd -- "$2"
ulimit -c 0

for codec in h264 hevc; do
    for geometry in 640x480 1280x720 1920x1200; do
        stem=$codec-$geometry
        if ! timeout 25s "$artifacts/ffmpeg-venus-crop" -nostdin -hide_banner \
            -f lavfi -i "testsrc2=size=$geometry:rate=30" \
            -pix_fmt nv12 -frames:v 30 -c:v "${codec}_v4l2m2m" -b:v 4M \
            -f "$codec" "$stem.es" > "$stem.encode.log" 2>&1; then
            cat "$stem.encode.log" >&2
            exit 1
        fi
        grep -F "driver 'qcom-venus'" "$stem.encode.log"
        decoded=$(timeout 20s "$artifacts/ffprobe" -v error -err_detect explode \
            -f "$codec" -count_frames -select_streams v:0 \
            -show_entries stream=width,height,nb_read_frames -of csv=p=0 \
            "$stem.es" 2> "$stem.decode.log")
        if [[ $decoded != "${geometry/x/,},30" || -s $stem.decode.log ]]; then
            printf 'Unexpected decoded result for %s: %s\n' "$stem" "$decoded" >&2
            cat "$stem.decode.log" >&2
            exit 1
        fi
        printf '%s: %s\n' "$stem" "$decoded"
    done
done
