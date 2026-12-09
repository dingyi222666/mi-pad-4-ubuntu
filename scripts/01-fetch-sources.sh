#!/usr/bin/env bash
set -euo pipefail

# Download and SHA-256 verify all pinned upstream source tarballs and redistributable firmware.
# Usage: scripts/01-fetch-sources.sh <workspace>

repo_root=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
# shellcheck source=../config/versions.env
source "$repo_root/config/versions.env"

workspace=$(realpath -m -- "${1:?pass build workspace outside the repo}")
downloads="$workspace/downloads"
mkdir -p "$downloads" "$workspace/artifacts"
stage=$(mktemp -d "$downloads/.fetch.XXXXXX")
trap 'rm -rf "$stage"' EXIT

fetch() {
    local rel=$1 digest=$2 url=$3
    local dst="$downloads/$rel"
    if [[ -f $dst ]]; then
        if printf '%s  %s\n' "$digest" "$dst" | sha256sum -c --status; then
            printf '[fetch] cached OK: %s\n' "$rel" >&2
            printf '%s  %s\n' "$digest" "$rel"
            return 0
        fi
        rm -f "$dst"
    fi
    mkdir -p "$(dirname -- "$stage/$rel")" "$(dirname -- "$dst")"
    printf '[fetch] downloading %s...\n' "$rel" >&2
    curl --fail --location --retry 3 --output "$stage/$rel" "$url"
    printf '%s  %s\n' "$digest" "$stage/$rel" | sha256sum -c - >&2
    mv -T -- "$stage/$rel" "$dst"
    printf '%s  %s\n' "$digest" "$rel"
}

{
    fetch "$LINUX_ARCHIVE"                       "$LINUX_SHA256"            "$LINUX_URL"
    fetch "$UBUNTU_BASE_ARCHIVE"                 "$UBUNTU_BASE_SHA256"      "$UBUNTU_BASE_URL"
    fetch "$BUSYBOX_DEB"                         "$BUSYBOX_SHA256"          "$BUSYBOX_URL"
    fetch "nixpkgs-${NIXPKGS_REV}.tar.gz"        "$NIXPKGS_SHA256"          "$NIXPKGS_URL"
    fetch "$MESA_UPSTREAM_ARCHIVE"               "$MESA_UPSTREAM_SHA256"    "$MESA_UPSTREAM_URL"
    fetch "hypryou-${HYPRYOU_REV}.tar.gz"        "$HYPRYOU_SHA256"          "$HYPRYOU_URL"
    fetch "astal-${ASTAL_REV}.tar.gz"            "$ASTAL_SHA256"            "$ASTAL_URL"
    fetch "qcom-va-driver-${QCOM_VA_REV}.tar.gz" "$QCOM_VA_SHA256"          "$QCOM_VA_URL"
    fetch "tqftpserv-${TQFTPSERV_REV}.tar.gz"    "$TQFTPSERV_SHA256"        "$TQFTPSERV_URL"
    fetch "diag-${DIAG_REV}.tar.gz"              "$DIAG_SHA256"             "$DIAG_URL"
} > "$stage/SOURCES-SHA256SUMS"
(cd "$downloads" && sha256sum -c "$stage/SOURCES-SHA256SUMS")
install -m 0644 "$stage/SOURCES-SHA256SUMS" "$downloads/SOURCES-SHA256SUMS"

{
    fetch firmware/qcom/a530_pm4.fw 6419f35956ec7307af83723fedfba752520bacd8389eda0d0120e185e4cb1d3f "${LINUX_FIRMWARE_BASE_URL}/qcom/a530_pm4.fw${LINUX_FIRMWARE_URL_SUFFIX}"
    fetch firmware/qcom/a530_pfp.fw 7ab3cd917e1f875f6a8387f8bc5efcf11ce9c88542ef2fc3cbda7d4b7b163286 "${LINUX_FIRMWARE_BASE_URL}/qcom/a530_pfp.fw${LINUX_FIRMWARE_URL_SUFFIX}"
    fetch firmware/qca/crnv21.bin 274ac49ab207200629a4324cd9665184fc9339618c0ee78fa978f86bab20cfcd "${LINUX_FIRMWARE_BASE_URL}/qca/crnv21.bin${LINUX_FIRMWARE_URL_SUFFIX}"
    fetch firmware/qca/crbtfw21.tlv 62ce092b55e5d4bd511a637b3d8b5d56bc9fb39b5fa9639ea0a54f161daff144 "${LINUX_FIRMWARE_BASE_URL}/qca/crbtfw21.tlv${LINUX_FIRMWARE_URL_SUFFIX}"
    fetch firmware/ath10k/WCN3990/hw1.0/firmware-5.bin fef6539e0127579536bc977be57a90d018b83f2931fedc3a8870fbe38d6c4127 "${LINUX_FIRMWARE_BASE_URL}/ath10k/WCN3990/hw1.0/firmware-5.bin${LINUX_FIRMWARE_URL_SUFFIX}"
    fetch firmware-licenses/LICENSE.qcom be904cd28cb292b80cdb6cf412ab0d9159d431671e987ad433c1f62e0988a9bc "${LINUX_FIRMWARE_BASE_URL}/LICENSES/LICENSE.qcom${LINUX_FIRMWARE_URL_SUFFIX}"
    fetch firmware-licenses/NOTICE.qcom fa43e1b9a13b341a07adca9dbe73d0f9072d7966fdfe811c01f0dd2872d7309a "${LINUX_FIRMWARE_BASE_URL}/LICENSES/NOTICE.qcom${LINUX_FIRMWARE_URL_SUFFIX}"
    fetch firmware-licenses/NOTICE.qca 600276e0992c8e5a85300d605fb2db6132ffcf2a21ddcfd0e8566a19e0f491c3 "${LINUX_FIRMWARE_BASE_URL}/LICENSES/NOTICE.qca${LINUX_FIRMWARE_URL_SUFFIX}"
    fetch firmware-licenses/LICENSE.QualcommAtheros_ath10k 337a55102138d7baa143ee4a4c6c91693e0113fece35d380b2a12109e8c23b3f "${LINUX_FIRMWARE_BASE_URL}/LICENSES/LICENSE.QualcommAtheros_ath10k${LINUX_FIRMWARE_URL_SUFFIX}"
} > "$stage/PUBLIC-FIRMWARE-SHA256SUMS"
(cd "$downloads" && sha256sum -c "$stage/PUBLIC-FIRMWARE-SHA256SUMS")
install -m 0644 "$stage/PUBLIC-FIRMWARE-SHA256SUMS" "$downloads/PUBLIC-FIRMWARE-SHA256SUMS"
echo "[fetch] All sources and public firmware verified in $downloads"
