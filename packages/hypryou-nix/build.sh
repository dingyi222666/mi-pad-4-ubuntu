#!/usr/bin/env bash
set -euo pipefail

# Build unified ARM64 Nix closure containing:
#   - Hyprland
#   - Mesa 26.3.1 + upstream MR !45483 (Freedreno A512 2D blit fix)
#   - Patched HyprYou (Material You)
# Usage: packages/hypryou-nix/build.sh <workspace> <output-dir>

repo_root=$(cd -- "$(dirname -- "$0")/../.." && pwd -P)
here=$(cd -- "$(dirname -- "$0")" && pwd -P)
# shellcheck source=../../config/versions.env
source "$repo_root/config/versions.env"

workspace=$(realpath -- "${1:?pass workspace directory}")
output=$(realpath -m -- "${2:?pass output directory for unified HyprYou+Mesa Nix bundle}")
downloads="$workspace/downloads"

nixpkgs_archive="$downloads/nixpkgs-${NIXPKGS_REV}.tar.gz"
mesa_archive="$downloads/${MESA_UPSTREAM_ARCHIVE}"
hypryou_archive="$downloads/hypryou-${HYPRYOU_REV}.tar.gz"
astal_archive="$downloads/astal-${ASTAL_REV}.tar.gz"

for f in "$nixpkgs_archive" "$mesa_archive" "$hypryou_archive" "$astal_archive"; do
    test -f "$f" || { echo "Missing $f; run make fetch first." >&2; exit 1; }
done

printf '%s  %s\n%s  %s\n%s  %s\n%s  %s\n' \
    "$NIXPKGS_SHA256" "$nixpkgs_archive" \
    "$MESA_UPSTREAM_SHA256" "$mesa_archive" \
    "$HYPRYOU_SHA256" "$hypryou_archive" \
    "$ASTAL_SHA256" "$astal_archive" | sha256sum -c -

jobs=${CLOVER_JOBS:-$(nproc)}
if (( jobs > 8 )); then jobs=8; fi

mkdir -p "$(dirname -- "$output")"
publish=$(mktemp -d "$(dirname -- "$output")/.hypryou-nix.XXXXXX")
trap 'rm -rf "$publish"' EXIT

cache_address=${CLOVER_CACHE_ADDRESS:-$(getent ahostsv4 cache.nixos.org | awk 'NR == 1 { print $1 }' || true)}
cache_network=()
if [[ -n $cache_address ]]; then cache_network=(--add-host "cache.nixos.org:$cache_address"); fi

nix_volume=${CLOVER_NIX_VOLUME:-clover-hypryou-build-store}
prebuilt_mesa=${CLOVER_PREBUILT_NIX_MESA:-}
mesa_mounts=()
if [[ -n $prebuilt_mesa ]]; then
    (cd "$prebuilt_mesa" && sha256sum -c SHA256SUMS)
    mesa_mounts+=(--mount "type=bind,src=$(realpath -e "$prebuilt_mesa"),dst=/prebuilt-mesa,readonly")
fi

docker run --rm --network host "${cache_network[@]}" \
    --volume "$nix_volume:/nix" \
    --mount "type=bind,src=$downloads,dst=/downloads,readonly" \
    --mount "type=bind,src=$nixpkgs_archive,dst=/nixpkgs.tar.gz,readonly" \
    --mount "type=bind,src=$mesa_archive,dst=/mesa-26.3.1.tar.xz,readonly" \
    --mount "type=bind,src=$here/mesa-26.3.1-mr45483.patch,dst=/mr45483.patch,readonly" \
    --mount "type=bind,src=$here,dst=/pkg,readonly" \
    "${mesa_mounts[@]}" \
    --mount "type=bind,src=$publish,dst=/output" \
    "$NIX_IMAGE" \
    sh -eu -c '
        hypryou_arc="/downloads/hypryou-$1.tar.gz"
        astal_arc="/downloads/astal-$2.tar.gz"
        jobs="$3"
        substituters="$4"

        nix_build() {
            attr="$1"
            nix --extra-experimental-features "nix-command flakes" \
                --option substituters "$substituters" \
                --option connect-timeout 15 \
                --option stalled-download-timeout 60 \
                build --impure --extra-platforms aarch64-linux --option sandbox false \
                --max-jobs 1 --cores "$jobs" --no-link --print-out-paths \
                --file /pkg/default.nix \
                --argstr nixpkgsArchive /nixpkgs.tar.gz \
                --arg mesaArchive /mesa-26.3.1.tar.xz \
                --argstr hypryouArchive "$hypryou_arc" \
                --argstr astalArchive "$astal_arc" \
                --arg mesaBlitPatch /mr45483.patch \
                "$attr"
        }

        nix_build hyprland > /output/hyprland.path
        nix_build hypryou  > /output/hypryou.path

        if [ -f /prebuilt-mesa/mesa-runtime.tar.gz ] && [ -f /prebuilt-mesa/mesa.path ] && [ -f /prebuilt-mesa/closure.paths ]; then
            cp /prebuilt-mesa/mesa.path /output/mesa.path
            nix-store -qR $(cat /output/hyprland.path /output/hypryou.path) > /tmp/hl-hy.paths
            stage=/tmp/merged-runtime
            mkdir -p "$stage"
            tar -xzf /prebuilt-mesa/mesa-runtime.tar.gz -C "$stage"
            tar -cf - -T /tmp/hl-hy.paths | tar -xf - -C "$stage"
            mesa_path=$(cat /output/mesa.path)
            test -f "$stage$mesa_path/share/glvnd/egl_vendor.d/50_mesa.json"
            test -d "$stage$mesa_path/lib/dri"
            cat /tmp/hl-hy.paths /prebuilt-mesa/closure.paths | sort -u > /output/closure.paths
            tar -czf /output/hypryou-mesa-runtime.tar.gz -C "$stage" nix
        else
            nix_build mesa > /output/mesa.path
            mesa_path=$(cat /output/mesa.path)
            test -f "$mesa_path/share/glvnd/egl_vendor.d/50_mesa.json"
            test -d "$mesa_path/lib/dri"
            nix-store -qR $(cat /output/hyprland.path /output/mesa.path /output/hypryou.path) > /output/closure.paths
            tar -czf /output/hypryou-mesa-runtime.tar.gz -T /output/closure.paths
        fi
        cd /output
        sha256sum hypryou-mesa-runtime.tar.gz hyprland.path mesa.path hypryou.path closure.paths > HYPRYOU-RUNTIME-SHA256SUMS
        sha256sum -c HYPRYOU-RUNTIME-SHA256SUMS
    ' clover "$HYPRYOU_REV" "$ASTAL_REV" "$jobs" "$NIX_SUBSTITUTERS"

rm -rf "$output"
mv -T "$publish" "$output"
echo "[hypryou-nix] Built unified Hyprland + patched Mesa 26.3.1 + HyprYou runtime in $output"
