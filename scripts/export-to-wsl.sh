#!/usr/bin/env bash
set -euo pipefail

# Export a clean Git snapshot via `git archive` and unpack it on Windows/WSL for self-contained builds.
# Assumes SSH to WIN_HOST lands directly in PowerShell (pwsh).
# Usage: scripts/export-to-wsl.sh <win-ssh-host> [win-dest-dir] [git-ref]

repo_root=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
win_host=${1:?pass Windows SSH host (e.g. user@192.168.1.100)}
win_dest=${2:-C:\clover-build\build-src}
git_ref=${3:-HEAD}

if ! git -C "$repo_root" diff --quiet || ! git -C "$repo_root" diff --cached --quiet; then
    echo "Warning: working tree has uncommitted changes; git archive exports committed ref ($git_ref) only." >&2
fi

rev=$(git -C "$repo_root" rev-parse --short "$git_ref")
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT

archive="$stage/mi-pad-4-ubuntu-${rev}.tar.gz"
git -C "$repo_root" archive --format=tar.gz "$git_ref" -o "$archive"
local_sha=$(shasum -a 256 "$archive" | awk '{print $1}')
echo "[export] Created git archive ($rev): sha256=$local_sha ($(du -h "$archive" | awk '{print $1}'))"

remote_tar="${win_dest}.tar.gz"
scp -q "$archive" "${win_host}:${remote_tar}"

ssh -o BatchMode=yes "$win_host" "\$ErrorActionPreference='Stop'; \
  \$sha = (Get-FileHash -Algorithm SHA256 '$remote_tar').Hash.ToLower(); \
  if (\$sha -ne '$local_sha') { throw \"SHA256 mismatch: \$sha != $local_sha\" }; \
  if (Test-Path '$win_dest') { Remove-Item -Recurse -Force '$win_dest' }; \
  New-Item -ItemType Directory -Force -Path '$win_dest' | Out-Null; \
  tar -xzf '$remote_tar' -C '$win_dest'; \
  Set-Content -Path '$win_dest\\BUILD-SOURCE-REV.txt' -Value @('$rev', '$local_sha'); \
  Write-Output \"[windows] Extracted $rev to $win_dest (sha256 verified)\""
