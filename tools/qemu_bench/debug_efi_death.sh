#!/usr/bin/env bash
# Diagnosi: kernel muore dopo "EFI stub: Exiting boot services..." (GRUB+AAVMF+virt).
# Modalita' (2° arg): full (DTB via devicetree) | nodtb (FDT della config table
# AAVMF) | noinitrd (senza initrd). 1° arg: kernel (default mica).
# Cattura: seriale completa + trace eccezioni/reset (-d int,cpu_reset).
set -uo pipefail
W=/home/zero89/gbos-usb
KERNEL="${1:-$W/esp/gbos/kernel.bin}"
MODE="${2:-full}"
CMDLINE="${CMDLINE:-rdinit=/probe ignore_loglevel console=ttyAMA0 panic=10}"
cd "$W"
export LD_LIBRARY_PATH="$W/prefix/usr/lib/aarch64-linux-gnu:${LD_LIBRARY_PATH:-}"

# --- ESP di test (GRUB + kernel + initrd + DTB) ---
mkdir -p esp-debug/EFI/BOOT esp-debug/gbos memdisk-debug/boot/grub
DTLINE="    devicetree /gbos/virt.dtb"
IRLINE="    initrd /gbos/initrd-probe.cpio.gz"
[ "$MODE" = nodtb ] && DTLINE=""
[ "$MODE" = noinitrd ] && IRLINE=""
cat > memdisk-debug/boot/grub/grub.cfg <<CFG
set default=0
set timeout=1
search --no-floppy --set=root --label GRUBDBG
menuentry 'EFI death debug' {
    linux /gbos/kernel.bin $CMDLINE
$DTLINE
$IRLINE
}
CFG
tar -cf memdisk-debug.tar -C memdisk-debug boot
"$W/prefix/usr/bin/grub-mkimage" -O arm64-efi -d "$W/prefix/usr/lib/grub/arm64-efi" \
  -m memdisk-debug.tar -o esp-debug/EFI/BOOT/BOOTAA64.EFI -p '(memdisk)/boot/grub' \
  linux fdt gzio normal part_msdos fat configfile echo ls boot memdisk tar search search_label
cp "$KERNEL" esp-debug/gbos/kernel.bin
cp "$W/esp/gbos/initrd-probe.cpio.gz" esp-debug/gbos/
[ -s "$W/virt.dtb" ] || timeout 10 qemu-system-aarch64 -M virt -cpu cortex-a76 -m 2G \
  -machine dumpdtb="$W/virt.dtb" -nographic >/dev/null 2>&1
cp "$W/virt.dtb" esp-debug/gbos/virt.dtb
"$W/prefix/usr/bin/mformat" -i esp-debug.img -C -T 524288 -h 255 -s 63 -v GRUBDBG
"$W/prefix/usr/bin/mcopy" -i esp-debug.img -s esp-debug/EFI "::EFI"
"$W/prefix/usr/bin/mcopy" -i esp-debug.img -s esp-debug/gbos "::gbos"
python3 - esp-debug.img nvme-debug.img <<'PY'
import struct, sys
esp, out = sys.argv[1], sys.argv[2]
esp_d = open(esp, 'rb').read()
mbr = bytearray(512)
mbr[446] = 0x80
mbr[446 + 4] = 0x0C
struct.pack_into('<II', mbr, 446 + 8, 2048, 524288)
mbr[510:512] = b'\x55\xaa'
with open(out, 'wb') as f:
    f.write(mbr)
    f.seek(2048 * 512); f.write(esp_d)
PY

echo "=== kernel: $KERNEL | mode: $MODE | cmdline: $CMDLINE | extra: ${QEMU_EXTRA:-none} ==="
rm -f efi-death-serial.log efi-death-trace.log
timeout 75 qemu-system-aarch64 -M virt -cpu cortex-a76 -m 2G ${QEMU_EXTRA:-} \
  -nographic -bios "$W/efi-prefix/usr/share/AAVMF/AAVMF_CODE.fd" \
  -drive if=none,file=nvme-debug.img,format=raw,id=nv \
  -device nvme,drive=nv,serial=GBOSDBG \
  -d int,cpu_reset -D efi-death-trace.log \
  > efi-death-serial.log 2>&1
echo "--- printk kernel? ---"
grep -aE 'Booting Linux|Linux version|Run /probe|panic|Rebooting' efi-death-serial.log | head -6 || echo "NESSUN printk kernel (morte pre-console)"
echo "--- reset CPU nel trace? ---"
grep -ac 'CPU Reset' efi-death-trace.log || true
echo "--- prime eccezioni nel trace ---"
grep -aE 'exception|Taking' efi-death-trace.log | head -8 || echo "nessuna eccezione tracciata"
echo "--- dimensioni ---"
wc -l efi-death-serial.log efi-death-trace.log
