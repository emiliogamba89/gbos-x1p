# U-Boot direct-kernel boot probe

Status: **experimental; QEMU/ThinkBook execution is pending**.

## Purpose

The mica kernel has reached Android init when entered through QEMU's direct `-kernel` path, but the EFI-stub path failed in the earlier tests. This probe isolates the bootloader handoff: U-Boot loads the raw ARM64 `Image`, an initramfs probe and the Lenovo ThinkBook DTB, then enters the kernel through the ARM64 Linux boot protocol using `booti`.

This does not prove that the mica kernel will run on QEMU's virtual board or on the ThinkBook. It tests only the U-Boot loading and handoff path.

## Build U-Boot for QEMU

On Linux (ARM64 or x86_64) install:

```bash
sudo apt install git make gcc-aarch64-linux-gnu binutils-aarch64-linux-gnu \
  bison flex libssl-dev device-tree-compiler python3 python3-pyelftools \
  mtools qemu-system-arm
```

Then run:

```bash
bash tools/uboot_probe/build_qemu_uboot.sh
```

The script builds upstream U-Boot tag `v2025.10` with `qemu_arm64_defconfig`. Override the tag with `UBOOT_REF` if needed. The output is a QEMU firmware binary, **not** an AArch64 UEFI application for the Lenovo.

## Prepare and launch

Supply existing local files; no Google recovery image is downloaded or modified:

```bash
GBOS_KERNEL=/absolute/path/kernel.Image \
GBOS_INITRD=/absolute/path/initrd-probe.cpio.gz \
GBOS_DTB=/absolute/path/x1p42100-lenovo-thinkbook-16.dtb \
  bash tools/uboot_probe/run_qemu_probe.sh
```

The script creates a disposable MBR/FAT image under `tools/uboot_probe/work/`, with one FAT32 partition, and attaches it read-only to QEMU. It never accepts a block-device destination and never flashes a USB drive.

At the U-Boot prompt, enter the commands printed by the script. In particular, the image is partitioned, so the correct device is `virtio 0:1` (not partition 0):

```text
virtio scan
setenv kernel_addr_r 0x90000000
setenv ramdisk_addr_r 0xa0000000
setenv fdt_addr_r 0x88000000
fatload virtio 0:1 ${kernel_addr_r} /Image
setenv kernel_size ${filesize}
fatload virtio 0:1 ${ramdisk_addr_r} /initrd.img
setenv ramdisk_size ${filesize}
fatload virtio 0:1 ${fdt_addr_r} /board.dtb
booti ${kernel_addr_r} ${ramdisk_addr_r}:${ramdisk_size} ${fdt_addr_r}
```

Expected evidence is the probe initramfs marker on the serial console (and subsequent kernel messages). A failure before the marker must be classified by the last U-Boot/kernel message; do not infer a ThinkBook hardware problem from a QEMU-only failure.

## ThinkBook phase — deliberately not implemented

Only after the QEMU handoff is reproducible should we evaluate an AArch64 U-Boot EFI application or another supported chainload route. The QEMU `u-boot.bin` is not interchangeable with `BOOTAA64.EFI`.

Before any physical boot, verify U-Boot EFI-app support, USB filesystem access, EFI memory-map/ExitBootServices behavior, load addresses, and reserved-memory overlap. Initially pass the **unmodified** Lenovo DTB. Do not remove Qualcomm `no-map` reservations as a generic workaround: prior hardware experiments panicked and that change is not validated.

## Safety

- Main branch is unchanged; this work belongs on `feature/uboot-dtbloader`.
- QEMU writes only a regular image file in the probe work directory.
- No script in this directory writes to `/dev/sdX`, `/dev/nvme*`, the Windows EFI System Partition, or the ThinkBook internal SSD.
- A successful QEMU test is not a bare-metal success.
