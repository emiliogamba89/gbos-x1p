# U-Boot direct-kernel boot probe

Status: **experimental design; not yet executed on QEMU or ThinkBook**.

## Why this exists

The current GBOS-X1P investigation found that the mica kernel reaches Android init when entered through QEMU's direct `-kernel` path, but fails through the EFI-stub path. This probe tests the narrower hypothesis that a bootloader can load the ARM64 raw `Image`, initrd and Lenovo DTB and enter the kernel using the ARM64 Linux boot protocol (`booti`), without invoking the kernel EFI stub.

This is deliberately separate from the existing USB builder. It does not write to a physical disk, change the default branch, alter the recovery image, or install anything on the ThinkBook.

## Phase A: QEMU proof of concept

The scripts in `tools/uboot_probe/` build upstream U-Boot for QEMU ARM64 and create a disposable FAT disk image containing three caller-supplied assets:

- the raw ARM64 kernel Image (not an Android boot.img);
- the initrd/initramfs probe;
- the Lenovo ThinkBook 16 G7 QOY DTB.

The U-Boot script loads these files from a virtual virtio disk and executes `booti`. The QEMU disk is a regular file created under the probe work directory.

### Build U-Boot

On an ARM64 or x86_64 Linux host with cross-build tools:

```bash
sudo apt install git make gcc gcc-aarch64-linux-gnu binutils-aarch64-linux-gnu \
  bison flex libssl-dev device-tree-compiler python3 python3-pyelftools
bash tools/uboot_probe/build_qemu_uboot.sh
```

The build script checks out the pinned U-Boot release (override with `UBOOT_REF`) into the probe work directory and builds `qemu_arm64_defconfig`. This QEMU build is a test harness, **not** the UEFI application build intended for the Lenovo.

### Prepare and run the probe

Set the paths to already-built assets. For the current experiment these should be the mica raw kernel Image, the minimal probe initrd, and the unmodified Lenovo DTB. Do not use a vendor ramdisk or a complete Android boot image as the initrd unless it has first been assembled into the format expected by the probe.

```bash
GBOS_KERNEL=/absolute/path/to/kernel.Image \
GBOS_INITRD=/absolute/path/to/initrd-probe.cpio.gz \
GBOS_DTB=/absolute/path/to/x1p42100-lenovo-thinkbook-16.dtb \
  bash tools/uboot_probe/run_qemu_probe.sh
```

The script creates a FAT image in `tools/uboot_probe/work/`, installs a U-Boot boot script, and starts QEMU with U-Boot as its firmware. It never accepts a block-device path as output. The boot script saves each file size before loading the next file and then calls:

```text
booti <kernel_addr_r> <ramdisk_addr_r>:<ramdisk_size> <fdt_addr_r>
```

Expected success marker: the initrd's own probe marker (for example `GBOS_X1P_PROBE_STARTED`) appears on the serial console. A successful QEMU test validates only the U-Boot `booti` command path and asset handoff; it does not prove that the mica kernel can run on QEMU virt or on the ThinkBook.

## Phase B: ThinkBook UEFI integration — not implemented yet

Only after Phase A is reproducible should we build or obtain an AArch64 U-Boot EFI application and chainload it from the Lenovo UEFI/GRUB environment. The QEMU `u-boot.bin` output is not interchangeable with `BOOTAA64.EFI`.

Before a physical test, verify:

1. U-Boot EFI application starts on the ThinkBook with Secure Boot disabled.
2. U-Boot can read the external USB ESP and locate the three assets.
3. Its memory map does not overwrite firmware-reserved regions or the DTB's reserved-memory ranges.
4. The DTB is passed unchanged initially; do not strip `no-map` reservations as a boot workaround.
5. Serial/pstore logging is available and the test has a bounded reboot/poweroff path.

The existing `no-map` experiments are not considered resolved. Never remove reserved-memory protections simply to make the kernel boot.

## Safety and limitations

- Use a disposable image file and an external USB device only.
- Do not point any script at `/dev/sdX`, `/dev/nvme*`, the Windows ESP, or the internal SSD.
- No script in this directory flashes media or modifies the recovery image.
- A QEMU success is not a hardware success.
- U-Boot EFI-app support, EFI memory-map handoff, DTB placement and the Qualcomm firmware-reserved memory layout remain open engineering tasks.
