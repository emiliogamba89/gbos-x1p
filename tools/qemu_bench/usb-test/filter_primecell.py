#!/usr/bin/env python3
# Rimuove dal dts (decompilato) i nodi con compatible "arm,primecell"
# (CoreSight: STM/TPDM/TPDA/funnel) — classe che fa crashare il kernel GKI
# mica nel percorso GRUB/EFI (amba_read_periphid -> external abort su QEMU;
# prudenza: rimuoverli anche su hardware).
# Uso: filter_primecell.py <in.dts> <out.dts>
import sys

src = open(sys.argv[1]).read().splitlines(True)

def node_is_primecell(lines, start, end):
    """un nodo e' primecell se il suo compatible (diretto, non nei figli)
    contiene arm,primecell: la proprieta' e' a profondita' +1 del nodo."""
    depth_open = lines[start].count('{') - lines[start].count('}')
    for j in range(start + 1, end):
        d = depth_open + lines[j].count('{') - lines[j].count('}')
        if d <= 0:
            break
        if 'arm,primecell' in lines[j] and 'compatible' in lines[j]:
            return True
    return False

out = []
i = 0
removed = 0
while i < len(src):
    line = src[i]
    if line.lstrip().startswith(('compatible',)) is False and line.rstrip().endswith('{') and not line.lstrip().startswith(('compatible',)):
        # possibile apertura nodo: verificare che sia tipo "\tname {"
        stripped = line.strip()
        if stripped.endswith('{') and not stripped.startswith(('compatible', 'reg', 'interrupts', 'clocks', '#')):
            # trova la chiusura bilanciata
            depth = 0
            j = i
            while j < len(src):
                depth += src[j].count('{') - src[j].count('}')
                if depth == 0:
                    break
                j += 1
            if node_is_primecell(src, i, j):
                removed += 1
                # salta anche la riga ';' che segue la chiusura
                k = j + 1
                while k < len(src) and src[k].strip() in ('', ';'):
                    k += 1
                i = k
                continue
    out.append(line)
    i += 1

open(sys.argv[2], 'w').write(''.join(out))
print(f'rimossi {removed} nodi primecell/CoreSight')
