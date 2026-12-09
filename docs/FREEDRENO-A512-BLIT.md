# Adreno 512 2D Blit Silent Failure Fix (Mesa MR !45483)

## Root Cause

On Adreno 512 (`FD512`), `CP_BLIT(BLIT_OP_COPY)` is accepted without GPU fault or GL error, but leaves the destination surface/buffer untouched—causing missing browser text glyphs in Chrome GPU rasterization even without remote streaming.

Upstream [Mesa MR !45483](https://gitlab.freedesktop.org/mesa/mesa/-/merge_requests/45483) configures the 2D source/destination/intermediate formats and switches equal-size texture and buffer copies to `BLIT_OP_SCALE`, keeping hardware 2D blitter acceleration active.

## Integration in This Repository

Both graphics stacks are built cleanly from source with the fix included by default:

1. **Ubuntu System Mesa (`packages/mesa-ubuntu/`)**:
   - Applies `mesa-25.2.8-a512-blit-backport.patch` to Ubuntu 24.04 `mesa 25.2.8-0ubuntu0.24.04.5`, producing `25.2.8-0ubuntu0.24.04.5+clover1` ARM64 `.deb` packages.
   - Installed via `dpkg` into the rootfs during `scripts/04-build-rootfs.sh`.
   - `rootfs/usr/local/bin/clover-chrome` no longer sets `FD_MESA_DEBUG=noblit`.

2. **Hyprland / HyprYou Nix Mesa (`packages/hypryou-nix/`)**:
   - Applies the unmodified 3-commit upstream patch `mesa-26.3.1-mr45483.patch` to Mesa `26.3.1` inside `packages/hypryou-nix/default.nix`.
   - Exported together with Hyprland and HyprYou in one unified Nix closure (`/opt/clover-hypryou/mesa.path`).

## Hardware Verification Summary (Clover LTE, 2026-11-23)

| Test | Unpatched | Patched |
| --- | --- | --- |
| GLES RGB565/RGBA8 texture copy-image (aligned & unaligned) | 0/56 | 56/56 |
| GLES buffer copy (unaligned offsets, multi-blit) | 0/4 | 4/4 |
| GLES framebuffer comparison | — | 56/56 |
| Bilibili homepage in Chrome 158 (FD512 GPU rasterization + compositing, `noblit` unset) | Missing glyphs | 17/17 visible labels (12/12 + 12/12 with overlay) |

Hardware blitter tracing confirmed all 56 texture copies and 4 buffer copies executed through `fd5_blitter_blit` with no software fallback.

Verification tools: `tests/hardware/run-clover-a512-blit.sh`, `tests/desktop/run-clover-bilibili-labels.sh`.
