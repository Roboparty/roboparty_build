# @description Builds the Realtek RTL8733BU (USB) Wi-Fi driver from the pinned
# wirenboard/rtl8733bu source and installs it as an extra kernel module.

function extension_prepare_config__rtl8733bu() {
	local unpack_script="${SRC}/packages/blobs/wirenboard/unpack-rtl8733bu.sh"

	[[ -x "${unpack_script}" ]] || exit_with_error "RTL8733BU" "Missing ${unpack_script}"
	display_alert "RTL8733BU" "Extracting driver sources" "info"
	run_host_command_logged "${unpack_script}"
}

function artifact_kernel_version_parts__rtl8733bu() {
	local vendor_archive="${SRC}/packages/blobs/wirenboard/rtl8733bu-v5.15.12-264_for6.18.tar.xz"
	local unpack_script="${SRC}/packages/blobs/wirenboard/unpack-rtl8733bu.sh"
	local hash_files="undetermined"

	[[ -f "${vendor_archive}" ]] || exit_with_error "RTL8733BU" "Missing ${vendor_archive}"
	[[ -f "${unpack_script}" ]] || exit_with_error "RTL8733BU" "Missing ${unpack_script}"
	calculate_hash_for_files "${vendor_archive}" "${unpack_script}"

	artifact_version_parts["_RTL8733BU"]="rtl8733bu${hash_files:0:8}"
	artifact_version_part_order+=("0089-_RTL8733BU")
}

function pre_package_kernel_image__rtl8733bu() {
	local source_root="${SRC}/cache/sources/rtl8733bu"
	local module_build_dir="${WORKDIR}/rtl8733bu-${kernel_version_family}"
	local module_source_dir="${module_build_dir}"
	local module_install_dir="${tmp_kernel_install_dirs[INSTALL_MOD_PATH]}/lib/modules/${kernel_version_family}/extra/rtl8733bu"

	[[ -d "${source_root}" ]] || exit_with_error "RTL8733BU" "Missing driver sources: ${source_root}"
	display_alert "RTL8733BU" "Building module for ${kernel_version_family}" "info"

	rm -rf "${module_build_dir}"
	install -d -m 0755 "${module_build_dir}" "${module_install_dir}"
	cp -a "${source_root}/." "${module_build_dir}/"

	# The driver only sets CONFIG_RTL8733BU=m in its own host pass; force it so
	# the kbuild modules pass treats it as obj-m.
	run_kernel_make -C "${kernel_work_dir}" "M=${module_source_dir}" CONFIG_RTL8733BU=m modules

	[[ -f "${module_source_dir}/8733bu.ko" ]] || exit_with_error "RTL8733BU" "Missing 8733bu.ko after build"
	install -m 0644 "${module_source_dir}/8733bu.ko" "${module_install_dir}/8733bu.ko"
	depmod -b "${tmp_kernel_install_dirs[INSTALL_MOD_PATH]}" "${kernel_version_family}"
	rm -rf "${module_build_dir}"
}
