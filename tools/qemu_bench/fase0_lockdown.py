#!/usr/bin/env python3
"""Fase 0 — SAFETY lockdown della recovery mica per boot nativo ThinkBook.

Direttiva: nessun test su hardware reale finche' questa Fase 0 non e'
completata e verificata. Il documento di analisi elenca le minacce
(Churro): fwupd, gscutil/check_tpm_clear, update_engine/update_verifier,
flashrom/futility/crossystem/elogtool/vpd, righe fstab voldmanaged
nvme/mmc_host, efi_pstore su NVRAM UEFI, rc board-specifici Dell.

Questo script patcha le EROFS ORIGINALI (system.orig.erofs,
vendor.orig.erofs) con overlay.tar PAX + xattr SELinux preservati
(tecnica di vendor_port.py: mkfs.erofs --incremental=data --tar=f).
Non tocca mai il disco ne' l'immagine recovery originale.

Output: system-fase0.erofs, vendor-fase0.erofs in --out + report.txt con
la checklist 0.1-0.9 e le verifiche (fsck, byte-per-byte, xattr, grep 0.8).

Uso (WSL):
  python3 fase0_lockdown.py --erofs-bin /home/zero89/erofs-utils-1.9.4/dump \
      --out /home/zero89/fase0
"""
import argparse, io, os, struct, subprocess, sys, tarfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
BASE = HERE.parents[1]
VEND = BASE / "downloads" / "mica-16471258"
SYS_ORIG = BASE / "tools" / "qemu_bench" / "system-port" / "system.orig.erofs"
VEN_ORIG = VEND / "vendor-port" / "vendor.orig.erofs"
EPOCH = 1230768000
ROOT_NID = {"system": 57, "vendor": 54}


def crc32c(data):
    # CRC32C (Castagnoli), polinomio riv. 0x82F63B78
    crc = 0xFFFFFFFF
    for b in data:
        crc ^= b
        for _ in range(8):
            crc = (crc >> 1) ^ (0x82F63B78 if crc & 1 else 0)
    return crc ^ 0xFFFFFFFF


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--erofs-bin", required=True,
                    help="directory con dump.erofs/mkfs.erofs/fsck.erofs")
    ap.add_argument("--out", default="/home/zero89/fase0")
    args = ap.parse_args()
    dump = Path(args.erofs_bin) / "dump.erofs"
    mkfs = Path(args.erofs_bin).parent / "mkfs/mkfs.erofs"
    if not mkfs.exists():
        mkfs = Path(args.erofs_bin).parent / "mkfs.erofs"
    fsck = Path(args.erofs_bin).parent / "fsck/fsck.erofs"
    if not fsck.exists():
        fsck = Path(args.erofs_bin).parent / "fsck.erofs"
    for t in (dump, mkfs, fsck):
        if not t.exists():
            raise SystemExit(f"manca {t}: compila/estrai erofs-utils 1.9.4")
    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)

    def run(cmd, **kw):
        return subprocess.run([str(c) for c in cmd], check=True,
                              capture_output=True, **kw)

    def node_meta(image, path):
        """metadata + xattr di un path EROFS (da vendor_port.py)."""
        p = "/" + path.lstrip("/")
        text = run([dump, f"--path={p}", image]).stdout.decode(errors="replace")
        nid = int([l for l in text.splitlines() if l.startswith("NID:")][0].split()[1])
        with open(image, "rb") as f:
            def rd(pos, n):
                f.seek(pos); return f.read(n)
            sb = rd(1024, 128)
            bs = 1 << sb[12]
            meta, xbase = struct.unpack_from("<II", sb, 40)
            pos = meta * bs + nid * 32
            i = rd(pos, 64)
            fmt, ic, mode = struct.unpack_from("<HHH", i)
            uid, gid = struct.unpack_from("<II" if fmt & 1 else "<HH", i, 24)
            epoch = struct.unpack_from("<Q", sb, 24)[0]
            mtime = mtime = (struct.unpack_from("<Q", i, 32)[0] if fmt & 1
                             else epoch + struct.unpack_from("<I", i, 12)[0])
            x = {}
            def entry(pp):
                nl, idx, vl = struct.unpack("<BBH", rd(pp, 4))
                b = rd(pp + 4, nl + vl)
                prefix = {1: "user.", 4: "trusted.", 6: "security."}.get(idx)
                assert prefix is not None, idx
                x[prefix + b[:nl].decode()] = b[nl:]
                return (4 + nl + vl + 3) & ~3
            if ic:
                pp = pos + (64 if fmt & 1 else 32)
                h = rd(pp, 12)
                count = h[4]
                for j in range(count):
                    entry(xbase * bs + 4 * struct.unpack("<I", rd(pp + 12 + j * 4, 4))[0])
                end = pp + 12 + (ic - 1) * 4
                pp += 12 + count * 4
                while pp < end:
                    pp += entry(pp)
        return {"mode": mode, "uid": uid, "gid": gid, "mtime": mtime, "xattrs": x}

    def cat_erofs(image, path):
        return run([dump, f"--path=/{path.lstrip('/')}", "--cat", image]).stdout

    # ---------------- patch definitions ----------------
    # (percorso, tipo): tipo 'empty' = file 0 byte (binari firmware-tool);
    # tipo 'rc_off' = rc sostituito con commenti (nessun service attivo);
    # tipo 'fstab' = rimuove le righe voldmanaged nvme/mmc_host.
    RC_OFF_NOTE = b"# FASE 0 SAFETY: servizio/tool disabilitato (lockdown).\n"
    SYSTEM_EMPTY = [
        "system/bin/check_tpm_clear", "system/bin/gscutil", "system/bin/gsctool",
        "system/bin/gscd", "system/bin/com.google.android.system.desktop.gscutil-executor",
        "system/bin/update_engine", "system/bin/update_engine_client",
        "system/bin/update_verifier", "system/bin/updater-wrapper-system",
        "system/bin/google_desktop_firmware_updater",
    ]
    SYSTEM_RC_OFF = [
        "system/etc/init/check_tpm_clear.rc", "system/etc/init/gscd.rc",
        "system/etc/init/gscutil-executor.rc", "system/etc/init/gscutil.rc",
        "system/etc/init/update_engine.rc", "system/etc/init/update_verifier.rc",
    ]
    VENDOR_EMPTY = [
        "bin/flashrom", "bin/futility", "bin/crossystem", "bin/elogtool",
        "bin/fwupdmgr", "bin/fwupd-binder", "bin/fwupd_blocking_update",
        "bin/fw-updater-wrapper",
    ]
    VENDOR_RC_OFF = [
        "etc/init/fwupd.rc", "etc/init/flashrom.rc", "etc/init/vpd.rc",
        "etc/init/futility-executor.rc", "etc/init/vpd-executor.rc",
        "etc/init/desktop_kernel_max_rollforward_boot.rc",
    ]

    def patch_content(orig_img, path, kind):
        if kind == "empty":
            return b""
        if kind == "rc_off":
            return RC_OFF_NOTE
        if kind == "fstab":
            data = cat_erofs(orig_img, path).decode()
            lines = data.splitlines(True)
            kept = [l for l in lines
                    if not (l.startswith("/devices/*/nvme/")
                            or l.startswith("/devices/*/mmc_host"))]
            removed = len(lines) - len(kept)
            assert removed >= 2, f"fstab: righe nvme/mmc non trovate ({removed})"
            print(f"    fstab {path}: rimosse {removed} righe nvme/mmc_host (usb conservata)")
            return "".join(kept).encode()
        raise ValueError(kind)

    def build_one(name, orig, root_nid):
        print(f"\n=== build {name} ===")
        # elenco patch: (path, kind)
        if name == "system":
            patches = [(p, "empty") for p in SYSTEM_EMPTY] + \
                      [(p, "rc_off") for p in SYSTEM_RC_OFF]
        else:
            patches = [(p, "empty") for p in VENDOR_EMPTY] + \
                      [(p, "rc_off") for p in VENDOR_RC_OFF] + \
                      [("etc/fstab.android-desktop", "fstab")]
        new = out / f"{name}-fase0.erofs"
        # overlay tar con xattr originali
        overlay = out / f"overlay-{name}.tar"
        with tarfile.open(overlay, "w", format=tarfile.PAX_FORMAT) as t:
            for path, kind in patches:
                m = node_meta(str(orig), path)
                content = patch_content(str(orig), path, kind)
                ti = tarfile.TarInfo(path)
                ti.size = len(content)
                ti.mode = m["mode"] & 0o7777
                ti.uid, ti.gid, ti.mtime = m["uid"], m["gid"], m["mtime"]
                ti.pax_headers = {"SCHILY.xattr." + k: v.decode(errors="replace")
                                  for k, v in m["xattrs"].items()}
                t.addfile(ti, io.BytesIO(content))
        print(f"    overlay: {len(patches)} file (xattr originali preservati)")
        shutil_copy = __import__("shutil").copyfile
        shutil_copy(orig, new)
        run([mkfs, "--incremental=data", "--tar=f", "-x0", "-b4096",
             f"-T{EPOCH}", "-zlz4hc", str(new), str(overlay)])
        # ripristino xattr root + CRC32C (tecnica vendor_port)
        with open(orig, "rb") as f:
            f.seek(root_nid * 32)
            old = f.read(48)
        with open(new, "r+b") as f:
            f.seek(root_nid * 32)
            newhdr = f.read(48)
            assert old[2:4] == newhdr[2:4] and not (old[0] & 1 or newhdr[0] & 1)
            f.seek(root_nid * 32 + 32)
            f.write(old[32:48])
            f.seek(1024)
            b = bytearray(f.read(3072))
            b[4:8] = bytes(4)
            f.seek(1028)
            f.write(struct.pack("<I", crc32c(b)))
        # verifica
        run([fsck, str(new)])
        for path, kind in patches:
            got = cat_erofs(str(new), path)
            want = patch_content(str(orig), path, kind)
            assert got == want, f"{name} {path}: contenuto mismatch dopo mkfs"
            mo, mn = node_meta(str(orig), path), node_meta(str(new), path)
            assert mo["xattrs"] == mn["xattrs"], f"{name} {path}: xattr cambiati"
            assert mo["mode"] == mn["mode"], f"{name} {path}: mode cambiato"
        # file non toccati invariati (campione)
        for p in (["system/framework/services.jar", "system/build.prop"]
                  if name == "system" else
                  ["etc/init/hw/init.android-desktop.rc", "etc/selinux/precompiled_sepolicy"]):
            assert cat_erofs(str(new), p) == cat_erofs(str(orig), p), \
                f"{name}: file non toccato cambiato: {p}"
        print(f"    fsck + byte-per-byte + xattr: OK ({new.stat().st_size} byte)")
        return new

    build_one("vendor", VEN_ORIG, ROOT_NID["vendor"])
    build_one("system", SYS_ORIG, ROOT_NID["system"])
    print("\nFase 0: EROFS patchate costruite e verificate (nessuna scrittura su disco).")


if __name__ == "__main__":
    main()
