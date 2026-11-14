# @description Builds the Coral Edge TPU gasket/apex driver and ships it in the kernel package.
# Driver: google/gasket-driver 5815ee3.

function coral_upstream_url() {
	echo -n "https://github.com/google/gasket-driver.git"
}

function coral_upstream_ref() {
	echo -n "commit:5815ee3908a46a415aac616ac7b9aedcb98a504c"
}

function artifact_kernel_version_parts__coral_edgetpu() {
	[[ "${KERNEL_MAJOR_MINOR:-}" == "6.18" ]] || return 0

	declare -A GIT_INFO_CORAL=([GIT_SOURCE]="$(coral_upstream_url)" [GIT_REF]="$(coral_upstream_ref)")
	run_memoized GIT_INFO_CORAL "git2info" memoized_git_ref_to_info
	debug_dict GIT_INFO_CORAL

	local hash_files="undetermined"
	calculate_hash_for_files "${SRC}/packages/blobs/coral-edgetpu/gasket-linux-6.18-compat.patch"

	artifact_version_parts["_CORAL_EDGETPU"]="edgetpu${GIT_INFO_CORAL[SHA1]:0:4}${hash_files:0:4}"
	artifact_version_part_order+=("0091-_CORAL_EDGETPU")
}

function pre_package_kernel_image__coral_edgetpu() {
	[[ "${KERNEL_MAJOR_MINOR:-}" == "6.18" ]] || return 0

	local install_mod_path="${tmp_kernel_install_dirs[INSTALL_MOD_PATH]}"
	local compat_patch="${SRC}/packages/blobs/coral-edgetpu/gasket-linux-6.18-compat.patch"
	[[ -n "${install_mod_path}" ]] || exit_with_error "Coral Edge TPU" "INSTALL_MOD_PATH is not set"
	[[ -n "${kernel_work_dir}" ]] || exit_with_error "Coral Edge TPU" "kernel_work_dir is not set"
	[[ -f "${compat_patch}" ]] || exit_with_error "Coral Edge TPU" "Missing compatibility patch: ${compat_patch}"

	fetch_from_repo "$(coral_upstream_url)" "coral-gasket-driver" "$(coral_upstream_ref)"

	local source_root="${SRC}/cache/sources/coral-gasket-driver"
	local module_build_dir="${WORKDIR}/coral-edgetpu-${kernel_version_family}"
	local module_install_dir="${install_mod_path}/lib/modules/${kernel_version_family}/extra/coral-edgetpu"

	[[ -f "${source_root}/src/Makefile" ]] || exit_with_error "Coral Edge TPU" "Missing driver sources: ${source_root}"
	display_alert "Coral Edge TPU" "Building gasket/apex for ${kernel_version_family}" "info"

	rm -rf "${module_build_dir}"
	install -d -m 0755 "${module_build_dir}" "${module_install_dir}"
	cp -a "${source_root}/." "${module_build_dir}/"
	rm -rf "${module_build_dir}/.git"
	patch --batch --forward -d "${module_build_dir}" -p1 < "${compat_patch}"

	run_kernel_make -C "${kernel_work_dir}" "M=${module_build_dir}/src" modules

	local module_file
	for module_file in gasket.ko apex.ko; do
		[[ -f "${module_build_dir}/src/${module_file}" ]] || exit_with_error "Coral Edge TPU" "Missing ${module_file} after build"
	done

	install -m 0644 "${module_build_dir}/src/gasket.ko" "${module_build_dir}/src/apex.ko" "${module_install_dir}/"
	depmod -b "${install_mod_path}" "${kernel_version_family}"
	rm -rf "${module_build_dir}"
}
