#!/usr/bin/env bash
# Costruisce la USB di test GBOS v3: GRUB arm64 + kernel mica + DTB Lenovo
# (core: senza nodi primecell/CoreSight) + initrd probe con moduli vendor.
set -euo pipefail
W=/home/zero89/gbos-usb
SRC=/mnt/c/Users/emili/Desktop/gbos-x1p
V4="$SRC/downloads/mica-16471258/v4"
KVER="6.12.81-android16-6-g08dd7534bf44-ab16287118-4k"
mkdir -p "$W/prefix" "$W/esp/EFI/BOOT"
rm -rf "$W/esp/gbos"; mkdir -p "$W/esp/gbos"   # niente file stale dai build precedenti

echo "== [1] DTB Lenovo core (tb16 senza primecell/CoreSight) =="
if [ ! -s "$W/dtb-lenovo-core.dtb" ]; then
  bash "$(dirname "$(readlink -f "$0")")/build_lenovo_core_dtb.sh"
fi
cp "$W/dtb-lenovo-core.dtb" "$W/esp/gbos/dtb-lenovo-core.dtb"
ls -la "$W/esp/gbos/dtb-lenovo-core.dtb"
# DTB Lenovo ORIGINALE (stock) per TEST A: deve essere presente nell'ESP,
# altrimenti GRUB non la trova e lo stub genera una DTB vuota.
if [ -s "$W/dtb-lenovo.dtb" ]; then
  cp "$W/dtb-lenovo.dtb" "$W/esp/gbos/dtb-lenovo.dtb"
  ls -la "$W/esp/gbos/dtb-lenovo.dtb"
else
  echo "ERRORE: dtb-lenovo.dtb (originale) manca in $W" >&2
  exit 1
fi

echo "== [2] scarico/estraggo i tool (senza root) =="
cd "$W"
for p in grub-common grub-efi-arm64-bin mtools device-tree-compiler cpio busybox-static; do
  ls "${p}_"*.deb >/dev/null 2>&1 || apt download "$p" >/dev/null 2>&1 || true
done
for p in grub-common grub-efi-arm64-bin mtools device-tree-compiler cpio busybox-static; do
  dpkg-deb -x "${p}_"*_arm64.deb "$W/prefix" 2>/dev/null || dpkg-deb -x "${p}_"*_all.deb "$W/prefix" 2>/dev/null || true
done
export PATH="$W/prefix/usr/bin:$PATH"
export LD_LIBRARY_PATH="$W/prefix/usr/lib/aarch64-linux-gnu:$W/prefix/lib/aarch64-linux-gnu:${LD_LIBRARY_PATH:-}"
BB=""
for c in "$W"/prefix/usr/bin/busybox "$W"/prefix/bin/busybox; do
  [ -x "$c" ] && BB="$c" && break
done
[ -n "$BB" ] || { echo "ERRORE: busybox non estratto"; exit 1; }
echo "busybox: $BB"

echo "== [3] probe init statico (v2 con modprobe) =="
gcc -O2 -static -o "$W/esp/gbos/probe" "$SRC/tools/qemu_bench/usb-test/probe.c" 2>&1 | grep -E 'error|Error' || true
ls -la "$W/esp/gbos/probe"

echo "== [4] initrd: probe + busybox + moduli vendor (modules.load) =="
rm -rf "$W/initrd-tree"; mkdir -p "$W/initrd-tree"
cp "$W/esp/gbos/probe" "$W/initrd-tree/probe"
chmod 755 "$W/initrd-tree/probe"
mkdir -p "$W/initrd-tree/bin" "$W/initrd-tree/dev" "$W/initrd-tree/proc"
mkdir -p "$W/initrd-tree/sys" "$W/initrd-tree/tmp" "$W/initrd-tree/log"
cp "$BB" "$W/initrd-tree/bin/busybox"
chmod 755 "$W/initrd-tree/bin/busybox"
# moduli vendor dal platform cpio, nella dir della versione kernel
mkdir -p "$W/initrd-tree/lib/modules/$KVER"
rm -rf "$W/vendor-cpio"; mkdir -p "$W/vendor-cpio"
cd "$W/vendor-cpio"
"$W/prefix/usr/bin/cpio" -id --quiet < "$V4/vendor_0_platform.cpio" || true
if [ -d lib/modules ]; then
  cp lib/modules/*.ko lib/modules/modules.* "$W/initrd-tree/lib/modules/$KVER/"
fi
ls "$W/initrd-tree/lib/modules/$KVER" | wc -l
cd "$W/initrd-tree"
find . | "$W/prefix/usr/bin/cpio" -o -H newc --owner=0:0 2>/dev/null \
  | gzip -6 > "$W/esp/gbos/initrd-probe.cpio.gz"
ls -la "$W/esp/gbos/initrd-probe.cpio.gz"

echo "== [5] kernel mica + ubuntu raw + grub.cfg =="
cp "$V4/kernel.Image" "$W/esp/gbos/kernel.bin"
UBK="$W/ubuntu-Image"
if [ -s "$UBK" ]; then
  cp "$UBK" "$W/esp/gbos/vmlinuz-ubuntu"
  ls -la "$W/esp/gbos/vmlinuz-ubuntu"
else
  echo "kernel ubuntu raw assente (extract_zboot.py) - TEST B omesso" >&2
fi
cat > "$W/esp/gbos/grub.cfg" <<'CFG'
set default=0
set timeout=10
search --no-floppy --set=root --label GRUB
menuentry 'TEST A: kernel mica + DTB Lenovo ORIGINALE (stock, primo probe)' {
    linux /gbos/kernel.bin rdinit=/probe printk.devkmsg=on ignore_loglevel panic=10 panic_print=1 earlycon=efi nokaslr efi_pstore.pstore_disable=1
    devicetree /gbos/dtb-lenovo.dtb
    initrd /gbos/initrd-probe.cpio.gz
}
menuentry 'TEST B: kernel mica + DTB Lenovo core (senza CoreSight)' {
    linux /gbos/kernel.bin rdinit=/probe printk.devkmsg=on ignore_loglevel panic=10 panic_print=1 earlycon=efi nokaslr efi_pstore.pstore_disable=1
    devicetree /gbos/dtb-lenovo-core.dtb
    initrd /gbos/initrd-probe.cpio.gz
}
menuentry 'TEST C: kernel Ubuntu 6.8 raw (ACPI, riferimento firmware)' {
    linux /gbos/vmlinuz-ubuntu rdinit=/probe ignore_loglevel earlycon console=tty0 efi_pstore.pstore_disable=1
    initrd /gbos/initrd-probe.cpio.gz
}
CFG

echo "== [6] GRUB core image (via build_grub_efi.sh) =="
mkdir -p "$W/esp/EFI/BOOT"
bash "$(dirname "$(readlink -f "$0")")/build_grub_efi.sh"
ls -la "$W/esp/EFI/BOOT/BOOTAA64.EFI"

echo "== [7] FAT ESP 256MiB + BOOTLOG FAT32 1GiB (leggibile da Windows, FASE 0.9) =="
"$W/prefix/usr/bin/mformat" -i "$W/esp.img" -C -T 524288 -h 255 -s 63 -v GRUB
"$W/prefix/usr/bin/mcopy" -i "$W/esp.img" -s "$W/esp/EFI" "::EFI"
"$W/prefix/usr/bin/mcopy" -i "$W/esp.img" -s "$W/esp/gbos" "::gbos"
"$W/prefix/usr/bin/mdir" -i "$W/esp.img" ::/ | head -8
# FAT32 per il log: il kernel mica ha VFAT builtin e Windows legge FAT.
# (ext4 non e' leggibile da Windows: era un compromesso dei test precedenti.)
"$W/prefix/usr/bin/mformat" -i "$W/log.img" -C -T 2097152 -h 255 -s 63 -v BOOTLOG

echo "== [8] usbdisk.img (MBR: p1 ESP 256MiB, p2 BOOTLOG 1GiB) =="
python3 - "$W/esp.img" "$W/log.img" "$W/usbdisk.img" <<'PY'
import struct, sys
esp, logf, out = sys.argv[1], sys.argv[2], sys.argv[3]
esp_d = open(esp, 'rb').read()
log_d = open(logf, 'rb').read()
p1_lba, p1_cnt = 2048, 524288
p2_lba = p1_lba + p1_cnt
p2_cnt = (len(log_d) + 511) // 512
total = p2_lba + p2_cnt
mbr = bytearray(512)
mbr[446] = 0x80
mbr[446 + 4] = 0x0C
struct.pack_into('<II', mbr, 446 + 8, p1_lba, p1_cnt)
mbr[462 + 4] = 0x0B
struct.pack_into('<II', mbr, 462 + 8, p2_lba, p2_cnt)
mbr[510:512] = b'\x55\xaa'
with open(out, 'wb') as f:
    f.write(mbr)
    f.seek(p1_lba * 512); f.write(esp_d)
    f.seek(p2_lba * 512); f.write(log_d)
print('usbdisk.img:', total * 512, 'byte (p1', p1_cnt, 'sect, p2', p2_cnt, 'sect)')
PY
ls -la "$W/usbdisk.img"
echo "FATTO. Scrittura su chiavetta: vedi write_usb.ps1 / balenaEtcher."
