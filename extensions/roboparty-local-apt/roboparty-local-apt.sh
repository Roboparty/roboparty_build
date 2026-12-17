# SPDX-License-Identifier: GPL-3.0
# Copyright (C) 2026 RoboParty
#
# Persisted local APT fallback for packages not yet synced into
# https://apt.roboparty.com. The repository data lives in config/ so a fresh
# checkout has everything needed; enable with
# ENABLE_EXTENSIONS=roboparty-local-apt.

function post_customize_image__100_enable_roboparty_local_apt() {
	local src_repo="${SRC}/config/roboparty-local-apt"
	[[ -f "${src_repo}/Packages" ]] || return 0
	display_alert "RoboParty local APT" "mounting fallback repo from ${src_repo}" "info"
	mkdir -p "${SDCARD}/tmp/roboparty-local-apt"
	mount -o bind,ro "${src_repo}" "${SDCARD}/tmp/roboparty-local-apt"
	install -d "${SDCARD}/etc/apt/sources.list.d"
	echo "deb [trusted=yes] file:///tmp/roboparty-local-apt ./" \
		> "${SDCARD}/etc/apt/sources.list.d/roboparty-local.list"
}

function post_customize_image__999_cleanup_roboparty_local_apt() {
	rm -f "${SDCARD}/etc/apt/sources.list.d/roboparty-local.list"
	if mountpoint -q "${SDCARD}/tmp/roboparty-local-apt"; then
		umount "${SDCARD}/tmp/roboparty-local-apt"
	fi
	rmdir "${SDCARD}/tmp/roboparty-local-apt" 2>/dev/null || true
}
