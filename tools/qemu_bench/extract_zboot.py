#!/usr/bin/env python3
# Estrae l'Image arm64 raw dal vmlinuz Ubuntu "EFI zboot" (PE con payload
# compresso). GRUB 2.12 non supporta zboot: serve l'Image raw per TEST B.
# Formato zboot: header PE; payload compresso (gzip/lz4/lzma) a offset noto
# nel .data; l'header dell'Image decompresso deve avere magic "ARMd" a 0x38.
import sys

data = open(sys.argv[1], 'rb').read()
print(f'file: {len(data)} byte')

# cerca magic di compressione
sigs = {
    b'\x1f\x8b\x08': 'gzip',
    b'\x04\x22\x4d\x18': 'lz4',
    b'\xfd7zXZ': 'xz',
    b'\x5d\x00\x00': 'lzma',
    b'\x28\xb5\x2f\xfd': 'zstd',
}
found = {}
for sig, name in sigs.items():
    off = 0
    while True:
        i = data.find(sig, off)
        if i < 0:
            break
        found.setdefault(name, []).append(i)
        off = i + 1
for name, offs in found.items():
    print(f'{name}: {len(offs)} occorrenze, prime: {offs[:6]}')

# prova a decomprimere gzip da ciascuna occorrenze
import gzip, io
for off in found.get('gzip', [])[:8]:
    try:
        out = gzip.decompress(data[off:])
        if len(out) > 4 * 1024 * 1024 and out[0x38:0x3c] == b'ARMd':
            open(sys.argv[2], 'wb').write(out)
            print(f'OK: Image raw estratta da offset {off:#x} -> {len(out)} byte, ARMd verificato')
            sys.exit(0)
        print(f'gzip@{off:#x}: decomprime a {len(out)} byte ma non e\' un Image valido')
    except Exception as e:
        pass

# fallback lz4 (via modulo lz4 se presente)
try:
    import lz4.frame as lz4f
    for off in found.get('lz4', [])[:8]:
        try:
            out = lz4f.decompress(data[off:])
            if len(out) > 4 * 1024 * 1024 and out[0x38:0x3c] == b'ARMd':
                open(sys.argv[2], 'wb').write(out)
                print(f'OK: Image raw (lz4) da {off:#x} -> {len(out)} byte')
                sys.exit(0)
        except Exception:
            pass
except ImportError:
    print('(modulo lz4 non disponibile)')

print('ESTRAZIONE FALLITA')
sys.exit(1)
