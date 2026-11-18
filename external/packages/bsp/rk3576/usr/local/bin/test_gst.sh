#!/bin/sh
set -eu

fail()
{
    echo "$*" >&2
    exit 1
}

[ "$#" -le 1 ] || fail "Usage: test_gst.sh [VIDEO_FILE]"
video=${1:-/usr/local/test.mp4}
[ -f "$video" ] || fail "Video file not found: $video"
video=$(realpath -- "$video")

# From SSH or a serial console, use the active local desktop.
desktop=${XDG_CURRENT_DESKTOP:-${XDG_SESSION_DESKTOP:-}}
set -- env
if [ -n "${SSH_CONNECTION:-}" ] || [ "${XDG_SESSION_TYPE:-}" = tty ] ||
    { [ -z "${WAYLAND_DISPLAY:-}" ] && [ -z "${DISPLAY:-}" ]; }; then
    session=$(loginctl show-seat seat0 -p ActiveSession --value)
    [ -n "$session" ] || fail "Log in to the board's desktop first."
    session_type=$(loginctl show-session "$session" -p Type --value)
    desktop=$(loginctl show-session "$session" -p Desktop --value)
    case "$session_type" in
        wayland|x11) ;;
        *) fail "Log in to the board's desktop first." ;;
    esac
    desktop_uid=$(loginctl show-session "$session" -p User --value)
    if [ "$(id -u)" != "$desktop_uid" ]; then
        [ "$(id -u)" = 0 ] || fail "Run as the logged-in desktop user or root."
        desktop_user=$(loginctl show-session "$session" -p Name --value)
        set -- runuser -u "$desktop_user" -- "$@"
    fi
    runtime=/run/user/$desktop_uid
    set -- "$@" XDG_RUNTIME_DIR="$runtime" DBUS_SESSION_BUS_ADDRESS="unix:path=$runtime/bus"
    desktop_env=$("$@" systemctl --user show-environment) || fail "Cannot read the desktop environment."
    unset DISPLAY WAYLAND_DISPLAY XAUTHORITY
    while IFS= read -r setting; do
        case "$setting" in
            DISPLAY=*|WAYLAND_DISPLAY=*|XAUTHORITY=*|GST_GL_PLATFORM=*|GST_MPP_NO_RGA=*)
                export "$setting" ;;
        esac
    done <<EOF
$desktop_env
EOF
    if [ "$session_type" = wayland ]; then
        export WAYLAND_DISPLAY=${WAYLAND_DISPLAY:-wayland-0}
    else
        unset WAYLAND_DISPLAY
        export DISPLAY=${DISPLAY:-$(loginctl show-session "$session" -p Display --value)}
    fi
fi

if [ -n "${WAYLAND_DISPLAY:-}" ]; then
    sink=waylandsink
elif [ -n "${DISPLAY:-}" ]; then
    export GST_GL_PLATFORM=${GST_GL_PLATFORM:-egl}
    sink=glimagesink
    case ":$desktop:" in
        *:[Xx][Ff][Cc][Ee]:*)
            # MPP outputs linear NV12 for 8-bit 4:2:0 video.
            pixel_format=$(ffprobe -v error -select_streams V -show_entries stream=pix_fmt \
                -of default=noprint_wrappers=1:nokey=1 -- "$video" 2>/dev/null) || pixel_format=
            case "$pixel_format" in
                yuv420p|yuvj420p|nv12)
                    set -- "$@" GST_GL_PLATFORM=egl GST_GL_API=gles2 GST_MPP_NO_RGA=1
                    sink=glimagesinkelement
                    ;;
            esac
            ;;
    esac
else
    fail "Cannot find the board's display."
fi

set -- "$@" gst-launch-1.0 filesrc location="$video" ! parsebin ! \
    mppvideodec fbc=false ! queue max-size-buffers=4 max-size-bytes=0 max-size-time=0 !
if [ "$sink" = glimagesinkelement ]; then
    set -- "$@" glupload ! 'video/x-raw(memory:GLMemory),format=RGBA,texture-target=external-oes' !
fi
exec "$@" "$sink" sync=true
