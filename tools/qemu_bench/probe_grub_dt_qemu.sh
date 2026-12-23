#!/usr/bin/env bash
# Fase 1.1 — Validazione QEMU del percorso GRUB -> devicetree -> EFI stub
# con la DTB Lenovo (metodo del repo Fedora sul nostro stesso ThinkBook).
# Requisiti del documento: DTB Lenovo ORIGINALE senza modifiche no-map per il
# primo probe; efi_pstore.pstore_disable=1 (Fase 0.5); earlycon.
# Nota tecnica (verificata): earlycon=efifb NON e' supportato dal kernel mica
# (CONFIG_FRAMEBUFFER_CONSOLE/FB_EFI assenti); earlycon=efi e' quello attivo
# (CONFIG_EFI_EARLYCON=y). In QEMU aggiungiamo anche earlycon=pl011 per la
# seriale (il ThinkBook non ha seriale: qui e' solo il banco di test).
set -uo pipefail
W=/home/zero89/gbos-usb
KERNEL="$W/esp/gbos/kernel.bin"
CMD="rdinit=/probe ignore_loglevel panic=10 nokaslr efi_pstore.pstore_disable=1 earlycon=efi earlycon=pl011,mmio32,0x09000000 console=ttyAMA0"
cd "$W"
export LD_LIBRARY_PATH="$W/prefix/usr/lib/aarch64-linux-gnu:${LD_LIBRARY_PATH:-}"
GDIR="$W/prefix/usr/lib/grub/arm64-efi"

build_esp() {
  local dtb="$1" tag="$2"
  rm -rf "memdisk-$tag" "esp-$tag"
  mkdir -p "memdisk-$tag/boot/grub" "esp-$tag/EFI/BOOT" "esp-$tag/gbos"
  # grub.cfg nel memdisk (prefix) -> source del custom.cfg dedicato
  # (non rigenerato: metodo Fedora)
  cat > "memdisk-$tag/boot/grub/grub.cfg" <<'CFG2'
search --no-floppy --set=root --label GRUBDBG
source /gbos/custom.cfg
CFG2
  cat > "esp-$tag/gbos/custom.cfg" <<CFG
set default=0
set timeout=1
menuentry 'Fase 1.1 $tag' {
    linux /gbos/kernel.bin $CMD
    devicetree /gbos/board.dtb
    initrd /gbos/initrd-probe.cpio.gz
}
CFG
  tar -cf "memdisk-$tag.tar" -C "memdisk-$tag" boot
  "$W/prefix/usr/bin/grub-mkimage" -O arm64-efi -d "$GDIR" \
    -m "memdisk-$tag.tar" -o "esp-$tag/EFI/BOOT/BOOTAA64.EFI" \
    -p '(memdisk)/boot/grub' \
    linux fdt gzio normal part_msdos fat configfile echo ls boot memdisk tar search search_label
  cp "$KERNEL" "esp-$tag/gbos/kernel.bin"
  cp "$W/esp/gbos/initrd-probe.cpio.gz" "esp-$tag/gbos/"
  cp "$dtb" "esp-$tag/gbos/board.dtb"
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
}

run_one() {
  local tag="$1" dtb="$2"
  echo "=== Fase 1.1: $tag (DTB: $dtb) ==="
  build_esp "$dtb" "$tag"
  cp -f "$W/usbdisk.img" "$W/test-disk-$tag.img"
  rm -f "f11-$tag-serial.log"
  timeout 150 qemu-system-aarch64 -M virt -cpu cortex-a76 -m 2G \
    -nographic -bios "$W/efi-prefix/usr/share/AAVMF/AAVMF_CODE.fd" \
    -drive if=none,file="nvme-$tag.img",format=raw,id=nv \
    -device nvme,drive=nv,serial=GBOSF11 \
    -device qemu-xhci,id=xhci \
    -device usb-storage,bus=xhci.0,drive=u0 \
    -drive if=none,file="test-disk-$tag.img",format=raw,id=u0,cache=unsafe \
    > "f11-$tag-serial.log" 2>&1
  tr -d '\033' < "f11-$tag-serial.log" | sed 's/\[[0-9;]*[A-Za-z]//g' | \
    grep -aE 'Booting Linux on|Linux version|Run /probe|Kernel panic|power down|amba_read|Data Abort|reboot' | head -8
  echo "--- BOOTLOG ($tag) ---"
  "$W/prefix/usr/bin/mcopy" -i "test-disk-$tag.img@@269484032" ::/gbos-probe.log \
    "/home/zero89/probe-f11-$tag.log" 2>&1 && \
    head -4 "/home/zero89/probe-f11-$tag.log" || echo "(nessun log)"
}

# DTB virt core: hardware EMULATO da QEMU (cpus cortex-a76, GICv2, psci hvc)
# -> il kernel mica boota COMPLETAMENTE in QEMU. serve per validare il
# percorso GRUB->devicetree->EFI stub e il probe v3 (log FAT fixed-size).
# La DTB Lenovo NON e' testabile in QEMU virt: descrive CPU qcom,oryon con
# feature (LSE/MTE/PAC) che cortex-a76 non emula -> 'Undefined instruction'
# a t=0. E' un artefatto del banco di test, NON un bug della DTB Lenovo.
python3 /mnt/c/Users/emili/Desktop/gbos-x1p/tools/qemu_bench/build_core_dtb.py \
    "$W/virt-compact.dtb" "$W/virt-core.dtb" 2>/dev/null || true

# TEST A: DTB virt core -> atteso BOOT COMPLETO + probe v3 con log FAT
# fixed-size (FASE 0.9) leggibile da Windows.
run_one virtcore "$W/virt-core.dtb"
# TEST B: DTB Lenovo core (senza CoreSight) -> atteso 'Booting Linux on
# physical CPU' poi 'Undefined instruction' (hardware Qualcomm finto su
# cortex-a76). Verifica che la consegna DTB via EFI config table funziona.
run_one lenovocore "$W/dtb-lenovo-core.dtb"
# TEST C: DTB Lenovo ORIGINALE (stock, senza modifiche no-map) -> stesso
# risultato di B: conferma che il crash non dipende da no-map/CoreSight ma
# dall'hardware finto della DTB su QEMU.
run_one lenovoorig "$W/dtb-lenovo.dtb"
