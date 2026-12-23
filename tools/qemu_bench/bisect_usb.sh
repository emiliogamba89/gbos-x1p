#!/usr/bin/env bash
# Isola: GRUB+AAVMF + DTB virt core + cmdline base vs cmdline Fase 1.1
set -uo pipefail
W=/home/zero89/gbos-usb
cd "$W"
export LD_LIBRARY_PATH="$W/prefix/usr/lib/aarch64-linux-gnu:${LD_LIBRARY_PATH:-}"
GDIR="$W/prefix/usr/lib/grub/arm64-efi"

run_cmdline() {
  local tag="$1" cmd="$2"
  rm -rf "mb-$tag" "esp-$tag"
  mkdir -p "mb-$tag/boot/grub" "esp-$tag/EFI/BOOT" "esp-$tag/gbos"
  printf 'search --no-floppy --set=root --label GRUBDBG\nsource /gbos/custom.cfg\n' > "mb-$tag/boot/grub/grub.cfg"
  cat > "esp-$tag/gbos/custom.cfg" <<CFG
set default=0
set timeout=1
menuentry 'bisetto' {
    linux /gbos/kernel.bin $cmd
    devicetree /gbos/board.dtb
    initrd /gbos/initrd-probe.cpio.gz
}
CFG
  tar -cf "mb-$tag.tar" -C "mb-$tag" boot
  "$W/prefix/usr/bin/grub-mkimage" -O arm64-efi -d "$GDIR" \
    -m "mb-$tag.tar" -o "esp-$tag/EFI/BOOT/BOOTAA64.EFI" \
    -p '(memdisk)/boot/grub' \
    linux fdt gzio normal part_msdos fat configfile echo ls boot memdisk tar search search_label
  cp "$W/esp/gbos/kernel.bin" "esp-$tag/gbos/kernel.bin"
  cp "$W/esp/gbos/initrd-probe.cpio.gz" "esp-$tag/gbos/"
  cp "$W/virt-core.dtb" "esp-$tag/gbos/board.dtb"
  "$W/prefix/usr/bin/mformat" -i "esp-$tag.img" -C -T 524288 -h 255 -s 63 -v GRUBDBG
  "$W/prefix/usr/bin/mcopy" -i "esp-$tag.img" -s "esp-$tag/EFI" "::EFI"
  "$W/prefix/usr/bin/mcopy" -i "esp-$tag.img" -s "esp-$tag/gbos" "::gbos"
  python3 - "esp-$tag.img" "nvme-$tag.img" <<'PY'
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
  cp -f "$W/usbdisk.img" "test-disk-$tag.img"
  timeout 100 qemu-system-aarch64 -M virt -cpu cortex-a76 -m 2G \
    -nographic -bios "$W/efi-prefix/usr/share/AAVMF/AAVMF_CODE.fd" \
    -drive if=none,file="nvme-$tag.img",format=raw,id=nv \
    -device nvme,drive=nv,serial=GBOSBS \
    -device qemu-xhci,id=xhci \
    -device usb-storage,bus=xhci.0,drive=u0 \
    -drive if=none,file="test-disk-$tag.img",format=raw,id=u0,cache=unsafe \
    > "bs-$tag.log" 2>&1
  echo "=== $tag"
  tr -d '\033' < "bs-$tag.log" | sed 's/\[[0-9;]*[A-Za-z]//g' | \
    grep -aE 'Run /probe|sda2 registrato|mount vfat|power down|Kernel panic' | head -5
}

run_cmdline base 'rdinit=/probe ignore_loglevel console=ttyAMA0 earlycon=pl011,mmio32,0x09000000 panic=10 nokaslr'
run_cmdline pstore 'rdinit=/probe ignore_loglevel console=ttyAMA0 earlycon=pl011,mmio32,0x09000000 panic=10 nokaslr efi_pstore.pstore_disable=1'
run_cmdline efi 'rdinit=/probe ignore_loglevel console=ttyAMA0 earlycon=efi earlycon=pl011,mmio32,0x09000000 panic=10 nokaslr'
