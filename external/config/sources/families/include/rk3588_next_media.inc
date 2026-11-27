rk3588_install_next_debs() (
	set -e
	local packages_dir=$1 profile=$2 manifest=gnome.SHA256SUMS
	local checksum deb staging

	staging=$(mktemp -d) || exit_with_error "Cannot stage RK3588 multimedia packages" "mktemp"
	trap 'rm -rf -- "$staging"' EXIT
	while read -r checksum deb || [[ -n $checksum || -n $deb ]]; do
		deb=${deb#\*}
		[[ $checksum =~ ^[[:xdigit:]]{64}$ && $deb == *.deb && $deb != /* && /$deb/ != */../* ]] ||
			exit_with_error "Invalid RK3588 multimedia manifest entry" "$deb"
		if [[ $profile == server ]]; then
			# Use the patched runtimes for headless recording, streaming and inference.
			case $deb in
				ffmpeg/development/*) continue ;;
				ffmpeg/*|mesa/*|vaapi-v4l2-bridge/*) ;;
				gst-libav/*|gst-plugins-bad1.0/*|gst-plugins-base1.0/*|gstreamer-jpeg/*) ;;
				camera/libcamera/libcamera[0-9]*|camera/libcamera/libcamera-ipa_*|\
				camera/libcamera/libcamera-v4l2_*|camera/libcamera/gstreamer1.0-libcamera_*) ;;
				*) continue ;;
			esac
		fi
		[[ ! -e $staging/${deb##*/} ]] || exit_with_error "Duplicate RK3588 multimedia package file" "$deb"
		cp -- "$packages_dir/$deb" "$staging/" || exit_with_error "Cannot stage RK3588 multimedia package" "$deb"
		printf '%s  %s\n' "$checksum" "${deb##*/}" >> "$staging/SHA256SUMS" || return 1
	done < "$packages_dir/$manifest"
	(cd -- "$staging" && sha256sum --strict --check SHA256SUMS) \
		>> "$DEST/$LOG_SUBPATH/install.log" 2>&1 ||
		exit_with_error "Cannot verify RK3588 multimedia packages" "$packages_dir/$manifest"
	dpkg_install_debs_chroot "$staging" "RK3588 multimedia: $RELEASE/$profile"
)

rk3588_install_next_media() {
	local packages_dir=$1 profile=$2
	local teflon=mesa-teflon-delegate
	[[ $RELEASE != trixie ]] || teflon+=/trixie-backports

	rk3588_install_next_debs "$packages_dir" "$profile" || return 1
	chroot "$SDCARD" /usr/bin/env DEBIAN_FRONTEND=noninteractive apt-get -y -qq --no-install-recommends --no-remove install \
		gstreamer1.0-tools vainfo "$teflon" >> "$DEST/$LOG_SUBPATH/install.log" 2>&1
}

rk3588_install_trixie_chromium_config() {
	local chromium_conf="$SDCARD/etc/chromium.d"

	install -d "$chromium_conf" || return 1
	# The generic desktop browser profile includes --no-sandbox.
	if [[ -L $chromium_conf/chromium.conf &&
		$(readlink "$chromium_conf/chromium.conf") == /etc/orangepi/chromium.conf ]]; then
		rm -- "$chromium_conf/chromium.conf" || return 1
	fi

	cat <<-'EOF' > "$chromium_conf/zz-orangepi-rk3588" || return 1
	# Use the Debian Chromium launcher to select the RK3588 VA-API driver.
	if [ -n "${WAYLAND_DISPLAY:-}" ]; then
	    export LIBVA_DRIVER_NAME=v4l2stateless
	    export V4L2SL_CHROMIUM=1
	    CHROMIUM_FLAGS="${CHROMIUM_FLAGS:-} --ozone-platform=wayland --use-gl=angle --use-angle=gles --enable-features=AcceleratedVideoDecodeLinuxGL,VaapiIgnoreDriverChecks"
	fi
	EOF
	chmod 644 "$chromium_conf/zz-orangepi-rk3588"
}

rk3588_install_gnome_packages() (
	set -e
	local packages_dir=$1
	local -a packages

	case $RELEASE in
		resolute) packages=(gnome-snapshot kodi libspa-0.2-libcamera) ;;
		trixie) packages=(chromium chromium-sandbox kodi wireplumber) ;;
	esac
	chroot "$SDCARD" /usr/bin/env DEBIAN_FRONTEND=noninteractive apt-get -y -qq --no-install-recommends install \
		"${packages[@]}" >> "$DEST/$LOG_SUBPATH/install.log" 2>&1

	case $RELEASE in
		resolute)
			"$SDCARD/usr/libexec/rk3588-firefox/install-seed" "$SDCARD" "$packages_dir" \
				>> "$DEST/$LOG_SUBPATH/install.log" 2>&1
			;;
		trixie)
			install -d "$SDCARD/etc/environment.d"
			printf 'LIBVA_DRIVER_NAME=v4l2stateless\n' > "$SDCARD/etc/environment.d/65-rk3588-vaapi.conf"
			rk3588_install_trixie_chromium_config
			;;
	esac
)
