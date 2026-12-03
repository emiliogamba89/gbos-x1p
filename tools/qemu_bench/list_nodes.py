#!/usr/bin/env python3
# Lista i nodi top-level di un DTB (nome + dimensione approssimativa in byte dts)
import sys, re, subprocess
DTC = '/home/zero89/gbos-usb/prefix/usr/bin/dtc'
path = sys.argv[1]
dts = subprocess.run([DTC, '-I', 'dtb', '-O', 'dts', path],
                     capture_output=True, text=True).stdout
lines = dts.splitlines(True)
nodes = []
i = 0
while i < len(lines):
    m = re.match(r'^\t([a-zA-Z0-9_,@.-]+)\s*\{', lines[i])
    if m:
        name = m.group(1)
        depth = 0
        j = i
        size = 0
        while j < len(lines):
            size += len(lines[j])
            depth += lines[j].count('{') - lines[j].count('}')
            if depth == 0:
                break
            j += 1
        nodes.append((name, size))
        i = j + 1
    else:
        i += 1
for name, size in nodes:
    print(f'{name}\t{size}')
