# Mi Pad 4 (clover, 8-inch LTE) Ubuntu ARM64 build orchestrator
# Run build targets inside WSL2 Ubuntu or an x86_64/arm64 Linux host.
# Run `make export-wsl` on macOS to archive and sync a clean source snapshot to Windows/WSL.

SHELL := /usr/bin/env bash
.DEFAULT_GOAL := help

WORK           ?= $(CURDIR)/build
OUT            ?= $(WORK)/artifacts
ROOT_TARGET    ?= emmc
ROOT_SIZE_GIB  ?= 12
ADMIN_USER     ?= cloveradmin
SSH_PUBKEY     ?=
ORIG_BOOT      ?=
LOCAL_FIRMWARE ?=
BT_MAC_FILE    ?=
WIN_HOST       ?= dingyi@10.114.41.218
WIN_DEST       ?= G:\projects\mi-pad-4-ubuntu\build-src

.PHONY: help check fetch kernel packages-hypryou packages-mesa-ubuntu packages-vaapi packages-wifi \
        packages rootfs boot export-wsl

help:
	@printf 'Mi Pad 4 (clover LTE) Ubuntu ARM64 Build System\n\n'
	@printf 'Targets:\n'
	@printf '  make check                Validate shell/python syntax and repository cleanliness\n'
	@printf '  make fetch                Download & verify all pinned upstream sources into WORK=%s\n' "$(WORK)"
	@printf '  make kernel               Cross-compile mainline kernel, DTB, and signed modules\n'
	@printf '  make packages             Build Mesa (Ubuntu + Nix), HyprYou, VA-API, and Wi-Fi helpers\n'
	@printf '  make rootfs               Build clean from-scratch rootfs (ROOT_TARGET=emmc|sd)\n'
	@printf '  make boot                 Build paired Android boot.img (requires ORIG_BOOT=...)\n'
	@printf '  make export-wsl           Export clean git archive to Windows/WSL (%s:%s)\n' "$(WIN_HOST)" "$(WIN_DEST)"

check:
	bash scripts/check-repo.sh

fetch:
	bash scripts/01-fetch-sources.sh "$(WORK)"

kernel:
	bash kernel/build.sh "$(WORK)" "$(OUT)/kernel"

packages-hypryou:
	bash packages/hypryou-nix/build.sh "$(WORK)" "$(OUT)/hypryou-nix"

packages-mesa-ubuntu:
	bash packages/mesa-ubuntu/build.sh "$(WORK)" "$(OUT)/mesa-ubuntu"

packages-vaapi:
	bash packages/qcom-va-driver/build.sh "$(WORK)" "$(OUT)/qcom-va-driver"

packages-wifi:
	bash packages/wifi-daemons/build.sh "$(WORK)" "$(OUT)/wifi-daemons"

packages: packages-hypryou packages-mesa-ubuntu packages-vaapi packages-wifi

rootfs:
	@test -n "$(SSH_PUBKEY)" || { echo "Pass SSH_PUBKEY=/path/to/id_ed25519.pub"; exit 2; }
	CLOVER_ROOT_TARGET="$(ROOT_TARGET)" \
	CLOVER_ROOT_SIZE_GIB="$(ROOT_SIZE_GIB)" \
	CLOVER_LOCAL_FIRMWARE="$(LOCAL_FIRMWARE)" \
	bash scripts/04-build-rootfs.sh "$(WORK)" "$(OUT)/kernel" "$(ADMIN_USER)" "$(SSH_PUBKEY)"

boot:
	@test -n "$(ORIG_BOOT)" || { echo "Pass ORIG_BOOT=/path/to/original-clover-boot.img"; exit 2; }
	bash scripts/05-build-bootimg.sh "$(WORK)" "$(OUT)/kernel" "$(ORIG_BOOT)" "$(ROOT_TARGET)" "$(BT_MAC_FILE)"

export-wsl:
	bash scripts/export-to-wsl.sh "$(WIN_HOST)" "$(WIN_DEST)"
