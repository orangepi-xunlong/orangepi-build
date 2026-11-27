#!/bin/bash

source /etc/os-release

DEV=$(v4l2-ctl --list-devices | awk '/hdmirx/{getline; gsub(/[ \t]/,""); print; exit}')

if [[ -z $DEV ]] || ! TIMINGS=$(v4l2-ctl -d "$DEV" --query-dv-timings 2>/dev/null); then
	echo "No HDMI input signal, exit."
	exit 0
fi

start_audio_preview() {
	pw-loopback --channels=2 --channel-map='[ FL, FR ]' \
		--capture=alsa_input.platform-hdmi-receiver-sound.stereo-fallback &
	audio_pid=$!
	trap 'kill "$audio_pid" 2>/dev/null; wait "$audio_pid" 2>/dev/null' EXIT
}

use_desktop_wayland_session() {
	[[ -n ${WAYLAND_DISPLAY:-} && -n ${XDG_RUNTIME_DIR:-} ]] && return 0
	local session desktop_user socket
	local -a launcher

	session=$(loginctl show-seat seat0 -p ActiveSession --value)
	[[ -n $session && $(loginctl show-session "$session" -p Type --value) == wayland &&
		$(loginctl show-session "$session" -p Class --value) == user ]] || return 1

	desktop_user=$(loginctl show-session "$session" -p Name --value)
	if [[ $(id -un) != "$desktop_user" ]]; then
		launcher=(sudo -u "$desktop_user" --)
		(( EUID != 0 )) || launcher=(runuser -u "$desktop_user" --)
		exec "${launcher[@]}" env -u WAYLAND_DISPLAY -u XDG_RUNTIME_DIR "$0"
	fi

	XDG_RUNTIME_DIR=$(loginctl show-user "$desktop_user" -p RuntimePath --value)
	for socket in "$XDG_RUNTIME_DIR"/wayland-*; do
		if [[ -S $socket ]]; then
			export XDG_RUNTIME_DIR WAYLAND_DISPLAY=${socket##*/}
			return 0
		fi
	done
	return 1
}

nv24=no
if LC_ALL=C v4l2-ctl -d "$DEV" --get-fmt-video 2>/dev/null | grep -q "Pixel Format.*'NV24'"; then
	nv24=yes
fi

if [[ $ID == debian || $ID == ubuntu ]] && use_desktop_wayland_session; then
	sink=waylandsink
	gst-inspect-1.0 "$sink" >/dev/null 2>&1 || sink=glimagesink
	receiver=$(readlink -f "/sys/class/video4linux/${DEV##*/}/device")
	target=v4l2_input.platform-${receiver##*/}
	preview_size='width=(int)[1,1920],height=(int)[1,1080]'
	preview_caps="video/x-raw,$preview_size"
	pipewire_preview=no
	if [[ $nv24 == yes ]]; then
		# The GPU path exposes scaled BGRx and can export it as a linear DMA-BUF.
		if pw-cli enum-params "$target" EnumFormat 2>/dev/null | grep -q 'VideoFormat:BGRx'; then
			pipewire_preview=yes
			preview_caps="video/x-raw(memory:DMABuf),format=DMA_DRM,drm-format=XR24,$preview_size;video/x-raw,format=BGRx,$preview_size"
		fi
	elif pw-cli info "$target" 2>/dev/null | grep -q 'api.v4l2.preview-scaler'; then
		pipewire_preview=yes
	fi
	if [[ $pipewire_preview == yes ]] && gst-inspect-1.0 pipewiresrc >/dev/null 2>&1; then
		echo "$TIMINGS"
		start_audio_preview
		GST_GL_WINDOW=wayland GST_GL_PLATFORM=egl gst-launch-1.0 \
			pipewiresrc target-object="$target" ! "$preview_caps" ! "$sink" sync=false
		exit $?
	fi

	if [[ $nv24 == yes ]]; then
		# Keep PipeWire capture and scale in software if it offers only native NV24.
		echo "$TIMINGS"
		start_audio_preview
		GST_GL_WINDOW=wayland GST_GL_PLATFORM=egl gst-launch-1.0 \
			pipewiresrc target-object="$target" max-buffers=4 \
			! 'video/x-raw,format=NV24' \
			! queue max-size-buffers=2 max-size-bytes=0 max-size-time=0 leaky=downstream \
			! videoscale method=nearest-neighbour n-threads=2 \
			! 'video/x-raw,width=(int)[1,1920],height=(int)[1,1080]' \
			! videoconvert n-threads=2 \
			! 'video/x-raw,format=BGRx' ! "$sink" sync=false
		exit $?
	fi
fi

echo "$TIMINGS"
export GST_GL_WINDOW=x11
export GST_GL_PLATFORM=egl
export XDG_RUNTIME_DIR=/run/user/1000

if [[ -z ${DISPLAY:-} || ! -r ${XAUTHORITY:-} ]]; then
	: "${DISPLAY:=:0}"
	XAUTHORITY=$(ls /run/user/"$(id -u)"/.mutter-Xwaylandauth.* 2>/dev/null | head -1)
	export DISPLAY XAUTHORITY
fi

case "$ID" in
    ubuntu)
        MODE=$(cat /sys/class/drm/card*-HDMI-A-*/modes 2>/dev/null | head -1)
        : "${MODE:=1920x1080}"
        start_audio_preview

        gst-launch-1.0 v4l2src device="$DEV" io-mode=4 \
            ! glupload ! glcolorconvert ! glimagesink sync=false \
            render-rectangle="<0,0,${MODE%x*},${MODE#*x}>"
        ;;
    debian)
        gst-launch-1.0 \
            v4l2src device="$DEV" io-mode=4 \
            ! videoconvert \
            ! ximagesink sync=false \
            pulsesrc device=alsa_input.platform-hdmi-receiver-sound.stereo-fallback \
            ! audioconvert ! audioresample ! pulsesink sync=false async=false
        ;;
    *)
        exit 1
        ;;
esac
