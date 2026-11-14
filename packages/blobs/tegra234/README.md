# BOOTAA64.efi

## What it is

`BOOTAA64.efi` is the NVIDIA L4TLauncher. It is an AArch64 UEFI application.

## Scope

The launcher targets Tegra234 (Jetson Orin family). It is not Orin NX specific.
Board differences come from the DTB and the extlinux config.

## Source

- JetPack 7.2.1 / Jetson Linux R39.2.1.
- Copied from `Linux_for_Tegra/bootloader/BOOTAA64.efi`.
- Upstream source: https://github.com/NVIDIA/edk2-nvidia (`Silicon/NVIDIA/Application/L4TLauncher`).
- License: NVIDIA L4T BSP license. The upstream source uses BSD-2-Clause-Patent.

## SHA256

```
a848c03d3990b9d79c17e0d125e2f5eb149e85c1045388b37161baf05a603c7e  BOOTAA64.efi
```

## Use

The build copies the file to `EFI/BOOT/BOOTAA64.efi` on the ESP.
The vendor UEFI runs it.
The launcher reads `/boot/extlinux/extlinux.conf` from the GPT partition named `APP`.

## Update

1. Copy `BOOTAA64.efi` from the matching `Linux_for_Tegra/bootloader/`.
2. Update the SHA256 above.
3. Keep `TEGRA234_OOT_TAG` and the kernel branch aligned with the L4T release.
