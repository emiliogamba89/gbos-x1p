#!/usr/bin/env python3
"""Verifica Fase 0.8: grep di manutenzione su /system/etc/init e /vendor/etc/init
dei EROFS patchati. Elenca ricorsivamente le directory con dump.erofs --ls e
legge i file con --cat, cercando i pattern delle minacce.
Uso: lista_init_grep.py <erofs> <path_init>
"""
import re, subprocess, sys

DUMP = "/home/zero89/erofs-utils-1.9.4/dump/dump.erofs"
PAT = re.compile(r'flashrom|futility|fwupd|gsc|tpm|crossystem|elogtool', re.I)


def run(cmd):
    return subprocess.run(cmd, check=True, capture_output=True).stdout


def ls_dir(img, path):
    out = run([DUMP, f"--path={path}", "--ls", img]).decode(errors="replace")
    entries = []
    for line in out.splitlines():
        m = re.match(r'\s+(\d+)\s+(\d+)\s+(.+)$', line)
        if m:
            nid, typ, name = int(m.group(1)), int(m.group(2)), m.group(3)
            if name in (".", ".."):
                continue
            entries.append((typ, name))
    return entries


def walk(img, path):
    for typ, name in ls_dir(img, path):
        p = path.rstrip("/") + "/" + name
        if typ == 2:  # directory
            yield from walk(img, p)
        else:
            yield p


def main():
    img, init_path = sys.argv[1], sys.argv[2]
    hits = 0
    files = 0
    for p in walk(img, init_path):
        files += 1
        try:
            data = run([DUMP, f"--path={p}", "--cat", img])
        except subprocess.CalledProcessError:
            continue
        text = data.decode(errors="replace")
        for i, line in enumerate(text.splitlines(), 1):
            if PAT.search(line):
                hits += 1
                print(f"HIT {p}:{i}: {line.strip()[:150]}")
    print(f"\n{img} {init_path}: {files} file scanned, {hits} hits")
    if hits == 0:
        print("GREP 0.8 PULITO ✓")


if __name__ == "__main__":
    main()
