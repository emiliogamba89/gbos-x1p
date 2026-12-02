#!/usr/bin/env bash
set -euo pipefail

HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
WORK="${GBOS_UBOOT_WORK:-$HERE/work}"
UBOOT="$WORK/u-boot-qemu.bin"
KERNEL="${GBOS_KERNEL:?Set GBOS_KERNEL to a raw ARM64 kernel Image}"
INITRD="${GBOS_INITRD:?Set GBOS_INITRD to the probe initrd}"
DTB="${GBOS_DTB:?Set GBOS_DTB to the Lenovo ThinkBook DTB}"
QEMU="${QEMU_SYSTEM_AARCH64:-qemu-system-aarch64}"
ESP="$WORK/boot-probe-fat.img"
OFFSET=$((2048 * 512))

for tool in "$QEMU" mformat mcopy; do
  command -v "$tool" >/dev/null 2>&1 || { echo "Missing required tool: $tool" >&2; exit 2; }
done
for file in "$UBOOT" "$KERNEL" "$INITRD" "$DTB"; do
  [[ -f "$file" && -s "$file" ]] || { echo "Missing/empty input: $file" >&2; exit 2; }
done
mkdir -p "$WORK"
case "$(realpath -m "$WORK")/" in
  "$(realpath -m "$HERE")/"*) ;;
  *) echo "Refusing work directory outside $HERE: $WORK" >&2; exit 2 ;;
esac

# A real MBR partition table is required: U-Boot's virtio 0:1 means partition 1.
python3 - "$ESP" "$OFFSET" <<'PY'
import struct, sys
path, offset = sys.argv[1], int(sys.argv[2])
sectors = 524288  # 256 MiB FAT partition
total = offset // 512 + sectors
mbr = bytearray(512)
entry = 446
mbr[entry] = 0x00
mbr[entry + 4] = 0x0C  # FAT32 LBA
struct.pack_into("<II", mbr, entry + 8, offset // 512, sectors)
mbr[510:512] = b"\x55\xaa"
with open(path, "wb") as f:
    f.truncate(total * 512)
    f.seek(0)
    f.write(mbr)
PY
mformat -i "$ESP@@$OFFSET" -F -v GBOSPROBE ::
mcopy -i "$ESP@@$OFFSET" "$KERNEL" ::/Image
mcopy -i "$ESP@@$OFFSET" "$INITRD" ::/initrd.img
mcopy -i "$ESP@@$OFFSET" "$DTB" ::/board.dtb

printf '\nInput checksums:\n'
sha256sum "$KERNEL" "$INITRD" "$DTB" "$ESP"
printf '\nStarting disposable QEMU session. At the U-Boot prompt run:\n'
cat <<'COMMANDS'
virtio scan
setenv kernel_addr_r 0x90000000
setenv ramdisk_addr_r 0xa0000000
setenv fdt_addr_r 0x88000000
fatload virtio 0:1 ${kernel_addr_r} /Image
setenv kernel_size ${filesize}
fatload virtio 0:1 ${ramdisk_addr_r} /initrd.img
setenv ramdisk_size ${filesize}
fatload virtio 0:1 ${fdt_addr_r} /board.dtb
booti ${kernel_addr_r} ${ramdisk_addr_r}:${ramdisk_size} ${fdt_addr_r}
COMMANDS
printf '\nExit QEMU with Ctrl-A X. This test never writes to a physical disk.\n'

exec "$QEMU" \
  -machine virt,virtualization=on,gic-version=3 \
  -cpu cortex-a76 -m 4G -smp 4 \
  -bios "$UBOOT" \
  -drive if=none,id=stick,format=raw,file="$ESP",readonly=on \
  -device virtio-blk-device,drive=stick \
  -display none -serial mon:stdio -no-reboot
