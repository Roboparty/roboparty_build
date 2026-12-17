#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
cd "${SCRIPT_DIR}"

# Options shared by every target.
# GitHub uses direct github.com (ghfast.top is unreachable). GHCR uses the
# dockerproxy mirror: ghcr.nju.edu.cn hangs, and direct ghcr.io is slow/flaky
# from some build hosts. OCI artifact caching stays disabled. Use
# REGIONAL_MIRROR=china for git/apt/mainline mirrors (kernel source uses tuna).
common_args=(
	CUSTOM_UBUNTU_MIRROR_PORTS=repo.huaweicloud.com/ubuntu-ports/
	REGIONAL_MIRROR=china
	KERNEL_CONFIGURE=no
	PACKAGE_LIST_RM=armbian-zsh
	GHCR_MIRROR=dockerproxy
	PREFER_DOCKER=no
	GITHUB_MIRROR=none
	OCI_TARGET_BASE=disabled://
	# Armbian excludes /home/* when assembling the image; keep the
	# customize-image-created user home (e.g. /home/robo) instead.
	INCLUDE_HOME_DIR=yes
	INSTALL_ETHERCAT=yes
)

# Options shared by kernel-only artifact builds. EtherCAT modules are staged
# into the kernel image, so keep INSTALL_ETHERCAT in sync with image builds.
kernel_args=(
	KERNEL_CONFIGURE=no
	REGIONAL_MIRROR=china
	GHCR_MIRROR=dockerproxy
	PREFER_DOCKER=no
	GITHUB_MIRROR=none
	OCI_TARGET_BASE=disabled://
	INSTALL_ETHERCAT=yes
)

# Options shared by userspace-only artifact builds (no kernel/image compile).
artifact_args=(
	REGIONAL_MIRROR=china
	GHCR_MIRROR=dockerproxy
	PREFER_DOCKER=no
	GITHUB_MIRROR=none
	OCI_TARGET_BASE=disabled://
)

# amd64 build uses the UEFI x86 board only to select ARCH=amd64.
ethercat_amd64_common=(
	BOARD=uefi-x86
	BRANCH=current
	RELEASE=noble
	VENDOR=robo-os
)

usage() {
	cat >&2 <<-EOF
	Usage: $0 <target> [variant]

	  target:
	    robopi2            RK3588 RoboPi2 (noble)
	    opi5plus | orangepi5-plus  RK3588 Orange Pi 5 Plus (noble)
	    rdk-x5 | rdk       D-Robotics RDK X5 (noble)
	    orin-nx            Jetson Orin NX (noble, L4T)
	    orangepizero3w     A733 (noble, vendor-rt)

	  cache [status|prune|clean]  Inspect, prune, or clean build caches.
	    status                     Sizes of cache/, output/, .tmp/ and free disk.
	    prune [--images N] [--debs N] [--hashed N] [--yes]
	                               Dry run by default. Keep the newest N per
	                               board/package and remove the rest; --yes
	                               actually deletes.
	    clean <apt|tmp|sources|hashed|all>
	                               Remove the selected cache directly.

	  variant (default: all):
	    robopi2            all | desktop | cli | kernel | ethercat | bsp-cli | base-files | firmware | packages
	    opi5plus           all | desktop | cli | kernel | ethercat | bsp-cli | base-files | packages
	    rdk-x5             desktop | kernel | ethercat | bsp-cli | base-files | packages
	    orin-nx            all | desktop | cli | kernel | nonrt-desktop | nonrt-kernel | bsp-cli | base-files
	    orangepizero3w     all | desktop | cli | kernel | ethercat | bsp-cli | base-files | packages

	  kernel builds kernel debs only.
	  ethercat builds userspace ethercat-dev for arm64 and amd64.
	  bsp-cli builds armbian-bsp-cli only.
	  base-files builds armbian-base-files (board-independent).
	  packages builds ethercat + bsp-cli, no kernel/image.
	  rdk-x5 uses vendor-rt for all variants.
	  orin-nx builds images, kernel debs and bsp-cli; L4T handles flashing.

	Backwards compatible: '$0 all|desktop|cli' builds robopi2.
	EOF
}

# ---------------------------------------------------------------- cache
CACHE_DIR="${SCRIPT_DIR}/cache"
OUTPUT_DIR="${SCRIPT_DIR}/output"
TMP_DIR="${SCRIPT_DIR}/.tmp"
BUILD_LOCK="${SCRIPT_DIR}/.build.lock"

# Serialize builds. Two concurrent builds share the APT cache and the kernel
# worktree; the second one fails on apt/dpkg locks.
acquire_build_lock() {
	exec 9>"${BUILD_LOCK}" || exit 1
	if ! flock -n 9; then
		echo "Another build is running (${BUILD_LOCK})." >&2
		exit 3
	fi
}

cache_status() {
	echo "== cache  ${CACHE_DIR}"
	du -sh "${CACHE_DIR}"/* 2>/dev/null | sort -h || true
	echo "== output ${OUTPUT_DIR}"
	du -sh "${OUTPUT_DIR}"/* 2>/dev/null | sort -h || true
	echo "== temp   ${TMP_DIR}"
	du -sh "${TMP_DIR}"/* 2>/dev/null | sort -h || true
	echo "== disk"
	df -h "${SCRIPT_DIR}" | tail -1
}

cache_prune() {
	local keep_images=2 keep_debs=3 keep_hashed=2 dry_run=yes
	while [[ $# -gt 0 ]]; do
		case "$1" in
			--images) keep_images="$2"; shift 2 ;;
			--debs) keep_debs="$2"; shift 2 ;;
			--hashed) keep_hashed="$2"; shift 2 ;;
			--yes) dry_run=no; shift ;;
			--dry-run) dry_run=yes; shift ;;
			*) echo "unknown prune option: $1" >&2; return 2 ;;
		esac
	done

	local path board
	for board in $(ls -1 "${OUTPUT_DIR}"/images/*.img 2>/dev/null |
		sed -e 's|.*/||' -e 's|^[^_]*_[^_]*_||' -e 's|_.*||' | sort -u); do
		local -a images=()
		mapfile -t images < <(ls -t "${OUTPUT_DIR}"/images/*"_${board}"_*.img 2>/dev/null)
		local i
		for ((i = keep_images; i < ${#images[@]}; i++)); do
			path="${images[i]}"
			if [[ "${dry_run}" == "yes" ]]; then
				echo "would remove: ${path}"
			else
				echo "removing: ${path}"
				rm -f -- "${path}" "${path}".sha "${path}".txt "${path}".packages.txt
			fi
		done
	done

	# Debs: keep the newest N per package name.
	local -A seen=()
	local deb pkg name
	mapfile -t debs < <(ls -t "${OUTPUT_DIR}"/debs/*.deb 2>/dev/null)
	for deb in "${debs[@]}"; do
		name=$(basename "${deb}")
		pkg="${name%%_*}"
		local count="${seen[${pkg}]:-0}"
		if ((count >= keep_debs)); then
			if [[ "${dry_run}" == "yes" ]]; then
				echo "would remove: ${deb}"
			else
				echo "removing: ${deb}"
				rm -f -- "${deb}"
			fi
		else
			seen[${pkg}]=$((count + 1))
		fi
	done

	# Hashed packaging tarballs.
	local tarf
	for tarf in $(ls -t "${OUTPUT_DIR}"/packages-hashed/*.tar 2>/dev/null |
		tail -n +$((keep_hashed + 1))); do
		if [[ "${dry_run}" == "yes" ]]; then
			echo "would remove: ${tarf}"
		else
			echo "removing: ${tarf}"
			rm -f -- "${tarf}"
		fi
	done
}

cache_clean() {
	case "${1:-}" in
		apt) rm -rf -- "${CACHE_DIR}/aptcache" ;;
		tmp) rm -rf -- "${TMP_DIR:?}"/* ;;
		sources) rm -rf -- "${CACHE_DIR:?}/sources"/* ;;
		hashed) rm -rf -- "${OUTPUT_DIR}/packages-hashed"/* ;;
		all)
			rm -rf -- "${CACHE_DIR}/aptcache" "${TMP_DIR:?}"/* "${CACHE_DIR:?}/sources"/* "${OUTPUT_DIR}/packages-hashed"/*
			;;
		*)
			echo "usage: $0 cache clean <apt|tmp|sources|hashed|all>" >&2
			return 2
			;;
	esac
}

cache_cli() {
	case "${1:-status}" in
		status) cache_status ;;
		prune) shift; cache_prune "$@" ;;
		clean) shift; cache_clean "$@" ;;
		*)
			echo "usage: $0 cache <status|prune|clean>" >&2
			return 2
			;;
	esac
}

run_build() {
	./compile.sh build "$@"
}

run_kernel() {
	./compile.sh kernel "$@"
}

# Build a single userspace artifact without compiling the kernel or an image.
# WHAT is the Armbian artifact name (e.g. ethercat, armbian-bsp-cli).
run_artifact() {
	local what=$1
	shift
	./compile.sh artifact WHAT="${what}" "$@"
}

# ---------------------------------------------------------------- robopi2
robopi2_common=(
	BOARD=robopi2
	BRANCH=current
	RELEASE=noble
	BUILD_MINIMAL=no
	VENDOR=robo-os
)

robopi2_desktop() {
	run_build "${robopi2_common[@]}" "${common_args[@]}" \
		BUILD_DESKTOP=yes \
		DESKTOP_ENVIRONMENT=xfce \
		DESKTOP_TIER=minimal \
		BUILD_ROS2=yes \
		BUILD_ROBOOS_PACKAGES=yes
}

robopi2_cli() {
	run_build "${robopi2_common[@]}" "${common_args[@]}" \
		BUILD_DESKTOP=no
}

robopi2_kernel() {
	run_kernel "${robopi2_common[@]}" "${kernel_args[@]}"
}

# EtherCAT userspace (ethercat-dev) for arm64 and amd64. Kernel modules stay in the kernel.
robopi2_ethercat() {
	run_artifact ethercat "${robopi2_common[@]}" "${artifact_args[@]}" INSTALL_ETHERCAT=yes
	run_artifact ethercat "${ethercat_amd64_common[@]}" "${artifact_args[@]}" INSTALL_ETHERCAT=yes
}

# BSP config package only (armbian-bsp-cli-robopi2).
robopi2_bsp_cli() {
	run_artifact armbian-bsp-cli "${robopi2_common[@]}" "${artifact_args[@]}"
}

# Userspace bundle: EtherCAT + BSP CLI, no kernel/image build.
robopi2_packages() {
	robopi2_ethercat && robopi2_bsp_cli
}

# Board-independent Armbian firmware deb, published to the RoboParty APT repo.
robopi2_firmware() {
	run_artifact firmware "${robopi2_common[@]}" "${artifact_args[@]}"
}

# ---------------------------------------------------------------- Orange Pi 5 Plus
opi5plus_common=(
	BOARD=orangepi5-plus
	BRANCH=current
	RELEASE=noble
	BUILD_MINIMAL=no
	VENDOR=robo-os
)

opi5plus_desktop() {
	run_build "${opi5plus_common[@]}" "${common_args[@]}" \
		BUILD_DESKTOP=yes \
		DESKTOP_ENVIRONMENT=xfce \
		DESKTOP_TIER=minimal \
		BUILD_ROS2=yes \
		BUILD_ROBOOS_PACKAGES=yes
}

opi5plus_cli() {
	run_build "${opi5plus_common[@]}" "${common_args[@]}" \
		BUILD_DESKTOP=no
}

opi5plus_kernel() {
	run_kernel "${opi5plus_common[@]}" "${kernel_args[@]}"
}

# EtherCAT userspace for arm64 and amd64.
opi5plus_ethercat() {
	run_artifact ethercat "${opi5plus_common[@]}" "${artifact_args[@]}" INSTALL_ETHERCAT=yes
	run_artifact ethercat "${ethercat_amd64_common[@]}" "${artifact_args[@]}" INSTALL_ETHERCAT=yes
}

# BSP config package only (armbian-bsp-cli-orangepi5-plus*).
opi5plus_bsp_cli() {
	run_artifact armbian-bsp-cli "${opi5plus_common[@]}" "${artifact_args[@]}"
}

# Userspace bundle: EtherCAT + BSP CLI, no kernel/image build.
opi5plus_packages() {
	opi5plus_ethercat && opi5plus_bsp_cli
}

# ---------------------------------------------------------------- RDK X5
rdk_common=(
	BOARD=rdk-x5
	BRANCH=vendor-rt
	RELEASE=noble
	BUILD_MINIMAL=no
	VENDOR=robo-os
)

rdk_desktop() {
	run_build "${rdk_common[@]}" "${common_args[@]}" \
		BUILD_DESKTOP=yes \
		DESKTOP_ENVIRONMENT=xfce \
		DESKTOP_TIER=minimal \
		BUILD_ROS2=yes \
		BUILD_ROBOOS_PACKAGES=yes
}

rdk_kernel() {
	run_kernel "${rdk_common[@]}" "${kernel_args[@]}"
}

# EtherCAT userspace for arm64 and amd64.
rdk_ethercat() {
	run_artifact ethercat "${rdk_common[@]}" "${artifact_args[@]}" INSTALL_ETHERCAT=yes
	run_artifact ethercat "${ethercat_amd64_common[@]}" "${artifact_args[@]}" INSTALL_ETHERCAT=yes
}

# BSP config package only (armbian-bsp-cli-rdk-x5-vendor-rt).
rdk_bsp_cli() {
	run_artifact armbian-bsp-cli "${rdk_common[@]}" "${artifact_args[@]}"
}

# Userspace bundle: EtherCAT + BSP CLI, no kernel/image build.
rdk_packages() {
	rdk_ethercat && rdk_bsp_cli
}

# ---------------------------------------------------------------- RoboPi4 (Jetson Orin NX, L4T)
robopi4_common=(
	BOARD=jetson-orin-nx
	BRANCH=l4t39-rt
	RELEASE=noble
	BUILD_MINIMAL=no
	VENDOR=robo-os
)

# Non-RT fallback (same board, plain l4t39 config).
robopi4_nonrt_common=(
	BOARD=jetson-orin-nx
	BRANCH=l4t39
	RELEASE=noble
	BUILD_MINIMAL=no
	VENDOR=robo-os
)

# RoboPi4 images. Flashing stays with NVIDIA L4T.
robopi4_desktop() {
	run_build "${robopi4_common[@]}" "${common_args[@]}" \
		BUILD_DESKTOP=yes \
		DESKTOP_ENVIRONMENT=xfce \
		DESKTOP_TIER=minimal \
		BUILD_ROS2=yes \
		BUILD_ROBOOS_PACKAGES=yes \
		INSTALL_ETHERCAT=no
}

robopi4_cli() {
	run_build "${robopi4_common[@]}" "${common_args[@]}" \
		BUILD_DESKTOP=no \
		INSTALL_ETHERCAT=no
}

robopi4_all() {
	robopi4_desktop && robopi4_cli
}

# BSP config package only (armbian-bsp-cli-jetson-orin-nx-l4t39).
robopi4_bsp_cli() {
	run_artifact armbian-bsp-cli "${robopi4_common[@]}" "${artifact_args[@]}"
}

# Kernel debs only. Flashing stays with NVIDIA L4T.
robopi4_kernel() {
	run_kernel "${robopi4_common[@]}" "${kernel_args[@]}" INSTALL_ETHERCAT=no
}

# Non-RT fallback image and kernel debs.
robopi4_nonrt_desktop() {
	run_build "${robopi4_nonrt_common[@]}" "${common_args[@]}" \
		BUILD_DESKTOP=yes \
		DESKTOP_ENVIRONMENT=xfce \
		DESKTOP_TIER=minimal \
		BUILD_ROS2=yes \
		BUILD_ROBOOS_PACKAGES=yes \
		INSTALL_ETHERCAT=no
}

robopi4_nonrt_kernel() {
	run_kernel "${robopi4_nonrt_common[@]}" "${kernel_args[@]}" INSTALL_ETHERCAT=no
}

# ---------------------------------------------------------------- RoboPi5 (A733, PREEMPT_RT, uses orangepizero3w board config)
robopi5_common=(
	BOARD=orangepizero3w
	BRANCH=vendor-rt
	RELEASE=noble
	BUILD_MINIMAL=no
	VENDOR=robo-os
)

robopi5_desktop() {
	run_build "${robopi5_common[@]}" "${common_args[@]}" \
		BUILD_DESKTOP=yes \
		DESKTOP_ENVIRONMENT=xfce \
		DESKTOP_TIER=minimal \
		BUILD_ROS2=yes \
		BUILD_ROBOOS_PACKAGES=yes
}

robopi5_cli() {
	run_build "${robopi5_common[@]}" "${common_args[@]}" \
		BUILD_DESKTOP=no \
		BUILD_ROS2=yes \
		BUILD_ROBOOS_PACKAGES=yes
}

robopi5_all() {
	robopi5_desktop && robopi5_cli
}

robopi5_kernel() {
	run_kernel "${robopi5_common[@]}" "${kernel_args[@]}"
}

robopi5_ethercat() {
	run_artifact ethercat "${robopi5_common[@]}" "${artifact_args[@]}" INSTALL_ETHERCAT=yes
	run_artifact ethercat "${ethercat_amd64_common[@]}" "${artifact_args[@]}" INSTALL_ETHERCAT=yes
}

robopi5_bsp_cli() {
	run_artifact armbian-bsp-cli "${robopi5_common[@]}" "${artifact_args[@]}"
}

robopi5_packages() {
	robopi5_ethercat && robopi5_bsp_cli
}

# ---------------------------------------------------------------- dispatch
first="${1:-all}"
second="${2:-all}"

if [[ "${first}" == "cache" ]]; then
	shift || true
	cache_cli "$@"
	exit $?
fi

case "${first}" in
	all | desktop | cli | kernel | ethercat | bsp-cli | firmware | packages)
		target="robopi2"
		variant="${first}"
		;;
	robopi2 | rdk-x5 | rdk)
		target="${first}"
		variant="${second}"
		;;
	opi5plus | orangepi5-plus)
		target="opi5plus"
		variant="${second}"
		;;
	robopi4 | orin-nx | jetson-orin-nx)
		target="robopi4"
		variant="${second}"
		;;
	robopi5 | orangepizero3w)
		target="robopi5"
		variant="${second}"
		;;
	-h | --help | help)
		usage
		exit 0
		;;
	*)
		usage
		exit 2
		;;
esac

acquire_build_lock

case "${target}" in
	robopi2)
		case "${variant}" in
			all) robopi2_desktop && robopi2_cli ;;
			desktop) robopi2_desktop ;;
			cli) robopi2_cli ;;
			kernel) robopi2_kernel ;;
			ethercat) robopi2_ethercat ;;
			bsp-cli) robopi2_bsp_cli ;;
			base-files) run_artifact armbian-base-files "${robopi2_common[@]}" "${artifact_args[@]}" ;;
			firmware) robopi2_firmware ;;
			packages) robopi2_packages ;;
			*) usage; exit 2 ;;
		esac
		;;
	opi5plus)
		case "${variant}" in
			all) opi5plus_desktop && opi5plus_cli ;;
			desktop) opi5plus_desktop ;;
			cli) opi5plus_cli ;;
			kernel) opi5plus_kernel ;;
			ethercat) opi5plus_ethercat ;;
			bsp-cli) opi5plus_bsp_cli ;;
			base-files) run_artifact armbian-base-files "${opi5plus_common[@]}" "${artifact_args[@]}" ;;
			packages) opi5plus_packages ;;
			*) usage; exit 2 ;;
		esac
		;;
	rdk-x5 | rdk)
		case "${variant}" in
			desktop) rdk_desktop ;;
			kernel) rdk_kernel ;;
			ethercat) rdk_ethercat ;;
			bsp-cli) rdk_bsp_cli ;;
			base-files) run_artifact armbian-base-files "${rdk_common[@]}" "${artifact_args[@]}" ;;
			packages) rdk_packages ;;
			*) usage; exit 2 ;;
		esac
		;;
	robopi4)
		case "${variant}" in
			all) robopi4_all ;;
			desktop) robopi4_desktop ;;
			cli) robopi4_cli ;;
			kernel) robopi4_kernel ;;
			nonrt-desktop) robopi4_nonrt_desktop ;;
			nonrt-kernel) robopi4_nonrt_kernel ;;
			bsp-cli) robopi4_bsp_cli ;;
			base-files) run_artifact armbian-base-files "${robopi4_common[@]}" "${artifact_args[@]}" ;;
			*) usage; exit 2 ;;
		esac
		;;
	robopi5)
		case "${variant}" in
			all) robopi5_all ;;
			desktop) robopi5_desktop ;;
			cli) robopi5_cli ;;
			kernel) robopi5_kernel ;;
			ethercat) robopi5_ethercat ;;
			bsp-cli) robopi5_bsp_cli ;;
			base-files) run_artifact armbian-base-files "${robopi5_common[@]}" "${artifact_args[@]}" ;;
			packages) robopi5_packages ;;
			*) usage; exit 2 ;;
		esac
		;;
esac
