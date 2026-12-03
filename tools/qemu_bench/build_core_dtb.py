#!/usr/bin/env python3
# Assembla un DTB "core" dal virt.dtb decompilato: root + cpus + timer + psci +
# interrupt-controller + uart + (opzionale: altre sezioni via argv).
# Uso: build_core_dtb.py <virt.dtb> <out.dtb> [extra-path ...]
import subprocess, sys, re, os

DTC = os.environ.get('DTCCMD', '/home/zero89/gbos-usb/prefix/usr/bin/dtc')
virt, out = sys.argv[1], sys.argv[2]
extra = sys.argv[3:]

dts = subprocess.run([DTC, '-I', 'dtb', '-O', 'dts', virt],
                     capture_output=True, text=True).stdout

# estrae i nodi top-level richiesti (con il loro corpo, gestendo annidamento)
def extract_node(name):
    m = re.search(r'^\t(%s)\s*\{' % re.escape(name), dts, re.M)
    if not m:
        return None
    start = m.start()
    depth = 0
    i = dts.index('{', start)
    j = i
    while True:
        if dts[j] == '{':
            depth += 1
        elif dts[j] == '}':
            depth -= 1
            if depth == 0:
                end = dts.index(';', j)
                return dts[start:end + 1]
        j += 1

keep = ['cpus', 'timer', 'psci', 'intc@8000000', 'pl011@9000000', 'apb-pclk'] + extra
use_orig_chosen = os.environ.get('ORIG_CHOSEN', '') == '1'
nodes = []
for n in keep:
    s = extract_node(n)
    if s:
        nodes.append(s)
        print(f'nodo: {n} OK ({len(s)} byte dts)')
    else:
        print(f'nodo: {n} MANCANTE (skip)')

body = '\n\n'.join(nodes)
chosen_block = ''
if use_orig_chosen:
    s = extract_node('chosen')
    if s:
        chosen_block = s
        print('chosen ORIGINALE (con eventuali seed) incluso')
    else:
        print('chosen originale mancante: uso il sintetico')
if not chosen_block:
    chosen_block = '''\tchosen {
\t\tstdout-path = "serial0:115200n8";
\t};
\taliases {
\t\tserial0 = &uart0;
\t};'''

core = f'''\t#address-cells = <0x02>;
\t#size-cells = <0x02>;
\tinterrupt-parent = <0x8002>;
\tmodel = "linux,dummy-virt-core";
\tcompatible = "linux,dummy-virt";

{body}

{chosen_block}
'''
# rinomina il label del uart per &uart0
core = core.replace('pl011@9000000', 'uart0: pl011@9000000', 1)
open('core.dts.part', 'w').write(core)
full = '/dts-v1/;\n\n/ {\n' + core + '};\n'
open('core.dts', 'w').write(full)
subprocess.run([DTC, '-I', 'dts', '-O', 'dtb', '-o', out, 'core.dts'],
               capture_output=True)
print(f'scritto {out}')
