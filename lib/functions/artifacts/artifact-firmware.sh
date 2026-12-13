#!/usr/bin/env bash
#
# SPDX-License-Identifier: GPL-2.0
#
# Copyright (c) 2013-2026 Igor Pecovnik, igor@armbian.com
#
# This file is a part of the Armbian Build Framework
# https://github.com/armbian/build/

function artifact_firmware_config_dump() {
	# artifact_input_variables: None, for firmware.
	:
}

# RoboParty: armbian-firmware is published to apt.roboparty.com by the RoboParty
# CI (routing.yaml: Roboparty/roboparty_build, tag "firmware"), built from this
# same tree. Prefer that .deb over cloning https://github.com/armbian/firmware
# (~1.4 GB) and repacking the identical package locally.
# The Packages index also carries Armbian-Original-Hash, the exact artifact
# version the CI used, so local builds share its cache key.
# Set ROBOOS_FIRMWARE_FROM_APT=no to force the upstream git build.
function roboos_apt_firmware_deb() {
	[[ "${ROBOOS_FIRMWARE_FROM_APT:-yes}" == "yes" ]] || return 1
	command -v curl > /dev/null || return 1

	declare -g ROBOOS_FW_VERSION="" ROBOOS_FW_URL="" ROBOOS_FW_SHA256="" ROBOOS_FW_ORIG_HASH=""

	declare url index fields version filename sha256 orig_hash
	local -a indexes=(
		"https://apt.roboparty.com/dists/common/main/binary-${ARCH:-arm64}/Packages"
		"https://apt.roboparty.com/dists/common/main/binary-arm64/Packages"
	)
	for url in "${indexes[@]}"; do
		index="$(curl -fsSL --max-time 30 "${url}" 2>/dev/null || true)"
		[[ -n "${index}" ]] || continue
		fields="$(printf '%s\n' "${index}" | awk -F': ' '
			/^Package: / { found = ($2 == "armbian-firmware"); next }
			found && /^$/ { exit }
			found && /^(Version|Filename|SHA256|Armbian-Original-Hash): / { print $1 "=" $2 }
		')"
		[[ -n "${fields}" ]] || continue
		while IFS='=' read -r key value; do
			case "${key}" in
				Version) version="${value}" ;;
				Filename) filename="${value}" ;;
				SHA256) sha256="${value}" ;;
				Armbian-Original-Hash) orig_hash="${value}" ;;
			esac
		done <<< "${fields}"
		[[ -n "${version}" && -n "${filename}" ]] || continue
		ROBOOS_FW_VERSION="${version}"
		ROBOOS_FW_SHA256="${sha256}"
		ROBOOS_FW_ORIG_HASH="${orig_hash}"
		ROBOOS_FW_URL="https://apt.roboparty.com/${filename}"
		return 0
	done

	return 1
}

function artifact_firmware_prepare_version() {
	artifact_version="undetermined"        # outer scope
	artifact_version_reason="undetermined" # outer scope

	# RoboParty: resolve the published .deb first; only fall back to the upstream
	# git source when it is unavailable (offline, or ROBOOS_FIRMWARE_FROM_APT=no).
	if roboos_apt_firmware_deb; then
		# Armbian-Original-Hash already ends in "-R<hash>" (it is a full artifact
		# version); the framework appends that suffix again, so drop it here.
		declare apt_artifact_version="${ROBOOS_FW_ORIG_HASH}"
		apt_artifact_version="${apt_artifact_version%-R[0-9a-f][0-9a-f][0-9a-f][0-9a-f]}"
		if [[ "${apt_artifact_version}" =~ ^[0-9] ]]; then
			artifact_version="${apt_artifact_version}"
			artifact_version_reason="RoboParty APT armbian-firmware ${ROBOOS_FW_VERSION} (${ROBOOS_FW_ORIG_HASH})"
		else
			artifact_version="${ROBOOS_FW_VERSION}"
			artifact_version_reason="RoboParty APT armbian-firmware ${ROBOOS_FW_VERSION}"
		fi
		display_alert "armbian-firmware from RoboParty APT" "${ROBOOS_FW_VERSION} ${ROBOOS_FW_URL}" "info"
		artifact_map_packages=(["armbian-firmware"]="armbian-firmware")
		artifact_name="armbian-firmware"
		artifact_type="deb"
		artifact_deb_repo="global"
		artifact_deb_arch="all"
		return 0
	fi

	debug_var ARMBIAN_FIRMWARE_SOURCE
	debug_var ARMBIAN_FIRMWARE_BRANCH

	declare short_hash_size=4

	declare -A GIT_INFO_ARMBIAN_FIRMWARE=([GIT_SOURCE]="${ARMBIAN_FIRMWARE_SOURCE}" [GIT_REF]="${ARMBIAN_FIRMWARE_BRANCH}")
	run_memoized GIT_INFO_ARMBIAN_FIRMWARE "git2info" memoized_git_ref_to_info
	debug_dict GIT_INFO_ARMBIAN_FIRMWARE

	# Sanity check, the SHA1 gotta be sane.
	[[ "${GIT_INFO_ARMBIAN_FIRMWARE[SHA1]}" =~ ^[0-9a-f]{40}$ ]] || exit_with_error "SHA1 is not sane: '${GIT_INFO_ARMBIAN_FIRMWARE[SHA1]}'"

	declare fake_unchanging_base_version="1"

	declare short_sha1="${GIT_INFO_ARMBIAN_FIRMWARE[SHA1]:0:${short_hash_size}}"

	# get the hashes of the lib/ bash sources involved...
	declare hash_files="undetermined"
	calculate_hash_for_bash_deb_artifact "compilation/packages/firmware-deb.sh"
	declare bash_hash="${hash_files}"
	declare bash_hash_short="${bash_hash:0:${short_hash_size}}"

	# outer scope
	artifact_version="${fake_unchanging_base_version}-SA${short_sha1}-B${bash_hash_short}"

	declare -a reasons=(
		"Armbian firmware git revision \"${GIT_INFO_ARMBIAN_FIRMWARE[SHA1]}\""
		"framework bash hash \"${bash_hash}\""
	)

	artifact_version_reason="${reasons[*]}" # outer scope

	artifact_map_packages=(["armbian-firmware"]="armbian-firmware")

	artifact_name="armbian-firmware"
	artifact_type="deb"
	artifact_deb_repo="global"
	artifact_deb_arch="all"

	return 0
}

function artifact_firmware_build_from_sources() {
	# RoboParty: download the published .deb instead of building it from source.
	if [[ -n "${ROBOOS_FW_URL:-}" ]]; then
		declare -r download_file="${artifact_final_file}.download"
		display_alert "Fetching armbian-firmware" "${ROBOOS_FW_VERSION} ${ROBOOS_FW_URL}" "info"
		run_host_command_logged mkdir -p "$(dirname "${artifact_final_file}")"
		run_host_command_logged curl -fsSL --retry 3 -o "${download_file}" "${ROBOOS_FW_URL}" ||
			exit_with_error "armbian-firmware download failed" "${ROBOOS_FW_URL}"
		if [[ -n "${ROBOOS_FW_SHA256}" ]]; then
			# Verify via a checksum file: a "|" argument would be treated as a
			# pipeline by run_host_command_logged() and never reach sha256sum.
			declare -r checksum_file="${download_file}.sha256"
			printf '%s  %s\n' "${ROBOOS_FW_SHA256}" "${download_file}" > "${checksum_file}"
			run_host_command_logged sha256sum -c "${checksum_file}" ||
				exit_with_error "armbian-firmware checksum mismatch" "${ROBOOS_FW_URL}"
			run_host_command_logged rm -f "${checksum_file}"
		fi
		run_host_command_logged mv -v "${download_file}" "${artifact_final_file}"
		return 0
	fi

	FULL="" REPLACE="-full" LOG_SECTION="compile_firmware" do_with_logging compile_firmware
}

function artifact_firmware_cli_adapter_pre_run() {
	declare -g ARMBIAN_COMMAND_REQUIRE_BASIC_DEPS="yes" # Require prepare_host_basic to run before the command.

	# "gimme root on a Linux machine"
	cli_standard_relaunch_docker_or_sudo
}

function artifact_firmware_cli_adapter_config_prep() {
	use_board="no" prep_conf_main_minimal_ni < /dev/null # no stdin for this, so it bombs if tries to be interactive.
}

function artifact_firmware_get_default_oci_target() {
	artifact_oci_target_base="${OCI_SERVER}/${OCI_PATH}/"
}

function artifact_firmware_is_available_in_local_cache() {
	is_artifact_available_in_local_cache
}

function artifact_firmware_is_available_in_remote_cache() {
	is_artifact_available_in_remote_cache
}

function artifact_firmware_obtain_from_remote_cache() {
	obtain_artifact_from_remote_cache
}

function artifact_firmware_deploy_to_remote_cache() {
	upload_artifact_to_oci
}
