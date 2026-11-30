# @description Builds Ai-Thinker Ai-WS1 (WS73) USB Wi-Fi/BLE/SLE drivers.
# Source: packages/blobs/ws73/SOURCE. Wi-Fi on Ai-WS1-CBE is experimental.

function ws73_enabled() {
	[[ "${KERNEL_MAJOR_MINOR:-}" == "6.18" ]] || return 1
	[[ "${WS73_BUILD:-yes}" == "yes" ]] || return 1
	return 0
}

function extension_prepare_config__ws73() {
	[[ "${WS73_BUILD:-yes}" == "yes" ]] || return 0

	local unpack_script="${SRC}/packages/blobs/ws73/unpack-ws73.sh"
	[[ -x "${unpack_script}" ]] || exit_with_error "WS73" "Missing ${unpack_script}"
	run_host_command_logged "${unpack_script}"
}

function artifact_kernel_version_parts__ws73() {
	ws73_enabled || return 0

	local source_root="${SRC}/packages/blobs/ws73"
	local hash_files="undetermined"

	calculate_hash_for_files \
		"${source_root}/ws73_sdk_linux_WS73_1.10.110_patched.tar.gz" \
		"${source_root}/ws73_sdk_linux_WS73_1.10.110_patched.tar.gz.sha256" \
		"${source_root}/unpack-ws73.sh"

	artifact_version_parts["_WS73"]="ws73${hash_files:0:8}"
	artifact_version_part_order+=("0093-_WS73")
}

function ws73_configure_sdk() {
	local build_dir="$1"
	local kernel_dir="$2"
	local cross_compile="${CROSS_COMPILE:-aarch64-linux-gnu-}"

	[[ -f "${build_dir}/.config" ]] || cp -f "${build_dir}/build/config/ws73_usb_light_v2.config" "${build_dir}/.config"
	run_host_command_logged sed -i \
		-e "s|^WSCFG_CROSS_COMPILE=.*|WSCFG_CROSS_COMPILE=\"${cross_compile}\"|" \
		-e "s|^WSCFG_KERNEL_DIR=.*|WSCFG_KERNEL_DIR=\"${kernel_dir}\"|" \
		-e 's|^WSCFG_ARCH_NAME=.*|WSCFG_ARCH_NAME="arm64"|' \
		-e 's|^WSCFG_ARCH_ARM=y|# WSCFG_ARCH_ARM is not set|' \
		-e 's|^# WSCFG_ARCH_CUSTOM is not set|WSCFG_ARCH_CUSTOM=y|' \
		"${build_dir}/.config"
}

function pre_package_kernel_image__ws73() {
	ws73_enabled || return 0

	local install_mod_path="${tmp_kernel_install_dirs[INSTALL_MOD_PATH]}"
	local source_root="${SRC}/cache/sources/ws73-sdk"
	local build_dir="${WORKDIR}/ws73-sdk-${kernel_version_family}"
	local install_dir="${install_mod_path}/lib/modules/${kernel_version_family}/extra/ws73"

	[[ -n "${install_mod_path}" ]] || exit_with_error "WS73" "INSTALL_MOD_PATH is not set"
	[[ -n "${kernel_work_dir}" ]] || exit_with_error "WS73" "kernel_work_dir is not set"
	[[ -f "${source_root}/driver/platform/Makefile" ]] || exit_with_error "WS73" "Missing SDK sources: ${source_root}"
	[[ -f "${source_root}/firmware/us/ws73.bin" ]] || exit_with_error "WS73" "Missing firmware"

	display_alert "WS73" "Building modules for ${kernel_version_family}" "info"
	rm -rf "${build_dir}"
	install -d -m 0755 "${build_dir}" "${install_dir}"
	cp -a "${source_root}/." "${build_dir}/"
	find "${build_dir}" -name '*.o' -delete
	find "${build_dir}" -name '*.cmd' -delete
	rm -rf "${build_dir}/output"

	ws73_configure_sdk "${build_dir}" "${kernel_work_dir}"
	run_host_command_logged make -C "${build_dir}" prepare
	run_host_command_logged make -C "${build_dir}" ini
	run_host_command_logged make -C "${build_dir}" platform wifi ble sle -j"$(nproc)"

	local module
	for module in plat_soc wifi_soc ble_soc sle_soc; do
		[[ -f "${build_dir}/output/bin/${module}.ko" ]] || exit_with_error "WS73" "Missing ${module}.ko"
		install -m 0644 "${build_dir}/output/bin/${module}.ko" "${install_dir}/"
	done
	install -m 0644 "${build_dir}/output/bin/ws73_cfg.ini" "${source_root}/ws73_cfg.ini"
	depmod -b "${install_mod_path}" "${kernel_version_family}"
}

function pre_customize_image__ws73() {
	[[ "${WS73_BUILD:-yes}" == "yes" ]] || return 0

	local source_root="${SRC}/cache/sources/ws73-sdk"
	if [[ ! -f "${source_root}/ws73_cfg.ini" ]]; then
		run_host_command_logged make -C "${source_root}" ini || return 0
		install -m 0644 "${source_root}/output/bin/ws73_cfg.ini" "${source_root}/ws73_cfg.ini"
	fi

	install -d -m 0755 "${SDCARD}/etc/ws73"
	install -m 0644 "${source_root}/firmware/us/"*.bin "${SDCARD}/etc/ws73/"
	install -m 0644 "${source_root}/ws73_cfg.ini" "${SDCARD}/etc/ws73_cfg.ini"

	install -D -m 0644 /dev/stdin "${SDCARD}/etc/modules-load.d/ws73.conf" <<- EOF
		plat_soc
		wifi_soc
		ble_soc
		sle_soc
	EOF

	install -D -m 0644 /dev/stdin "${SDCARD}/etc/modprobe.d/ws73.conf" <<- EOF
		softdep plat_soc pre: cfg80211
		softdep wifi_soc pre: plat_soc cfg80211
		softdep ble_soc pre: plat_soc
		softdep sle_soc pre: plat_soc
	EOF
}
