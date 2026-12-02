#!/usr/bin/env bash
set -uo pipefail
cd /home/zero89/gbos-usb
T=efi-death-trace.log
echo "=== primo Data Abort: 6 righe dopo ==="
N=$(grep -n 'Data Abort' "$T" | head -1 | cut -d: -f1)
sed -n "${N},$((N+6))p" "$T"
echo "=== printk kernel? ==="
grep -aE 'Booting Linux|Linux version|Run /probe|Kernel panic|Rebooting' efi-death-serial.log | head -4 || echo "NESSUN printk kernel"
echo "=== ultimi messaggi stub sul seriale ==="
grep -a 'EFI stub' efi-death-serial.log | tail -4
