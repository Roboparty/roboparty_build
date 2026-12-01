# @description Installs the `armbian-config` management tool from a .deb. Resolves the version from the RoboParty APT server, then falls back to the upstream GitHub release tag. Avoids the github.armbian.com/configng APT index, which can advertise a version whose file is already gone (404). Desktop module data comes from the armbian-configng git clone refreshed by config-desktop.sh, pinned to the same tag.

# Upstream publishes armbian-config as a GitHub release asset:
#   https://github.com/armbian/configng/releases/download/<tag>/armbian-config_<tag>_all.deb
# The RoboParty APT sync mirrors the latest release into https://apt.roboparty.com
# (routing.yaml). This builds from that pool, falling back to the GitHub asset.
# No version is pinned in this file: `apt` is the source of truth, so the daily
# sync in Robo_OS decides which version builds.

# Echo the armbian-config version to install. Prefer the RoboParty APT index so
# the .deb is guaranteed present; fall back to the latest upstream release tag.
function resolve_armbian_config_version() {
	if [[ -n "${ARMBIAN_CONFIG_VERSION:-}" ]]; then
		printf '%s\n' "${ARMBIAN_CONFIG_VERSION}"
		return 0
	fi

	local arch="${ARCH:-arm64}"
	local index version url
	local -a indexes=(
		"https://apt.roboparty.com/dists/common/main/binary-${arch}/Packages"
		"https://apt.roboparty.com/dists/common/main/binary-arm64/Packages"
	)
	for url in "${indexes[@]}"; do
		index="$(curl -fsSL --max-time 30 "${url}" 2>/dev/null || true)"
		[[ -n "${index}" ]] || continue
		version="$(printf '%s\n' "${index}" | awk '
			/^Package: / { found = ($2 == "armbian-config"); next }
			found && /^Version: / { print $2; exit }
		')"
		if [[ -n "${version}" ]]; then
			printf '%s\n' "${version}"
			return 0
		fi
	done

	version="$(curl -fsSL --max-time 30 \
		"https://api.github.com/repos/armbian/configng/releases/latest" 2>/dev/null |
		sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n1)"
	if [[ -z "${version}" ]]; then
		exit_with_error "armbian-config version" \
			"cannot resolve from RoboParty APT or the armbian/configng releases"
	fi
	printf '%s\n' "${version}"
}

function install_armbian_config_from_deb() {
	declare -r version="${1:?armbian-config version is required}"
	declare -r deb_name="armbian-config_${version}_all.deb"
	declare -r local_url="${ARMBIAN_CONFIG_URL:-https://apt.roboparty.com/pool/main/a/armbian-config/${deb_name}}"
	declare -r github_url="https://github.com/armbian/configng/releases/download/${version}/${deb_name}"
	declare -r dest="${SDCARD}/tmp/${deb_name}"

	display_alert "Installing armbian-config from .deb" "${version} (${local_url})" "info"
	if ! curl -fsSL -o "${dest}" "${local_url}"; then
		display_alert "armbian-config not on RoboParty APT" "falling back to ${github_url}" "warn"
		curl -fsSL -o "${dest}" "${github_url}" ||
			exit_with_error "armbian-config download" "failed: ${github_url}"
	fi
	if [[ -n "${ARMBIAN_CONFIG_SHA256:-}" ]]; then
		echo "${ARMBIAN_CONFIG_SHA256}  ${dest}" | sha256sum -c -
	fi
	chroot_sdcard_apt_get_install "/tmp/${deb_name}"
	rm -f "${dest}"
}

# Desktop images install armbian-config during rootfs creation. Install it on
# CLI images too, from the same version.
function post_armbian_repo_customize_image__install_armbian_config_cli() {
	[[ "${BUILD_DESKTOP:-no}" == "yes" ]] && return 0
	install_armbian_config_from_deb "$(resolve_armbian_config_version)"
}
