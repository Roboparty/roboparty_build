function post_customize_image__install_roboparty() {
	[[ "${BUILD_ROS2}" == "yes" ]] || return 0
	[[ "${BUILD_ROBOOS_PACKAGES}" == "yes" ]] || return 0

	# Add the signed RoboParty APT repository and install the robot stack from it.
	# Map each board to its APT suite: rdk-x5 -> robopi0,
	# orangepi5-plus -> robopi1, robopi2 -> robopi2.
	local roboparty_dist=""
	local roboparty_board_repo="no"
	case "${BOARD}" in
		rdk-x5) roboparty_dist="robopi0" ;;
		orangepi5-plus) roboparty_dist="robopi1" ;;
		robopi2) roboparty_dist="robopi2" ;;
		jetson-orin-nx) roboparty_dist="robopi4" ;;
	esac
	install -d "${SDCARD}/usr/share/keyrings" "${SDCARD}/etc/apt/sources.list.d"
	curl -fsSL "https://apt.roboparty.com/roboparty.gpg" \
		| gpg --batch --dearmor --yes -o "${SDCARD}/usr/share/keyrings/roboparty-archive-keyring.gpg"
	chmod 644 "${SDCARD}/usr/share/keyrings/roboparty-archive-keyring.gpg"
	# Use the target architecture so x86 images read the same repository.
	cat > "${SDCARD}/etc/apt/sources.list.d/roboparty.list" <<- EOF
		deb [arch=${ARCH} signed-by=/usr/share/keyrings/roboparty-archive-keyring.gpg] https://apt.roboparty.com common main
	EOF
	if [[ -n "${roboparty_dist}" ]]; then
		# Skip the board suite until it is published; apt-get update would fail on 404.
		if curl -fsSI --max-time 10 \
			"https://apt.roboparty.com/dists/${roboparty_dist}/Release" >/dev/null 2>&1; then
			cat >> "${SDCARD}/etc/apt/sources.list.d/roboparty.list" <<- EOF
				deb [arch=${ARCH} signed-by=/usr/share/keyrings/roboparty-archive-keyring.gpg] https://apt.roboparty.com ${roboparty_dist} main
			EOF
			roboparty_board_repo="yes"
		else
			display_alert "RoboParty APT" "suite ${roboparty_dist} not published; using common only" "wrn"
		fi
	fi
	chroot_sdcard_apt_get_update
	# chroot_sdcard_apt_get upgrade
	chroot_sdcard_apt_get_install roboparty-all robopi-tui
	# The prebuilt deploy bundle ships the colcon install tree and src/, so the
	# image needs no colcon build.
	# Local ROBOPARTY_DEPLOY_DEB fallback disabled. Use roboparty-deploy from APT.
	# local deploy_deb="${ROBOPARTY_DEPLOY_DEB:-}"
	# if [[ -n "${deploy_deb}" ]]; then
	# 	[[ -f "${deploy_deb}" ]] ||
	# 		exit_with_error "RoboParty deploy deb missing" "${deploy_deb}"
	# 	install -m 0644 "${deploy_deb}" "${SDCARD}/tmp/roboparty-deploy.deb"
	# 	chroot_sdcard_apt_get --no-install-recommends install /tmp/roboparty-deploy.deb
	# 	rm -f "${SDCARD}/tmp/roboparty-deploy.deb"
	# apt-cache cannot see the repo here: Armbian unmounts the shared APT lists
	# before customize steps run. Install directly so apt mounts them.
	chroot_sdcard_apt_get_install roboparty-deploy
	# robopi-tui only Recommends adbd and adb, and this build runs with
	# --no-install-recommends. Install the ADB daemon and client explicitly.
	chroot_sdcard_apt_get_install adbd adb
	if [[ "${ARCH}" == "arm64" ]]; then
		# MediaTek firmware package; explicitly installed on every arm64 image.
		chroot_sdcard_apt_get_install robopi-firmware
	fi
	if [[ "${BOARD}" == "robopi2" ]]; then
		if [[ "${roboparty_board_repo}" == "yes" ]]; then
			# RK3588-only WS2812/SIG/PMIC helpers; firmware is installed above.
			chroot_sdcard_apt_get_install robopi-addon
		else
			display_alert "RoboParty APT" \
				"robopi2 suite not published; skipping robopi-addon" "wrn"
		fi
	fi
	if [[ "${BOARD}" == "jetson-orin-nx" ]]; then
		if [[ "${roboparty_board_repo}" == "yes" ]]; then
			# NVIDIA L4T runtime/GPU libraries from the robopi4 suite. The
			# firmware deb is repacked upstream: it drops the rtl8852cu_*
			# files owned by armbian-firmware.
			# roboparty-nvi pulls the L4T runtime and gpu-burn from the
			# robopi4 suite. Install init first: its postinst only writes
			# BSP defaults when the BSP marker exists, so it is a no-op.
			chroot_sdcard_apt_get_install nvidia-l4t-init
			# nvidia-l4t-core's preinst reads /proc/device-tree/compatible
			# and aborts on an x86 build host. The BSP marker makes it skip
			# that platform check.
			local nvi_marker="${SDCARD}/opt/nvidia/l4t-packages/.nv-l4t-disable-boot-fw-update-in-preinstall"
			install -d -m 0755 "$(dirname "${nvi_marker}")"
			touch "${nvi_marker}"
			# Local ci-debs fallback disabled. roboparty-nvi is in robopi4.
			# local nvi_deb
			# nvi_deb="$(find "${SRC}/../../deb/roboparty_nvi/ci-debs" -maxdepth 1 \
			# 	-name 'roboparty-nvi_*_arm64.deb' -print -quit 2>/dev/null || true)"
			# if [[ -n "${nvi_deb}" && -f "${nvi_deb}" ]]; then
			# 	chroot_sdcard_apt_get_install \
			# 		nvidia-l4t-core nvidia-l4t-cuda \
			# 		nvidia-l4t-cuda-nvgpu nvidia-l4t-cuda-utils \
			# 		nvidia-l4t-firmware nvidia-l4t-nvml nvidia-l4t-tools
			# 	install -m 0644 "${nvi_deb}" "${SDCARD}/tmp/roboparty-nvi.deb"
			# 	chroot_sdcard dpkg -i /tmp/roboparty-nvi.deb
			# 	rm -f "${SDCARD}/tmp/roboparty-nvi.deb"
			# else
			# 	chroot_sdcard_apt_get_install roboparty-nvi
			# fi
			chroot_sdcard_apt_get_install roboparty-nvi
			rm -f "${nvi_marker}"

			# NVIDIA Jetson repo for the CUDA toolkit and TensorRT.
			curl -fsSL "https://repo.download.nvidia.com/jetson/jetson-ota-public.asc" |
				gpg --batch --dearmor --yes -o "${SDCARD}/usr/share/keyrings/nvidia-jetson.gpg"
			chmod 644 "${SDCARD}/usr/share/keyrings/nvidia-jetson.gpg"
			cat > "${SDCARD}/etc/apt/sources.list.d/nvidia-jetson.list" <<- EOF
				deb [signed-by=/usr/share/keyrings/nvidia-jetson.gpg] https://repo.download.nvidia.com/jetson/common r39.2 main
			EOF
			chroot_sdcard_apt_get_update
			chroot_sdcard_apt_get_install \
				cuda-toolkit-13-2 nvidia-tensorrt \
				python3-libnvinfer libnvinfer-bin \
				python3-pip

			# jtop can read the Jetson power/thermal data.
			chroot_sdcard python3 -m pip install --break-system-packages jetson-stats

			# roboparty-opencv 暂不加入镜像（也不进 APT 软件源）。
		else
			display_alert "RoboParty APT" \
				"robopi4 suite not published; skipping nvidia-l4t" "wrn"
		fi
	fi
	if [[ "${BOARD}" == "rdk-x5" ]] && [[ "${roboparty_board_repo}" == "yes" ]]; then
		# roboparty-rdk pulls fake-hobot-base and the vendor hobot-* stack.
		chroot_sdcard_apt_get_install roboparty-rdk
		chroot_sdcard_apt_get --no-install-recommends \
			-o Dpkg::Options::=--force-overwrite install hobot-wifi
	fi

	# Local package installation is disabled; keep this block for offline
	# fallback if the public repo is unavailable.
	# local roboparty_deb_dir="${ROBOPARTY_DEB_DIR:-${SRC}/../../hex/temp_deb}"
	# local roboparty_stage="/tmp/roboparty-debs"
	# local deb_file
	# local -a roboparty_debs=(
	# 	roboparty-base_1.1.8-2_all.deb
	# 	roboparty-bms_1.5.1-1_arm64.deb
	# 	robopi-addon_1.8.4-1_arm64.deb
	# 	robopi-analyze_1.0.10-1_all.deb
	# 	adbd_1.0.6-1_arm64.deb
	# )
	# local -a roboparty_install_paths=()
	# for deb_file in "${roboparty_debs[@]}"; do
	# 	[[ -f "${roboparty_deb_dir}/${deb_file}" ]] || exit_with_error "Missing local RoboParty package" "${roboparty_deb_dir}/${deb_file}"
	# 	dpkg-deb --info "${roboparty_deb_dir}/${deb_file}" > /dev/null
	# done

	# install -d -m 0755 "${SDCARD}${roboparty_stage}"
	# for deb_file in "${roboparty_debs[@]}"; do
	# 	install -m 0644 "${roboparty_deb_dir}/${deb_file}" "${SDCARD}${roboparty_stage}/${deb_file}"
	# 	roboparty_install_paths+=("${roboparty_stage}/${deb_file}")
	# done
	# chroot_sdcard_apt_get_update
	# chroot_sdcard_apt_get_install --allow-downgrades "${roboparty_install_paths[@]}"
	# for deb_file in "${roboparty_debs[@]}"; do
	# 	rm -f "${SDCARD}${roboparty_stage}/${deb_file}"
	# done
	# rmdir "${SDCARD}${roboparty_stage}"

	local realtime_unit realtime_dropin_dir
	for realtime_unit in rp-server.service bms.service; do
		realtime_dropin_dir="${SDCARD}/etc/systemd/system/${realtime_unit}.d"
		install -d -m 0755 "${realtime_dropin_dir}"
		cat > "${realtime_dropin_dir}/10-realtime.conf" <<- EOF
			[Service]
			LimitRTPRIO=99
			LimitMEMLOCK=infinity
		EOF
	done
	# Ensure the selected target locale is generated in the customized rootfs.
	local target_locale="${DEST_LANG:-en_US.UTF-8}"
	if [[ -f "${SDCARD}/etc/locale.gen" ]]; then
		sed -i -E "s|^[#[:space:]]*(${target_locale//./\\.}[[:space:]]+UTF-8)|\\1|" "${SDCARD}/etc/locale.gen" || true
	fi
	chroot_sdcard LC_ALL=C LANG=C locale-gen "${target_locale}"
	chroot_sdcard LC_ALL=C LANG=C update-locale "LANG=${target_locale}" "LANGUAGE=${target_locale}" "LC_MESSAGES=${target_locale}"
}

function post_family_tweaks_bsp__roboparty_product_template() {
	case "${BOARD}" in
		rdk-x5|robopi2) ;;
		*) return 0 ;;
	esac
	install -d -m 0755 "${destination}/usr/share/roboparty"
	cat > "${destination}/usr/share/roboparty/product-template.json" <<-'EOF'
		{
		  "schema": 1,
		  "provisioned": false,
		  "board": "",
		  "product": "",
		  "sku": "",
		  "dof": 0
		}
	EOF
}

# Install the RoboParty XFCE wallpaper for newly-created users on every
# RoboParty desktop image (the per-board hook used to live in robopi2.conf).
function post_family_tweaks__roboparty_xfce_wallpaper() {
	if [[ "${BUILD_DESKTOP}" != "yes" || "${DESKTOP_ENVIRONMENT}" != "xfce" ]]; then
		return 0
	fi

	display_alert "${BOARD}" "Configuring XFCE wallpaper" "info"

	local wallpaper_src="${SRC}/packages/bsp/robopi2/robopi-default.png"
	local wallpaper_dst="${SDCARD}/usr/share/backgrounds/roboparty/robopi-default.png"
	local xfce_config="${SDCARD}/etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-desktop.xml"

	if [[ ! -f "${wallpaper_src}" ]]; then
		display_alert "${BOARD}" "Wallpaper not found: ${wallpaper_src}" "wrn"
		return 0
	fi

	mkdir -p "$(dirname "${wallpaper_dst}")" "$(dirname "${xfce_config}")"
	cp -f "${wallpaper_src}" "${wallpaper_dst}"

	cat > "${xfce_config}" <<- 'EOF'
		<?xml version="1.0" encoding="UTF-8"?>
		<channel name="xfce4-desktop" version="1.0">
		  <property name="backdrop" type="empty">
		    <property name="screen0" type="empty">
		      <property name="monitor0" type="empty">
		        <property name="workspace0" type="empty">
		          <property name="last-image" type="string" value="/usr/share/backgrounds/roboparty/robopi-default.png"/>
		          <property name="image-style" type="int" value="5"/>
		          <property name="image-show" type="int" value="0"/>
		        </property>
		      </property>
		    </property>
		  </property>
		</channel>
	EOF
}

# Runs as robo inside the target rootfs, not on the build host.
# function roboparty_build_deploy() {
# 	set -eo pipefail
# 	[[ "${BUILD_ROS2:-no}" == "yes" ]] || return 0
# 	cd /home/robo/roboparty_deploy
# 
# 	if [[ -n "${ROS_SETUP:-}" && -f "${ROS_SETUP}" ]]; then
# 		source "${ROS_SETUP}"
# 	elif [[ -n "${ROS_DISTRO:-}" && -f "/opt/ros/${ROS_DISTRO}/setup.bash" ]]; then
# 		source "/opt/ros/${ROS_DISTRO}/setup.bash"
# 	else
# 		local ros_setup
# 		for ros_setup in /opt/ros/*/setup.bash; do
# 			[[ -f "${ros_setup}" ]] && source "${ros_setup}" && break
# 		done
# 	fi
# 
# 	# Release flags follow the upstream -march=native and keep QEMU builds portable.
# 	colcon build --symlink-install --parallel-workers 4 \
# 		--paths src/motors src/imu src/inference src/camera \
# 		--event-handlers console_direct+ \
# 		--cmake-args -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF \
# 		'-DCMAKE_C_FLAGS_RELEASE=-O3 -DNDEBUG -march=armv8-a' \
# 		'-DCMAKE_CXX_FLAGS_RELEASE=-O3 -DNDEBUG -march=armv8-a'
# 
# 	source install/setup.bash
# 	local package
# 	for package in roboparty_motors roboparty_imu roboparty_inference; do
# 		ros2 pkg prefix "${package}"
# 	done
# }
# 
# Build the upstream deployment workspace in the target rootfs.
# function post_customize_image__600_clone_roboparty_deploy() {
# 	[[ "${BUILD_ROS2}" == "yes" ]] || return 0
# 
# 	# The deb already ships the prebuilt workspace (manifest.json). Skip the
# 	# source build in that case. Runs after install_roboparty (500) so the
# 	# deploy deb can be installed from APT first.
# 	if [[ -f "${SDCARD}/home/robo/roboparty_deploy/manifest.json" ]]; then
# 		display_alert "RoboParty deploy" \
# 			"prebuilt roboparty-deploy installed; skipping source build" "info"
# 		return 0
# 	fi
# 
# 	local repo_url="https://github.com/Roboparty/roboparty_deploy"
# 	local repo_dirname="roboparty_deploy"
# 
# 	local user_name="robo"
# 	local user_home="/home/${user_name}"
# 	local clone_dir="${SDCARD}${user_home}/${repo_dirname}"
# 
# 	# Route GitHub through GITHUB_SOURCE (REGIONAL_MIRROR=china sets ghproxy).
# 	local deploy_url="${repo_url}"
# 	local -a git_env=()
# 	if [[ "${GITHUB_MIRROR:-}" == "ghproxy" && -n "${GITHUB_SOURCE:-}" ]]; then
# 		deploy_url="${GITHUB_SOURCE}/${repo_url#https://github.com/}"
# 		local mirror_cfg="${WORKDIR}/git-mirror-${repo_dirname}.gitconfig"
# 		cp -f "${HOME}/.gitconfig" "${mirror_cfg}" 2>/dev/null || :
# 		git config --file "${mirror_cfg}" url."${GITHUB_SOURCE}/".insteadOf "https://github.com/"
# 		git_env=("GIT_CONFIG_GLOBAL=${mirror_cfg}")
# 	fi
# 
# 	local cache_deploy="${SRC}/cache/sources/roboparty_deploy"
# 	local source_dir=""
# 
# 	if [[ -d "${cache_deploy}/src" ]]; then
# 		source_dir="${cache_deploy}"
# 	else
# 		source_dir="${cache_deploy}"
# 		install -d -m 0755 "$(dirname "${source_dir}")"
# 		rm -rf "${source_dir}"
# 		display_alert "RoboParty deploy" "cloning ${deploy_url} -> cache ${source_dir}" "info"
# 		local clone_ok="no" attempt
# 		for attempt in 1 2 3; do
# 			if run_host_command_logged "${git_env[@]}" git clone --depth=1 "${deploy_url}" "${source_dir}"; then
# 				clone_ok="yes"
# 				break
# 			fi
# 			rm -rf "${source_dir}"
# 			sleep 5
# 		done
# 		[[ "${clone_ok}" == "yes" ]] || exit_with_error "RoboParty deploy" "clone failed: ${deploy_url}"
# 
# 		# Submodule updates re-read the global config, so pass the mirror config explicitly.
# 		run_host_command_logged "${git_env[@]}" git -C "${source_dir}" submodule update --init --recursive --remote --depth=1 --jobs=4
# 	fi
# 
# 	if [[ "${ROBOPARTY_DEPLOY_UPDATE:-no}" == "yes" && "${source_dir}" == "${cache_deploy}" ]]; then
# 		display_alert "RoboParty deploy" "updating cached snapshot ${source_dir}" "info"
# 		run_host_command_logged "${git_env[@]}" git -C "${source_dir}" fetch --depth=1 origin
# 		run_host_command_logged "${git_env[@]}" git -C "${source_dir}" reset --hard FETCH_HEAD
# 		run_host_command_logged "${git_env[@]}" git -C "${source_dir}" submodule update --init --recursive --remote --depth=1 --jobs=4
# 	fi
# 
# 	display_alert "RoboParty deploy" "using ${source_dir} -> ${user_home}/${repo_dirname}" "info"
# 	install -d -m 0755 "${clone_dir}"
# 	rsync -a --delete-excluded --exclude='.git' --exclude='/build' --exclude='/install' --exclude='/log' \
# 		"${source_dir}/" "${clone_dir}/"
# 	chroot_sdcard chown -R "${user_name}:${user_name}" "${user_home}/${repo_dirname}"
# 
# 	local ros_setup_found="no" ros_setup_path
# 	for ros_setup_path in "${SDCARD}"/opt/ros/*/setup.bash; do
# 		[[ -f "${ros_setup_path}" ]] && { ros_setup_found="yes"; break; }
# 	done
# 	[[ "${ros_setup_found}" == "yes" ]] || exit_with_error "RoboParty deploy requires ROS 2"
# 
# 	# Reuse the colcon build when source id, submodules and ROS distro match.
# 	local deploy_rev deploy_dirty deploy_submodules ros_distro_name deploy_key
# 	local build_cache_root="${SRC}/cache/sources/roboparty_deploy-build"
# 	local build_cache="" deploy_cache_hit="no"
# 	if [[ "${ROBOPARTY_DEPLOY_CACHE:-yes}" == "yes" ]]; then
# 		deploy_rev="$(git -C "${source_dir}" rev-parse HEAD 2>/dev/null || true)"
# 		if [[ -z "${deploy_rev}" ]]; then
# 			# Fail safe: rebuild when the source id is unknown.
# 			display_alert "RoboParty deploy" "cannot read source id; cache disabled" "wrn"
# 		else
# 			deploy_dirty="$(git -C "${source_dir}" status --porcelain 2>/dev/null || true)"
# 			deploy_submodules="$(git -C "${source_dir}" submodule status --recursive 2>/dev/null || true)"
# 			ros_distro_name="$(basename "$(dirname "${ros_setup_path}")")"
# 			deploy_key="$(printf '%s\n%s\n%s\n%s\n%s\n' "roboparty-deploy-build-v1" \
# 				"${deploy_rev}" "${deploy_dirty}" "${deploy_submodules}" "${ros_distro_name}" \
# 				| sha256sum | cut -c1-16)"
# 			build_cache="${build_cache_root}/${deploy_key}"
# 			if [[ -d "${build_cache}/build" && -d "${build_cache}/install" ]]; then
# 				display_alert "RoboParty deploy" \
# 					"reusing cached colcon build ${deploy_rev:0:12} (${deploy_key})" "info"
# 				install -d -m 0755 "${clone_dir}/build" "${clone_dir}/install"
# 				rsync -a --delete "${build_cache}/build/" "${clone_dir}/build/"
# 				rsync -a --delete "${build_cache}/install/" "${clone_dir}/install/"
# 				chroot_sdcard chown -R "${user_name}:${user_name}" "${user_home}/${repo_dirname}"
# 				deploy_cache_hit="yes"
# 			fi
# 		fi
# 	fi
# 
# 	if [[ "${deploy_cache_hit}" != "yes" ]]; then
# 		{
# 			printf '#!/usr/bin/env bash\n'
# 			declare -f roboparty_build_deploy
# 			printf '\nroboparty_build_deploy\n'
# 		} > "${SDCARD}/tmp/roboparty-build-deploy.sh"
# 		chmod 0755 "${SDCARD}/tmp/roboparty-build-deploy.sh"
# 		display_alert "RoboParty deploy" "building ARM64 workspace inside rootfs" "info"
# 		chroot_sdcard runuser -u "${user_name}" -- env \
# 			-u ROS_DISTRO -u ROS_SETUP -u AMENT_PREFIX_PATH -u CMAKE_PREFIX_PATH \
# 			-u COLCON_PREFIX_PATH -u ROS_PACKAGE_PATH \
# 			BUILD_ROS2="${BUILD_ROS2}" HOME="${user_home}" CCACHE_DISABLE=1 \
# 			CMAKE_BUILD_PARALLEL_LEVEL=8 MAKEFLAGS=-j8 /tmp/roboparty-build-deploy.sh
# 		rm -f "${SDCARD}/tmp/roboparty-build-deploy.sh"
# 
# 		if [[ -n "${build_cache}" ]]; then
# 			local save_tmp="${build_cache}.tmp.$$"
# 			rm -rf "${save_tmp}"
# 			install -d -m 0755 "${save_tmp}"
# 			rsync -a "${clone_dir}/build/" "${save_tmp}/build/"
# 			rsync -a "${clone_dir}/install/" "${save_tmp}/install/"
# 			printf '%s\n' "${deploy_key}" > "${save_tmp}/KEY"
# 			rm -rf "${build_cache}"
# 			mv "${save_tmp}" "${build_cache}"
# 			display_alert "RoboParty deploy" \
# 				"cached colcon build ${deploy_rev:0:12} (${deploy_key})" "info"
# 			local keep="${ROBOPARTY_DEPLOY_CACHE_KEEP:-2}"
# 			ls -1dt "${build_cache_root}"/* 2>/dev/null | tail -n +$((keep + 1)) | xargs -r rm -rf || true
# 		fi
# 	fi
# }

# Disable the Armbian package repository after image-late repo setup, so
# same-name packages cannot replace the RoboParty-built kernel/DTB.
# Keep armbian-config (configng) enabled.
function post_repo_customize_image__roboos_disable_armbian_apt_source() {
	local f
	for f in "${SDCARD}"/etc/apt/sources.list.d/armbian*.sources "${SDCARD}"/etc/apt/sources.list.d/armbian*.list; do
		[[ -f "${f}" ]] || continue
		grep -qi "configng" "${f}" && continue
		display_alert "${BOARD}" "Disabling Armbian APT source" "$(basename "${f}")" "info"
		mv "${f}" "${f}.disabled"
	done
	return 0
}
