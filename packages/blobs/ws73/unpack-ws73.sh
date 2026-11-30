#!/usr/bin/env bash

set -euo pipefail

readonly SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
readonly REPO_ROOT="$(cd -- "${SCRIPT_DIR}/../../.." && pwd)"
readonly ARCHIVE="${SCRIPT_DIR}/ws73_sdk_linux_WS73_1.10.110_patched.tar.gz"
readonly OUTPUT_DIR="${REPO_ROOT}/cache/sources/ws73-sdk"
readonly CACHE_ROOT="${REPO_ROOT}/cache/sources"

if [[ ! -f "${ARCHIVE}" ]]; then
	echo "error: archive not found: ${ARCHIVE}" >&2
	exit 1
fi

expected_hash="$(awk '{print $1}' "${ARCHIVE}.sha256")"
actual_hash="$(sha256sum "${ARCHIVE}" | awk '{print $1}')"
if [[ "${expected_hash}" != "${actual_hash}" ]]; then
	echo "error: checksum mismatch for $(basename -- "${ARCHIVE}")" >&2
	exit 1
fi

mkdir -p "${CACHE_ROOT}"
work_dir="$(mktemp -d "${CACHE_ROOT}/.unpack-ws73.XXXXXX")"
trap 'rm -rf -- "${work_dir}"' EXIT

echo "Extracting $(basename -- "${ARCHIVE}")..."
tar -xzf "${ARCHIVE}" -C "${work_dir}"

if [[ ! -f "${work_dir}/driver/platform/Makefile" ||
	! -f "${work_dir}/driver/wifi/Makefile" ||
	! -f "${work_dir}/firmware/us/ws73.bin" ]]; then
	echo "error: archive does not contain the expected WS73 SDK tree" >&2
	exit 1
fi

rm -rf -- "${OUTPUT_DIR}"
mv -- "${work_dir}" "${OUTPUT_DIR}"
trap - EXIT

echo "WS73 SDK sources are ready in ${OUTPUT_DIR}"
