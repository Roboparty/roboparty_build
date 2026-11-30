#!/bin/bash
# L4TLauncher finds the rootfs by the GPT partition name "APP". The Armbian
# first-boot resize can rewrite the table and drop that name, so re-assert it.
set -u

src="$(findmnt -n -o SOURCE / 2>/dev/null || true)"
case "${src}" in
	/dev/nvme*n*p*) ;;
	*) exit 0 ;;
esac

base="$(basename "${src}")"
part="$(cat "/sys/class/block/${base}/partition" 2>/dev/null || true)"
[[ -n "${part}" ]] || exit 0

disk="$(lsblk -no PKNAME "${src}" 2>/dev/null | head -n1)"
[[ -n "${disk}" ]] || exit 0

cur="$(lsblk -no PARTLABEL "${src}" 2>/dev/null | tr -d '[:space:]')"
[[ "${cur}" == "APP" ]] && exit 0

# The kernel may fail to re-read the live table; the GPT on disk is updated
# for the next boot, which is what L4TLauncher reads.
sfdisk --part-label "/dev/${disk}" "${part}" APP >/dev/null 2>&1 || true
exit 0
