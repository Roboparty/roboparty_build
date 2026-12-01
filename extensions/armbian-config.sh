# @description Installs the `armbian-config` management tool from a pinned .deb. Downloads from the RoboParty APT server first, falling back to the upstream GitHub release asset. Avoids the github.armbian.com/configng APT index, which can advertise a version whose file is already gone (404). Desktop module data still comes from the armbian-configng git clone refreshed by config-desktop.sh.

# Upstream publishes armbian-config as a GitHub release asset:
#   https://github.com/armbian/configng/releases/download/<tag>/armbian-config_<tag>_all.deb
# The RoboParty APT sync mirrors it into https://apt.roboparty.com (routing.yaml),
# and this builds from that pool, falling back to the GitHub release asset.
# The pinned version lives in rootfs-create.sh so changing it invalidates the
# rootfs cache (that file is part of the cache fingerprint). The CLI fallback
# below repeats the same pin; keep both in sync.

# Keep in sync with rootfs-create.sh and config-desktop.sh.
ARMBIAN_CONFIG_VERSION_DEFAULT="${ARMBIAN_CONFIG_VERSION_DEFAULT:-26.8.0-trunk.426.1201.102830}"

function install_armbian_config_from_deb() {
	declare -r version="${1:?armbian-config version is required}"
	declare -r deb_name="armbian-config_${version}_all.deb"
	declare -r local_url="${ARMBIAN_CONFIG_URL:-https://apt.roboparty.com/pool/main/a/armbian-config/${deb_name}}"
	declare -r github_url="https://github.com/armbian/configng/releases/download/${version}/${deb_name}"
	declare -r dest="${SDCARD}/tmp/${deb_name}"

	display_alert "Installing armbian-config from pinned .deb" "${local_url}" "info"
	if ! curl -fsSL -o "${dest}" "${local_url}"; then
		display_alert "armbian-config not on RoboParty APT" "falling back to ${github_url}" "warn"
		curl -fsSL -o "${dest}" "${github_url}"
	fi
	if [[ -n "${ARMBIAN_CONFIG_SHA256:-}" ]]; then
		echo "${ARMBIAN_CONFIG_SHA256}  ${dest}" | sha256sum -c -
	fi
	chroot_sdcard_apt_get_install "/tmp/${deb_name}"
	rm -f "${dest}"
}

# Desktop images install armbian-config during rootfs creation. Install it on
# CLI images too, from the same pinned .deb.
function post_armbian_repo_customize_image__install_armbian_config_cli() {
	[[ "${BUILD_DESKTOP:-no}" == "yes" ]] && return 0
	install_armbian_config_from_deb "${ARMBIAN_CONFIG_VERSION:-${ARMBIAN_CONFIG_VERSION_DEFAULT}}"
}
