#!/bin/bash
# Build rubikpi_dtso.img (ext2) from rubikpi.dtso.
#
# The UEFI boot chain reads the compiled DTBO from the dtb_con partition as an
# ext2 file named rubikpi.dtso. The image geometry matches the vendor blob:
# 2 MiB, 4096-byte blocks, 256 inodes, fixed UUID.
#
# KHEADERS must point at kernel headers with include/dt-bindings for cpp.
# OUT defaults to rubikpi_dtso.img next to this script.

set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
KHEADERS="${KHEADERS:-/lib/modules/$(uname -r)/build}"
OUT="${OUT:-${HERE}/rubikpi_dtso.img}"
UUID="${UUID:-f19e29c1-6892-44d8-a91f-697bf4633cba}"

for tool in cpp dtc mke2fs sha256sum; do
	command -v "${tool}" >/dev/null || {
		echo "missing ${tool}" >&2
		exit 1
	}
done

WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

CPP_ARGS=(-nostdinc -undef -x assembler-with-cpp)
if [ -d "${KHEADERS}/include" ]; then
	CPP_ARGS+=(-I "${KHEADERS}/include")
fi

cpp "${CPP_ARGS[@]}" "${HERE}/rubikpi.dtso" -o "${WORK}/rubikpi.pp.dts"
dtc -@ -I dts -O dtb -o "${WORK}/rubikpi.dtso" "${WORK}/rubikpi.pp.dts"

mkdir -p "${WORK}/root"
cp "${WORK}/rubikpi.dtso" "${WORK}/root/rubikpi.dtso"

mke2fs -q -t ext2 -b 4096 -I 256 -N 256 -U "${UUID}" \
	-O 64bit,metadata_csum,extent,flex_bg,huge_file,dir_nlink,extra_isize \
	-d "${WORK}/root" -F "${OUT}" 512

sha256sum "${OUT}"
