#!/usr/bin/env bash
set -euo pipefail

compatible=$(tr '\0' '\n' < /sys/firmware/devicetree/base/compatible | sed -n '1p')
[[ $(id -u) = 0 && $compatible = xiaomi,clover-lte ]]
[[ $(cat /proc/asound/card0/id) = X4 ]]
desktop_uid=$(id -u desktop)
as_desktop() { runuser -u desktop -- env XDG_RUNTIME_DIR="/run/user/$desktop_uid" "$@"; }

as_desktop wpctl inspect @DEFAULT_AUDIO_SINK@ | grep -F 'node.name = "alsa_output.platform-sound.HiFi__hw_X4_0__sink"'
as_desktop wpctl inspect @DEFAULT_AUDIO_SOURCE@ | grep -F 'node.name = "alsa_input.platform-sound.HiFi__hw_X4_1__source"'
[[ $(amixer -c X4 cget 'iface=CARD,name=Headphone Jack' | sed -n 's/^  : values=//p') = off ]]
pcm=/proc/asound/card0/pcm0p/sub0/status
[[ $(cat "$pcm") = closed ]]
as_desktop pw-dump | python3 -c 'import json, sys; assert not any(node["info"].get("state") == "running" and node["info"]["props"].get("media.class", "").startswith("Stream/") for node in json.load(sys.stdin) if node.get("type") == "PipeWire:Interface:Node"), "another audio stream is running"'

stage=$(mktemp -d /run/clover-audio-test.XXXXXX)
player=
cleanup() {
    if [[ -n $player ]]; then
        kill "$player" 2>/dev/null || :
        wait "$player" 2>/dev/null || :
    fi
    rm -f -- "$stage/silence.wav"
    rmdir -- "$stage"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
chown root:"$(id -g desktop)" "$stage"
chmod 0750 "$stage"
python3 - "$stage/silence.wav" <<'PY'
import sys
import wave

with wave.open(sys.argv[1], 'wb') as stream:
    stream.setparams((2, 2, 48000, 0, 'NONE', 'not compressed'))
    stream.writeframes(bytes(3 * 48000 * 4))
PY
chmod 0644 "$stage/silence.wav"
timeout 8s runuser -u desktop -- env XDG_RUNTIME_DIR="/run/user/$desktop_uid" pw-play "$stage/silence.wav" &
player=$!
for attempt in {1..16}; do
    if grep -q '^state: RUNNING$' "$pcm"; then break; fi
    sleep .125
done
grep '^state: RUNNING$' "$pcm"
control() { amixer -c X4 cget "name=$1" | sed -n 's/^  : values=//p'; }
[[ $(control 'PRI_MI2S_RX Audio Mixer MultiMedia1') = on ]]
[[ $(control 'LPI_MI2S_RX_0 Audio Mixer MultiMedia1') = off ]]
[[ $(control 'MultiMedia2 Mixer LPI_MI2S_TX_3') = on ]]
wait "$player"
player=
printf 'Default HiFi sink and source, speaker PCM playback, and exclusive mixer routing verified. Audible playback, recording, and physical jack switching are separate tests.\n'
