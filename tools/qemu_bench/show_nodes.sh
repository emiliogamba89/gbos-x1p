#!/usr/bin/env bash
cd /home/zero89/gbos-usb
./prefix/usr/bin/dtc -I dtb -O dts virt-nokiller.dtb 2>/dev/null | grep -E '^	[a-zA-Z0-9_@.-]+ \{' | head -30
