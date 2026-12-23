#!/usr/bin/env python3
# Rimuove SOLO i nodi indicati (nomi esatti) da un dts decompilato.
# Uso: remove_nodes.py <in.dts> <out.dts> <nodo1> <nodo2> ...
import sys

src = open(sys.argv[1]).read().splitlines(True)
out_path = sys.argv[2]
targets = set(sys.argv[3:])

out = []
i = 0
removed = []
while i < len(src):
    line = src[i]
    stripped = line.strip()
    name = None
    if stripped.endswith('{') and not stripped.startswith(('#', 'compatible', 'reg')):
        candidate = stripped[:-1].strip()
        # nome nodo: toutil dopo l'ultimo spazio/tab
        name = candidate.split()[-1] if candidate else None
    if name in targets:
        depth = 0
        j = i
        while j < len(src):
            depth += src[j].count('{') - src[j].count('}')
            if depth == 0:
                break
            j += 1
        removed.append(name)
        i = j + 1
        continue
    out.append(line)
    i += 1

open(out_path, 'w').write(''.join(out))
print(f'rimossi: {removed}')
