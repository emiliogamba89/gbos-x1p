#!/usr/bin/env bash
# Costruisce il DTB Lenovo per il probe: tb16 completo (mainline) senza i nodi
# primecell/CoreSight (classe di crash amba_read_periphid nel percorso GRUB).
set -euo pipefail
W=/home/zero89/gbos-usb
DTC="$W/prefix/usr/bin/dtc"
SRC="$W/dtb-lenovo.dtb"          # mainline tb16 pulito (152KB)

cd "$W"
[ -s "$SRC" ] || { echo "manca $SRC (esegui build_dtb_lenovo.sh)"; exit 1; }
"$DTC" -I dtb -O dts "$SRC" 2>/dev/null > tb16-noprime.dts.in
python3 /mnt/c/Users/emili/Desktop/gbos-x1p/tools/qemu_bench/usb-test/filter_primecell.py \
    tb16-noprime.dts.in tb16-noprime.dts
"$DTC" -I dts -O dtb -o "$W/dtb-lenovo-core.dtb" tb16-noprime.dts 2>&1 | grep -v Warning || true

# verifiche
echo "== verifiche =="
echo -n "primecell residui: "
"$DTC" -I dtb -O dts "$W/dtb-lenovo-core.dtb" 2>/dev/null | grep -c primecell || true
echo -n "nodi usb: "
"$DTC" -I dtb -O dts "$W/dtb-lenovo-core.dtb" 2>/dev/null | grep -cE '^\t\tusb@[0-9a-f]+ \{' || true
echo -n "GIC: "
"$DTC" -I dtb -O dts "$W/dtb-lenovo-core.dtb" 2>/dev/null | grep -cE 'interrupt-controller@17000000 \{' || true
echo -n "gcc: "
"$DTC" -I dtb -O dts "$W/dtb-lenovo-core.dtb" 2>/dev/null | grep -cE 'clock-controller@100000 \{' || true
ls -la "$W/dtb-lenovo-core.dtb"
