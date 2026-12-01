#!/usr/bin/env bash

set -euo pipefail

readonly SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# packages/blobs/wirenboard -> repo root (bsp/roboparty_build)
readonly REPO_ROOT="$(cd -- "${SCRIPT_DIR}/../../.." && pwd)"
readonly ARCHIVE="${SCRIPT_DIR}/rtl8733bu-v5.15.12-264_for6.18.tar.xz"
readonly ARCHIVE_SOURCE_DIR="rtl8733bu"
# Extract into the build cache, never into the source tree.
readonly OUTPUT_DIR="${REPO_ROOT}/cache/sources/rtl8733bu"
readonly CACHE_ROOT="${REPO_ROOT}/cache/sources"

if [[ ! -f "${ARCHIVE}" ]]; then
	echo "error: archive not found: ${ARCHIVE}" >&2
	exit 1
fi

mkdir -p "${CACHE_ROOT}"
work_dir="$(mktemp -d "${CACHE_ROOT}/.unpack-rtl8733bu.XXXXXX")"
trap 'rm -rf -- "${work_dir}"' EXIT

echo "Extracting $(basename -- "${ARCHIVE}")..."
tar -C "${work_dir}" -xf "${ARCHIVE}"

source_dir="${work_dir}/${ARCHIVE_SOURCE_DIR}"
if [[ ! -f "${source_dir}/Makefile" || ! -d "${source_dir}/hal/rtl8733b/usb" ]]; then
	echo "error: archive does not contain the expected RTL8733BU USB source tree" >&2
	exit 1
fi

rm -rf -- "${OUTPUT_DIR}"
mv -- "${source_dir}" "${OUTPUT_DIR}"

echo "RTL8733BU sources are ready in ${OUTPUT_DIR}"
