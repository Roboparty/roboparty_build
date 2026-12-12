# @description Builds the Broadcom bcmdhd SDIO driver for the Synaptics
# SYN43711 / AP6616 module from the pinned armbian/bcmdhd-dkms source, and
# installs it as extra kernel modules (bcmdhd_sdio + dhd_static_buf_sdio).

function extension_prepare_config__bcmdhd() {
	fetch_from_repo "https://github.com/armbian/bcmdhd-dkms" "bcmdhd-dkms" "tag:101.10.591.52.27-11"
}

function artifact_kernel_version_parts__bcmdhd() {
	artifact_version_parts["_BCMDHD"]="bcmdhd10110591"
	artifact_version_part_order+=("0088-_BCMDHD")
}

function pre_package_kernel_image__bcmdhd() {
	local source_root="${SRC}/cache/sources/bcmdhd-dkms/src"
	local module_build_dir="${WORKDIR}/bcmdhd-${kernel_version_family}"
	local module_install_dir="${tmp_kernel_install_dirs[INSTALL_MOD_PATH]}/lib/modules/${kernel_version_family}/extra/bcmdhd"

	[[ -d "${source_root}" ]] || exit_with_error "BCMDHD" "Missing driver sources: ${source_root}"
	display_alert "BCMDHD" "Building SDIO module for ${kernel_version_family}" "info"

	rm -rf "${module_build_dir}"
	install -d -m 0755 "${module_build_dir}" "${module_install_dir}"
	cp -a "${source_root}/." "${module_build_dir}/"

	# Build the static wlan1 AP interface so wlan0 keeps its STA link while
	# hostapd runs on wlan1. A dynamic __ap interface crashes this firmware.
	if [[ "${BCMDHD_STATIC_IF:-no}" == "yes" ]]; then
		display_alert "BCMDHD" "Enabling static wlan1 AP interface" "info"
		patch -p1 -d "${module_build_dir}" \
			< "${SRC}/extensions/bcmdhd/0001-wl-static-if.patch" ||
			exit_with_error "BCMDHD" "Failed to apply static interface patch"
	fi

	# CONFIG_BCMDHD_DTS defaults to y in the source Makefile; the board DTS
	# provides the android,bcmdhd_wlan node.
	run_kernel_make -C "${kernel_work_dir}" "M=${module_build_dir}" \
		CONFIG_AP6XXX=m CONFIG_BCMDHD_SDIO=y CONFIG_BCMDHD_PCIE= CONFIG_BCMDHD_USB= modules

	[[ -f "${module_build_dir}/bcmdhd_sdio.ko" ]] ||
		exit_with_error "BCMDHD" "Missing bcmdhd_sdio.ko after build"
	[[ -f "${module_build_dir}/dhd_static_buf_sdio.ko" ]] ||
		exit_with_error "BCMDHD" "Missing dhd_static_buf_sdio.ko after build"

	local strip_bin="${KERNEL_COMPILER:-aarch64-linux-gnu-}strip"
	run_host_command_logged "${strip_bin}" --strip-debug \
		"${module_build_dir}/bcmdhd_sdio.ko" "${module_build_dir}/dhd_static_buf_sdio.ko"

	install -m 0644 "${module_build_dir}/bcmdhd_sdio.ko" "${module_install_dir}/bcmdhd_sdio.ko"
	install -m 0644 "${module_build_dir}/dhd_static_buf_sdio.ko" "${module_install_dir}/dhd_static_buf_sdio.ko"
	depmod -b "${tmp_kernel_install_dirs[INSTALL_MOD_PATH]}" "${kernel_version_family}"
	rm -rf "${module_build_dir}"
}
