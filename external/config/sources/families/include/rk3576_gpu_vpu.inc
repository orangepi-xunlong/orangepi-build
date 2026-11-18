rk3576_gpu_vpu_tweaks()
{
	[[ ${BOARD} =~ ^(orangepizero3wpro|orangepi4ultra)$ ]] || return 0
	[[ ${BRANCH} =~ ^(legacy|next)$ ]] || return 0
	[[ ${RELEASE} =~ ^(resolute|trixie)$ ]] || return 0
	case ${SELECTED_CONFIGURATION} in
		cli_standard)
			rk3576_server_multimedia_tweaks
			return
			;;
		cli_minimal)
			[[ ${BRANCH} == next ]] || return 0
			rk3576_server_multimedia_tweaks
			return
			;;
		desktop) [[ ${DESKTOP_ENVIRONMENT} =~ ^(gnome|xfce)$ ]] || return 0 ;;
		*) return 0 ;;
	esac

	local packages_dir="${EXTER}/cache/sources/rk3576_packages"
	local configs_dir="${packages_dir}/configs"
	local groups=(common)
	[[ ${DESKTOP_ENVIRONMENT} != xfce ]] || groups+=(common/xfce)
	groups+=("${RELEASE}/common" "${RELEASE}/${DESKTOP_ENVIRONMENT}")
	local group dir expected actual staging package config_dir config_file
	local desktop_packages=()

	# Install all selected groups together so APT resolves their mutual dependencies.
	# Each group is a published package set, with its checksum list beside the debs.
	staging=$(mktemp -d) || exit_with_error "Cannot stage RK3576 packages" "mktemp"
	for group in "${groups[@]}"; do
		dir="${packages_dir}/${group}"
		[[ -f ${dir}/SHA256SUMS ]] ||
			exit_with_error "RK3576 package group missing" "${dir}"
		expected=$(awk '{print $2}' "${dir}/SHA256SUMS" | sort)
		actual=$(find "${dir}" -maxdepth 1 -type f -name '*.deb' -printf '%f\n' | sort)
		[[ ${expected} == "${actual}" ]] ||
			exit_with_error "RK3576 package list mismatch" "${dir}"
		# A desktop may use only common packages; its empty manifest is explicit.
		if [[ -z ${expected} ]]; then
			[[ ${group} == "${RELEASE}/${DESKTOP_ENVIRONMENT}" ]] ||
				exit_with_error "RK3576 common package group empty" "${dir}"
			continue
		fi
		(cd "${dir}" && sha256sum -c SHA256SUMS) >> "${DEST}/${LOG_SUBPATH}/install.log" 2>&1 ||
			exit_with_error "RK3576 package checksum mismatch" "${dir}"
		for package in "${dir}"/*.deb; do
			# The Rocket driver in next uses a different NPU userspace ABI.
			if [[ ${BRANCH} == next && ${package##*/} =~ ^(librknnrt|rk3576-npu-examples)_ ]]; then
				continue
			fi
			cp "${package}" "${staging}/" || exit_with_error "Cannot stage RK3576 package" "${package}"
		done
	done
	dpkg_install_debs_chroot "${staging}" "RK3576 multimedia: ${RELEASE}/${DESKTOP_ENVIRONMENT}"
	for package in "${staging}"/*.deb; do
		rm -f "${SDCARD}/root/${package##*/}"
	done
	rm -rf "${staging}"

	case "${RELEASE}:${DESKTOP_ENVIRONMENT}" in
		resolute:xfce)
			desktop_packages=(
				gstreamer1.0-plugins-extra
				ocl-icd-libopencl1 clinfo libvulkan1 vulkan-tools
			)
			;;
		trixie:gnome|trixie:xfce)
			# Keep Debian's unmodified browser eligible for security updates.
			run_on_sdcard "apt-mark unhold chromium chromium-common chromium-sandbox"
			[[ ${DESKTOP_ENVIRONMENT} != gnome ]] || desktop_packages+=(totem)
			;;
	esac
	if [[ ${RELEASE} != trixie ]]; then
		desktop_packages+=(libgl1-mesa-dri libegl-mesa0 libgbm1)
	fi
	# The camera preview is shared by Debian/Ubuntu and Wayland/X11 desktops.
	desktop_packages+=(
		gstreamer1.0-libav v4l-utils psmisc gstreamer1.0-tools gstreamer1.0-gl
		gstreamer1.0-plugins-base gstreamer1.0-plugins-base-apps gstreamer1.0-plugins-good
		gstreamer1.0-plugins-bad vainfo
	)
	# Debian's GTK plugin is already supplied by its patched package group.
	if [[ ${RELEASE} == resolute ]]; then
		desktop_packages+=(gstreamer1.0-gtk3)
	fi

	if [[ ${#desktop_packages[@]} -gt 0 ]]; then
		run_on_sdcard "DEBIAN_FRONTEND=noninteractive apt-get -y \
			--no-install-recommends --no-remove \
			-o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold \
			install ${desktop_packages[*]}" ||
			exit_with_error "RK3576 multimedia dependencies failed" "Check install.log"
	fi

	# libva uses the DRM render node's driver name for automatic selection.
	local vaapi_dir="${SDCARD}/usr/lib/aarch64-linux-gnu/dri"
	if [[ ${BRANCH} == next && -f ${vaapi_dir}/rockchip_drv_video.so &&
		! -e ${vaapi_dir}/panfrost_drv_video.so && ! -L ${vaapi_dir}/panfrost_drv_video.so ]]; then
		ln -s rockchip_drv_video.so "${vaapi_dir}/panfrost_drv_video.so" ||
			exit_with_error "RK3576 VA-API driver link failed" "${vaapi_dir}"
	fi

	# Apply common files before the distribution and desktop defaults.
	rsync -a --chown=root:root "${configs_dir}/common/" "${SDCARD}/" ||
		exit_with_error "RK3576 common configuration failed" "${configs_dir}/common"
	rsync -a --chown=root:root "${configs_dir}/${RELEASE}/${DESKTOP_ENVIRONMENT}/" "${SDCARD}/" ||
		exit_with_error "RK3576 desktop configuration failed" "${configs_dir}"
	if [[ ${BRANCH} == next && ${DESKTOP_ENVIRONMENT} == gnome ]]; then
		# Keep MPP decoding enabled and skip RGA post-processing in GStreamer and libva clients.
		local desktop_environment_file="${SDCARD}/etc/environment"
		touch "${desktop_environment_file}" &&
			sed -i -E -e '/^[[:space:]]*(GST_MPP_NO_RGA|RKVA_RGA_COPY)[[:space:]]*=/d' \
				-e '$a\' "${desktop_environment_file}" &&
			printf '%s\n' 'GST_MPP_NO_RGA=1' 'RKVA_RGA_COPY=0' >> "${desktop_environment_file}" ||
			exit_with_error "Cannot configure RK3576 playback without RGA" "${desktop_environment_file}"

		# Apply next defaults, then the Debian-specific Wayland output.
		rsync -a --chown=root:root "${configs_dir}/next/gnome/" "${SDCARD}/" ||
			exit_with_error "RK3576 next Wayland configuration failed" "${configs_dir}/next/gnome"
		if [[ ${RELEASE} == trixie ]]; then
			rsync -a --chown=root:root "${configs_dir}/next/trixie/gnome/" "${SDCARD}/" ||
				exit_with_error "RK3576 Debian next configuration failed" "${configs_dir}/next/trixie/gnome"
		fi
		rm -f "${SDCARD}/etc/mpv/scripts/rk3576-rga-wayland.lua"
	elif [[ ${BRANCH} == next && ${DESKTOP_ENVIRONMENT} == xfce ]]; then
		# Let the VA-API driver select RGA for formats that need it.
		sed -i -E 's/^([[:blank:]]*)export RKVA_RGA_COPY=1$/\1unset RKVA_RGA_COPY/' \
			"${SDCARD}"/etc/chromium.d/90-rk3576* ||
			exit_with_error "Cannot configure RK3576 XFCE Chromium" "${RELEASE}"
	fi

	for config_dir in /etc/xdg /etc/skel/.config "/home/${OPI_USERNAME}/.config"; do
		mkdir -p "${SDCARD}${config_dir}"
		chroot "${SDCARD}" env XDG_CONFIG_HOME="${config_dir}" xdg-mime default chromium.desktop \
			text/html application/xhtml+xml x-scheme-handler/http x-scheme-handler/https ||
			exit_with_error "Failed to set default browser" "${config_dir}"
		chroot "${SDCARD}" env XDG_CONFIG_HOME="${config_dir}" xdg-mime default mpv.desktop \
			video/mp4 video/webm video/x-matroska ||
			exit_with_error "Failed to set default video player" "${config_dir}"
		if [[ ${DESKTOP_ENVIRONMENT} == xfce ]]; then
			mkdir -p "${SDCARD}${config_dir}/xfce4"
			touch "${SDCARD}${config_dir}/xfce4/helpers.rc"
			sed -i '/^WebBrowser=/d' "${SDCARD}${config_dir}/xfce4/helpers.rc"
			echo 'WebBrowser=chromium' >> "${SDCARD}${config_dir}/xfce4/helpers.rc"
			# Keep skeleton and user preferences consistent with the XPresent default.
			config_file="${SDCARD}${config_dir}/xfce4/xfconf/xfce-perchannel-xml/xfwm4.xml"
			if [[ -f ${config_file} ]]; then
				sed -i \
					-e '/name="vblank_mode"/s/value="[^"]*"/value="xpresent"/' \
					-e '/name="unredirect_overlays"/s/value="[^"]*"/value="false"/' \
					-e '/name="use_compositing"/s/value="[^"]*"/value="true"/' \
					"${config_file}"
			fi
		fi
	done
	run_on_sdcard "chown '${OPI_USERNAME}:${OPI_USERNAME}' \
		'/home/${OPI_USERNAME}/.config' '/home/${OPI_USERNAME}/.config/mimeapps.list' && \
		usermod -aG video,render '${OPI_USERNAME}' && \
		update-alternatives --set x-www-browser /usr/bin/chromium && \
		update-alternatives --set gnome-www-browser /usr/bin/chromium && \
		ldconfig && update-desktop-database /usr/share/applications" ||
		exit_with_error "RK3576 desktop defaults failed" "Check install.log"
	if [[ ${DESKTOP_ENVIRONMENT} == xfce ]]; then
		run_on_sdcard "chown '${OPI_USERNAME}:${OPI_USERNAME}' \
			'/home/${OPI_USERNAME}/.config/xfce4' '/home/${OPI_USERNAME}/.config/xfce4/helpers.rc'"
	fi
	if [[ ${DESKTOP_ENVIRONMENT} == gnome ]]; then
		run_on_sdcard "if id gdm >/dev/null 2>&1; then
			usermod -aG render gdm
		fi"
	fi
	display_alert "Enabled RK3576 multimedia" "${RELEASE} ${DESKTOP_ENVIRONMENT}" "info"
}

rk3576_server_multimedia_tweaks()
{
	local packages_dir="${EXTER}/cache/sources/rk3576_packages"
	local packages=(
		common/camera-engine-rkaiq-rk3576
		common/librockchip-mpp1 common/librga2
	)
	local image_type=minimal
	local library item dir package staging
	local candidates=()
	local mesa_packages=()
	if [[ ${SELECTED_CONFIGURATION} == cli_standard ]]; then
		image_type=server
		packages+=(common/rockchip-vaapi "${RELEASE}/common/ffmpeg" "${RELEASE}/common/gstreamer1.0-rockchip1")
		[[ ${BRANCH} != legacy ]] || packages+=(common/librknnrt)
		# Keep each distribution's FFmpeg libraries together; reuse the desktop debs.
		for library in libavcodec libavdevice libavfilter libavformat libavutil libswresample libswscale; do
			packages+=("${RELEASE}/common/${library}[0-9]*")
		done
		[[ ${RELEASE} != trixie ]] || packages+=("${RELEASE}/common/libpostproc[0-9]*")
	fi

	staging=$(mktemp -d) || exit_with_error "Cannot stage RK3576 server packages"
	for item in "${packages[@]}"; do
		dir="${packages_dir}/${item%/*}"
		candidates=("${dir}"/${item##*/}_*_arm64.deb)
		[[ ${#candidates[@]} == 1 && -f ${candidates[0]} ]] ||
			exit_with_error "Expected one RK3576 server package" "${item}"
		package=${candidates[0]##*/}
		(cd "${dir}" && awk -v package="${package}" '$2 == package' SHA256SUMS | sha256sum -c -) \
			>> "${DEST}/${LOG_SUBPATH}/install.log" 2>&1 ||
			exit_with_error "RK3576 server package checksum mismatch" "${package}"
		cp "${candidates[0]}" "${staging}/" ||
			exit_with_error "Cannot stage RK3576 server package" "${package}"
	done
	dpkg_install_debs_chroot "${staging}" "RK3576 multimedia: ${RELEASE}/${image_type}"
	for package in "${staging}"/*.deb; do
		rm -f "${SDCARD}/root/${package##*/}"
	done
	rm -rf "${staging}"
	[[ ${SELECTED_CONFIGURATION} == cli_standard ]] || return 0

	# Keep legacy's server dependencies; next also needs the Mesa runtime.
	if [[ ${BRANCH} == next ]]; then
		mesa_packages=(libgl1-mesa-dri libegl-mesa0 libgbm1)
	fi
	run_on_sdcard "DEBIAN_FRONTEND=noninteractive apt-get -y \
		--no-install-recommends --no-remove \
		-o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold \
		install ${mesa_packages[*]} \
		v4l-utils psmisc gstreamer1.0-tools gstreamer1.0-libav \
		gstreamer1.0-plugins-base gstreamer1.0-plugins-good gstreamer1.0-plugins-bad" ||
		exit_with_error "RK3576 server multimedia dependencies failed" "Check install.log"
	run_on_sdcard "usermod -aG video,render '${OPI_USERNAME}' && ldconfig" ||
		exit_with_error "RK3576 server device permissions failed" "Check install.log"
	display_alert "Enabled RK3576 multimedia" "${RELEASE} server" "info"
}
