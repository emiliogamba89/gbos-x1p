#!/usr/bin/env bash
set -euo pipefail

HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(git -C "$HERE" rev-parse --show-toplevel)"
WORK="${GBOS_UBOOT_WORK:-$HERE/work}"
UBOOT_DIR="$WORK/u-boot"
UBOOT_REF="${UBOOT_REF:-v2025.10}"
CROSS_COMPILE="${CROSS_COMPILE:-aarch64-linux-gnu-}"

mkdir -p "$WORK"
case "$(realpath -m "$WORK")/" in
  "$(realpath -m "$HERE")/"*) ;;
  *) echo "Refusing work directory outside $HERE: $WORK" >&2; exit 2 ;;
esac

if [[ -e "$UBOOT_DIR" ]]; then
  if ! git -C "$UBOOT_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    echo "Refusing to reuse non-git path: $UBOOT_DIR" >&2
    exit 2
  fi
  git -C "$UBOOT_DIR" fetch --depth 1 origin "refs/tags/$UBOOT_REF:refs/tags/$UBOOT_REF"
else
  git clone --depth 1 --branch "$UBOOT_REF" https://github.com/u-boot/u-boot.git "$UBOOT_DIR"
fi

make -C "$UBOOT_DIR" CROSS_COMPILE="$CROSS_COMPILE" qemu_arm64_defconfig
make -C "$UBOOT_DIR" CROSS_COMPILE="$CROSS_COMPILE" -j"$(nproc)"

test -s "$UBOOT_DIR/u-boot.bin"
install -D -m 0644 "$UBOOT_DIR/u-boot.bin" "$WORK/u-boot-qemu.bin"
printf 'U-Boot ref: %s\n' "$UBOOT_REF"
printf 'Binary: %s\n' "$WORK/u-boot-qemu.bin"
sha256sum "$WORK/u-boot-qemu.bin"
