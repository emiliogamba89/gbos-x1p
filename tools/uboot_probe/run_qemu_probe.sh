#!/usr/bin/env bash
set -euo pipefail

HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(git -C "$HERE" rev-parse --show-toplevel)"
WORK="${GBOS_UBOOT_WORK:-$HERE/work}"
UBOOT="$WORK/u-boot-qemu.bin"
KERNEL="${GBOS_KERNEL:?Set GBOS_KERNEL to a raw ARM64 kernel Image}"
INITRD="${GBOS_INITRD:?Set GBOS_INITRD to the probe initrd}"
DTB="${GBOS_DTB:?Set GBOS_DTB to the Lenovo ThinkBook DTB}"
QEMU="${QEMU_SYSTEM_AARCH64:-qemu-system-aarch64}"
ESP="$WORK/boot-probe-fat.img"
CMD="$WORK/boot.cmd"
SCRIPT="$WORK/boot.scr"

for tool in "$QEMU" mformat mcopy "$WORK/u-boot/tools/mkimage"; do
  command -v "$tool" >/dev/null 2>&1 || [[ -x "$tool" ]] || {
    echo "Missing required tool: $tool" >&2; exit 2;
  }
done
for file in "$UBOOT" "$KERNEL" "$INITRD" "$DTB"; do
  [[ -f "$file" && -s "$file" ]] || { echo "Missing/empty input: $file" >&2; exit 2; }
done
mkdir -p "$WORK"
case "$(realpath -m "$WORK")/" in
  "$(realpath -m "$HERE")/"*) ;;
  *) echo "Refusing work directory outside $HERE: $WORK" >&2; exit 2 ;;
esac

cat > "$CMD" <<'BOOT'
echo "GBOS U-Boot direct-kernel probe"
setenv kernel_addr_r 0x90000000
setenv ramdisk_addr_r 0xa0000000
setenv fdt_addr_r 0x88000000
if virtio scan; then
  if load virtio 0:1 ${kernel_addr_r} /Image; then
    setenv kernel_size ${filesize}
    if load virtio 0:1 ${ramdisk_addr_r} /initrd.img; then
      setenv ramdisk_size ${filesize}
      if load virtio 0:1 ${fdt_addr_r} /board.dtb; then
        booti ${kernel_addr_r} ${ramdisk_addr_r}:${ramdisk_size} ${fdt_addr_r}
      fi
    fi
  fi
fi
echo "GBOS_UBOOT_PROBE_BOOT_FAILED"
BOOT

"$WORK/u-boot/tools/mkimage" -A arm64 -T script -C none \
  -n "GBOS-X1P U-Boot direct boot probe" -d "$CMD" "$SCRIPT"

# This is a regular file image, not a physical block device.
rm -f -- "$ESP"
truncate -s 256M "$ESP"
mformat -i "$ESP" -F -v GBOSPROBE ::
mcopy -i "$ESP" "$KERNEL" ::/Image
mcopy -i "$ESP" "$INITRD" ::/initrd.img
mcopy -i "$ESP" "$DTB" ::/board.dtb
mcopy -i "$ESP" "$SCRIPT" ::/boot.scr

printf '\nInput checksums:\n'
sha256sum "$KERNEL" "$INITRD" "$DTB" "$ESP"
printf '\nStarting disposable QEMU session. Exit with Ctrl-A X.\n'

exec "$QEMU" \
  -machine virt,virtualization=on,gic-version=3 \
  -cpu cortex-a76 -m 4G -smp 4 \
  -bios "$UBOOT" \
  -drive if=none,id=stick,format=raw,file="$ESP",readonly=on \
  -device virtio-blk-device,drive=stick \
  -display none -serial mon:stdio -no-reboot
