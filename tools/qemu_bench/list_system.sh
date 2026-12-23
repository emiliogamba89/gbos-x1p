#!/usr/bin/env bash
set -uo pipefail
D=/home/zero89/erofs-utils-1.9.4/dump/dump.erofs
S=/mnt/c/Users/emili/Desktop/gbos-x1p/tools/qemu_bench/system-port/system.orig.erofs
echo "=== / (root) ==="
"$D" --path=/ --ls "$S" 2>&1 | head -25
echo "=== /system/bin (filtrati) ==="
"$D" --path=/system/bin --ls "$S" 2>&1 | grep -iE 'gsc|tpm|fwupd|update|flash|futility|crossystem|elog' | head -20
echo "=== /system/etc/init (filtrati) ==="
"$D" --path=/system/etc/init --ls "$S" 2>&1 | grep -iE 'gsc|tpm|fwupd|update|flash|futility|crossystem|elog' | head -20
