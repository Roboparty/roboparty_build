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
	# Snapshot the package set so the image records what the RoboParty
	# install adds. dpkg-query output is sorted, but sort again for comm.
	local pkg_before="${SDCARD}/tmp/roboparty-dpkg-before"
	local pkg_after="${SDCARD}/tmp/roboparty-dpkg-after"
	chroot_sdcard_with_stdout dpkg-query -W -f='${Package} ${Version}\n' | LC_ALL=C sort > "${pkg_before}"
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
		# --force-overwrite: boards using armbian-firmware-full (e.g. rubikpi-3)
		# already ship the MT7922 blobs this deb also provides.
		chroot_sdcard_apt_get --no-install-recommends \
			-o Dpkg::Options::=--force-overwrite install robopi-firmware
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
				python3-libnvinfer libnvinfer-bin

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
	if [[ "${BOARD}" == "orangepizero3w" ]]; then
		# Head application (deb/roboparty_realtime -> roboparty-headapp).
		# Prefer the published package (routing.yaml pulls it into common); fall
		# back to the locally built deb so image builds also work before the apt
		# sync catches up. headapp needs roboparty-rp-head >= 0.2.4, which the
		# same sync publishes.
		if ! chroot_sdcard_apt_get_install roboparty-headapp; then
			display_alert "RoboParty APT" \
				"roboparty-headapp not published yet; installing the local deb" "wrn"
			local headapp_deb="${SRC}/../../deb/roboparty-headapp_0.4.2_all.deb"
			local rphead_deb="${SRC}/../../deb/roboparty-rp-head_0.2.4-1_arm64.deb"
			[[ -f "${headapp_deb}" ]] || exit_with_error "head application deb missing" "${headapp_deb}"
			[[ -f "${rphead_deb}" ]] || exit_with_error "rp-head deb missing" "${rphead_deb}"
			install -m 0644 "${headapp_deb}" "${SDCARD}/tmp/roboparty-headapp.deb"
			install -m 0644 "${rphead_deb}" "${SDCARD}/tmp/roboparty-rp-head.deb"
			chroot_sdcard_apt_get_install /tmp/roboparty-rp-head.deb /tmp/roboparty-headapp.deb
			rm -f "${SDCARD}/tmp/roboparty-headapp.deb" "${SDCARD}/tmp/roboparty-rp-head.deb"
		fi
	fi

	# Write the list of packages this image gained into the rootfs.
	chroot_sdcard_with_stdout dpkg-query -W -f='${Package} ${Version}\n' | LC_ALL=C sort > "${pkg_after}"
	install -d -m 0755 "${SDCARD}/usr/share/roboparty"
	# Name the file after the image: vendor, version, board, release, branch.
	local image_stem="${VENDOR}_${IMAGE_VERSION:-${REVISION}}_${IMAGE_FILE_ID:-${BOARD}_${RELEASE}_${BRANCH}}"
	local pkg_list_name="${image_stem}.packages.txt"
	{
		printf '# Packages installed by roboos.sh, from any repository.\n'
		printf '#\n'
		printf '# board : %s\n' "${BOARD}"
		printf '# arch  : %s\n' "${ARCH}"
		printf '# suite : %s\n' "${roboparty_dist:-none}"
		printf '# date  : %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
		printf '#\n'
		printf '[roboparty]\n'
		printf '%-34s %s\n' package version
		local package version
		while read -r package version; do
			printf '%-34s %s\n' "${package}" "${version}"
		done < <(grep -E '^(roboparty-|robopi-|adbd )' "${pkg_after}")
		printf '\n[other]\n'
		printf '%-34s %s\n' package version
		while read -r package version; do
			printf '%-34s %s\n' "${package}" "${version}"
		done < <(comm -13 "${pkg_before}" "${pkg_after}" |
			grep -vE '^(roboparty-|robopi-|adbd )')
	} > "${SDCARD}/usr/share/roboparty/${pkg_list_name}"
	ln -sf "${pkg_list_name}" "${SDCARD}/usr/share/roboparty/installed-packages.txt"
	# Keep a copy for the build output directory. post_build_image renames it
	# to the final image name, which includes the real kernel version.
	install -d -m 0755 "${DESTIMG}"
	cp -f "${SDCARD}/usr/share/roboparty/${pkg_list_name}" "${DESTIMG}/${pkg_list_name}"
	display_alert "RoboParty APT" \
		"package list staged: ${DESTIMG}/${pkg_list_name}" "info"
	rm -f "${pkg_before}" "${pkg_after}"
	display_alert "RoboParty APT" \
		"package list: /usr/share/roboparty/${pkg_list_name}" "info"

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

# Copy the package list next to the image, named after the final image file.
# post_build_image_modify is called directly by rootfs-to-image.sh with the
# image path; it does not go through the extension hook dispatcher.
function post_build_image_modify() {
	local image_file="${1:-}"
	# Same stem as the in-image file: IMAGE_FILE_ID has no vendor prefix.
	local image_stem="${VENDOR}_${IMAGE_VERSION:-${REVISION}}_${IMAGE_FILE_ID}"
	local package_list="${DESTIMG}/${image_stem}.packages.txt"

	[[ -n "${image_file}" ]] || return 0
	display_alert "RoboParty APT" "staged list: ${package_list}" "info"
	if [[ ! -f "${package_list}" ]]; then
		display_alert "RoboParty APT" "staged list missing; skipping" "wrn"
		return 0
	fi

	{
		printf '# image : %s\n' "$(basename "${image_file}")"
		cat "${package_list}"
	} > "${image_file}.packages.txt"
	rm -f "${package_list}"
	display_alert "RoboParty APT" \
		"package list: $(basename "${image_file}").packages.txt" "info"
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
