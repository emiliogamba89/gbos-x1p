#!/usr/bin/env python3
# Confronto header Image arm64 (booting.rst):
#   0x08 text_offset, 0x10 image_size (include .bss/.brk), 0x18 flags,
#   0x38 magic "ARMd", 0x3C res
# Se image_size ~ file size (senza bss) e il kernel accede a VA oltre il file,
# la .bss non viene azzerata dal loader EFI -> puntatori garbage -> data abort.
import struct, sys

def hdr(path):
    d = open(path, 'rb').read(0x80)
    text_off, img_size, flags = struct.unpack_from('<QQQ', d, 0x08)
    magic = d[0x38:0x3c]
    fsize = __import__('os').path.getsize(path)
    print(f'{path}')
    print(f'  magic={magic!r} text_offset={text_off:#x} flags={flags:#x}')
    print(f'  image_size={img_size:#x} ({img_size/1048576:.2f} MiB)  file={fsize:#x} ({fsize/1048576:.2f} MiB)')
    print(f'  bss implicita (image_size - file) = {(img_size-fsize)/1048576:.2f} MiB')
    print()

for p in sys.argv[1:]:
    try:
        hdr(p)
    except Exception as e:
        print(p, 'ERRORE', e)
