#!/usr/bin/env bash
# Test: AAVMF -> kernel mica direttamente come EFI app (NO GRUB).
# Se stampa printk kernel -> il problema e' GRUB; se muore -> AAVMF/stub.
set -uo pipefail
W=/home/zero89/gbos-usb
KERNEL="${1:-$W/esp/gbos/kernel.bin}"
cd "$W"

# ESP con il kernel COME applicazione EFI + initrd accanto
rm -rf esp-direct; mkdir -p esp-direct/EFI/BOOT
cp "$KERNEL" esp-direct/EFI/BOOT/BOOTAA64.EFI
cp "$W/esp/gbos/initrd-probe.cpio.gz" esp-direct/EFI/BOOT/initrd
"$W/prefix/usr/bin/mformat" -i esp-direct.img -C -T 524288 -h 255 -s 63 -v GRUBDIR
"$W/prefix/usr/bin/mcopy" -i esp-direct.img -s esp-direct/EFI "::EFI"
python3 - esp-direct.img nvme-direct.img <<'PY'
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

echo "=== AAVMF -> kernel EFI diretto (niente GRUB) ==="
rm -f direct-serial.log
timeout 90 qemu-system-aarch64 -M virt -cpu cortex-a76 -m 2G \
  -nographic -bios "$W/efi-prefix/usr/share/AAVMF/AAVMF_CODE.fd" \
  -machine dtb="$W/virt-compact.dtb" \
  -drive if=none,file=nvme-direct.img,format=raw,id=nv \
  -device nvme,drive=nv,serial=GBOSDIR \
  -device qemu-xhci,id=xhci \
  -device usb-storage,bus=xhci.0,drive=u0 \
  -drive if=none,file=test-disk.img,format=raw,id=u0,cache=unsafe \
  > direct-serial.log 2>&1
grep -aE 'EFI stub|Booting Linux|Linux version|Run /probe|Kernel panic|power down|Generating' direct-serial.log | head -12
echo "=== BOOTLOG ==="
"$W/prefix/usr/bin/mcopy" -i "test-disk.img@@269484032" ::/gbos-probe.log /home/zero89/probe-direct.log 2>&1 && head -6 /home/zero89/probe-direct.log
