# @description Builds the Hailo PCIe drivers and ships them in the kernel package.
# Hailo-8: hailo-ai/hailort-drivers v4.24.0 (hailo8 branch), module hailo_pci.
# Hailo-10/15: v5.5.0 (master branch), module hailo1x_pci. Set HAILO_BUILD_1X=yes to enable.

function hailo_upstream_url() {
	echo -n "https://github.com/hailo-ai/hailort-drivers.git"
}

function hailo_upstream_ref() {
	echo -n "tag:v4.24.0"
}

function hailo1x_upstream_ref() {
	echo -n "tag:v5.5.0"
}

function hailo8_firmware_url() {
	echo -n "https://hailo-hailort.s3.eu-west-2.amazonaws.com/Hailo8/4.24.0/FW/hailo8_fw.4.24.0.bin"
}

function hailo8_firmware_sha256() {
	echo -n "3ebeb209987bb0e484353be23774d3893908de84069016c4e37361c871d8433a"
}

function hailo10h_firmware_url() {
	echo -n "https://hailo-hailort.s3.eu-west-2.amazonaws.com/Hailo10H/5.5.0/FW/hailo10h_fw.tar.gz"
}

function hailo10h_firmware_sha256() {
	echo -n "4194522c75c4a7dce2c1aebe61c5d8aff2f354b3dde07c466113087394533fca"
}

function artifact_kernel_version_parts__hailo_pcie() {
	[[ "${KERNEL_MAJOR_MINOR:-}" == "6.18" ]] || return 0

	declare -A GIT_INFO_HAILO=([GIT_SOURCE]="$(hailo_upstream_url)" [GIT_REF]="$(hailo_upstream_ref)")
	run_memoized GIT_INFO_HAILO "git2info" memoized_git_ref_to_info
	debug_dict GIT_INFO_HAILO

	local firmware_sha
	firmware_sha="$(hailo8_firmware_sha256)"
	artifact_version_parts["_HAILO"]="hailo${GIT_INFO_HAILO[SHA1]:0:4}${firmware_sha:0:4}"
	artifact_version_part_order+=("0090-_HAILO")

	[[ "${HAILO_BUILD_1X:-no}" == "yes" ]] || return 0

	declare -A GIT_INFO_HAILO1X=([GIT_SOURCE]="$(hailo_upstream_url)" [GIT_REF]="$(hailo1x_upstream_ref)")
	run_memoized GIT_INFO_HAILO1X "git2info" memoized_git_ref_to_info
	debug_dict GIT_INFO_HAILO1X

	firmware_sha="$(hailo10h_firmware_sha256)"
	artifact_version_parts["_HAILO1X"]="hailo1x${GIT_INFO_HAILO1X[SHA1]:0:4}${firmware_sha:0:4}"
	artifact_version_part_order+=("0092-_HAILO1X")
}

function build_hailo8_module() {
	local install_mod_path=$1
	local kernel_work_dir=$2
	local kernel_version_family=$3
	local module_build_dir="${WORKDIR}/hailo-pcie-${kernel_version_family}"
	local module_install_dir="${install_mod_path}/lib/modules/${kernel_version_family}/extra/hailo"

	fetch_from_repo "$(hailo_upstream_url)" "hailo-hailort-drivers" "$(hailo_upstream_ref)"

	local source_root="${SRC}/cache/sources/hailo-hailort-drivers"
	[[ -f "${source_root}/linux/pcie/Makefile" ]] || exit_with_error "Hailo PCIe" "Missing driver sources: ${source_root}"
	display_alert "Hailo PCIe" "Building hailo_pci for ${kernel_version_family}" "info"

	rm -rf "${module_build_dir}"
	install -d -m 0755 "${module_build_dir}" "${module_install_dir}"
	cp -a "${source_root}/." "${module_build_dir}/"
	rm -rf "${module_build_dir}/.git"

	run_kernel_make -C "${kernel_work_dir}" "M=${module_build_dir}/linux/pcie" modules

	local module_file
	module_file="$(find "${module_build_dir}/linux/pcie" -name hailo_pci.ko -print -quit)"
	[[ -n "${module_file}" ]] || exit_with_error "Hailo PCIe" "Missing hailo_pci.ko after build"

	install -m 0644 "${module_file}" "${module_install_dir}/"
	rm -rf "${module_build_dir}"
}

function build_hailo1x_module() {
	local install_mod_path=$1
	local kernel_work_dir=$2
	local kernel_version_family=$3
	local module_build_dir="${WORKDIR}/hailo1x-pcie-${kernel_version_family}"
	local module_install_dir="${install_mod_path}/lib/modules/${kernel_version_family}/extra/hailo1x"

	fetch_from_repo "$(hailo_upstream_url)" "hailo-hailort-drivers" "$(hailo1x_upstream_ref)"

	local source_root="${SRC}/cache/sources/hailo-hailort-drivers"
	[[ -f "${source_root}/Kbuild" ]] || exit_with_error "Hailo1x PCIe" "Missing driver sources: ${source_root}"
	display_alert "Hailo1x PCIe" "Building hailo1x_pci for ${kernel_version_family}" "info"

	rm -rf "${module_build_dir}"
	install -d -m 0755 "${module_build_dir}" "${module_install_dir}"
	cp -a "${source_root}/." "${module_build_dir}/"
	rm -rf "${module_build_dir}/.git"

	run_kernel_make -C "${kernel_work_dir}" "M=${module_build_dir}" HAILO_DRIVER=pcie modules

	local module_file
	module_file="$(find "${module_build_dir}" -name hailo1x_pci.ko -print -quit)"
	[[ -n "${module_file}" ]] || exit_with_error "Hailo1x PCIe" "Missing hailo1x_pci.ko after build"

	install -m 0644 "${module_file}" "${module_install_dir}/"
	rm -rf "${module_build_dir}"
}

function pre_package_kernel_image__hailo_pcie() {
	[[ "${KERNEL_MAJOR_MINOR:-}" == "6.18" ]] || return 0

	local install_mod_path="${tmp_kernel_install_dirs[INSTALL_MOD_PATH]}"
	[[ -n "${install_mod_path}" ]] || exit_with_error "Hailo PCIe" "INSTALL_MOD_PATH is not set"
	[[ -n "${kernel_work_dir}" ]] || exit_with_error "Hailo PCIe" "kernel_work_dir is not set"

	build_hailo8_module "${install_mod_path}" "${kernel_work_dir}" "${kernel_version_family}"
	if [[ "${HAILO_BUILD_1X:-no}" == "yes" ]]; then
		build_hailo1x_module "${install_mod_path}" "${kernel_work_dir}" "${kernel_version_family}"
	fi
	depmod -b "${install_mod_path}" "${kernel_version_family}"
}

function install_hailo8_firmware() {
	local firmware_cache="${SRC}/cache/sources/hailo8-fw"
	local firmware="${firmware_cache}/hailo8_fw.4.24.0.bin"

	install -d -m 0755 "${firmware_cache}"
	if [[ ! -f "${firmware}" ]]; then
		run_host_command_logged curl -fL --retry 3 -o "${firmware}" "$(hailo8_firmware_url)"
	fi
	echo "$(hailo8_firmware_sha256)  ${firmware}" | sha256sum -c -

	install -D -m 0644 "${firmware}" "${SDCARD}/lib/firmware/hailo/hailo8_fw.bin"
}

function install_hailo10h_firmware() {
	local firmware_cache="${SRC}/cache/sources/hailo10h-fw"
	local firmware="${firmware_cache}/hailo10h_fw.tar.gz"
	local firmware_dir="${SDCARD}/lib/firmware/hailo/hailo10h"

	install -d -m 0755 "${firmware_cache}"
	if [[ ! -f "${firmware}" ]]; then
		run_host_command_logged curl -fL --retry 3 -o "${firmware}" "$(hailo10h_firmware_url)"
	fi
	echo "$(hailo10h_firmware_sha256)  ${firmware}" | sha256sum -c -

	install -d -m 0755 "${firmware_dir}"
	tar -xzf "${firmware}" -C "${firmware_dir}"
}

function pre_customize_image__hailo_firmware() {
	[[ "${KERNEL_MAJOR_MINOR:-}" == "6.18" ]] || return 0

	install_hailo8_firmware
	if [[ "${HAILO_BUILD_1X:-no}" == "yes" ]]; then
		install_hailo10h_firmware
	fi
}
