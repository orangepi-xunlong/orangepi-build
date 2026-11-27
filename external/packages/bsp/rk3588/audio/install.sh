#!/usr/bin/env bash
set -eu

root=${1:?target rootfs required}
board=${2:?board required}
branch=${3:?kernel branch required}
native_desktop=${4:?native desktop selection required}
audio=$(cd "$(dirname "$0")" && pwd)

hdmi0="HDMI Audio"
hdmi1="HDMI Audio"
dp0="DisplayPort Audio"
analog="Analog Audio"
case $board in
	orangepi5plus|orangepi5max|orangepi900|orangepiaimax)
		hdmi0="HDMI0 Audio"
		hdmi1="HDMI1 Audio"
		;;
esac
case $board in
	orangepi5plus|orangepi5max|orangepi5ultra)
		# The mainline DT calls the ES8388 card on these boards "Analog".
		analog="ES8388 Audio"
		;;
esac
if [[ $branch/$board == next/orangepi5pro ]]; then
	dp0="HDMI 2.0 Audio"
fi

rules="$root/etc/udev/rules.d/90-naming-audios.rules"
install -Dm644 "$audio/udev/90-naming-audios.rules.in" "$rules"
sed -i -e "s/@HDMI0@/$hdmi0/g" -e "s/@HDMI1@/$hdmi1/g" \
	-e "s/@DP0@/$dp0/g" -e "s/@ANALOG@/$analog/g" "$rules"

# A reused rootfs may still contain the previous BSP's WirePlumber override.
old_policy="$root/etc/wireplumber/wireplumber.conf.d/60-hdmi-default-output.conf"
if [[ -f $old_policy ]] && [[ $(sha256sum < "$old_policy") == 9a1786a46fdb63f9b2a3172d266116018406eb2a83b6891a88015bb6fe3759ab* ]]; then
	rm -- "$old_policy"
fi

profiles="$root/usr/share/alsa/ucm2/conf.d"
hdmi_cards=()
case $branch/$board in
	next/orangepi5|next/orangepi5b|next/orangepi5pro|next/orangepicm5|next/orangepicm5-tablet)
		hdmi_cards=(hdmi0)
		;;
	next/orangepi5max|next/orangepi5plus)
		hdmi_cards=(hdmi0 hdmi1)
		;;
	next/orangepi5ultra)
		hdmi_cards=(hdmi1)
		;;
esac
for card in "${hdmi_cards[@]}"; do
	install -Dm644 "$audio/ucm2/hdmi/hdmi.conf" "$profiles/$card/$card.conf"
	install -m644 "$audio/ucm2/hdmi/HiFi.conf" "$profiles/$card/"
done

case $branch/$board in
	next/orangepi5|next/orangepi5plus|next/orangepi5pro|next/orangepicm5-tablet)
		install -d "$profiles/rockchip-dp0"
		install -m644 "$audio/ucm2/rockchip-dp0/"*.conf "$profiles/rockchip-dp0/"
		;;
esac

case $branch/$board in
	legacy/orangepi5plus|legacy/orangepi5max|legacy/orangepi5ultra|legacy/orangepi900|legacy/orangepiaimax)
		# These files previously came from the orangepi5plus rootfs overlay.
		ucm="$root/usr/share/alsa/ucm2/rockchip-hdmi1"
		install -d "$ucm"
		install -m644 "$audio/ucm2/rockchip-hdmi1/"*.conf "$ucm/"
		if [[ -x $root/usr/bin/pulseaudio && ! -x $root/usr/bin/pipewire-pulse ]]; then
			install -Dm644 "$audio/pulseaudio/default.pa" "$root/etc/pulse/default.pa"
		fi
		;;
esac

case $branch/$board in
	legacy/orangepi900)
		install -Dm755 "$audio/../usr/local/bin/tinymix" "$root/usr/local/bin/tinymix"
		install -Dm644 "$audio/../usr/lib/libtinyalsa.so" "$root/usr/lib/aarch64-linux-gnu/libtinyalsa.so"
		install -Dm755 "$audio/boards/orangepi900/orangepi_audio.sh" "$root/usr/bin/orangepi_audio.sh"
		install -Dm644 "$audio/boards/orangepi900/84-audio-orangepi.rules" "$root/etc/udev/rules.d/84-audio-orangepi.rules"
		;;
	next/orangepi5|next/orangepi5b|next/orangepi5pro|next/orangepi5plus|next/orangepi5max|next/orangepi5ultra|next/orangepicm5-tablet)
		install -Dm644 "$audio/alsa/es8388-init.conf" \
			"$root/usr/share/alsa/init/postinit/50-$board.conf"
		if [[ $board == orangepi5plus || $board == orangepicm5-tablet ]]; then
			install -Dm644 "$audio/alsa/es8388-speaker.conf" \
				"$root/usr/share/alsa/init/postinit/49-$board-speaker.conf"
		fi
		if [[ $native_desktop == yes ]]; then
			install -Dm644 "$audio/wireplumber/60-opi5-capture-volume.conf" \
				"$root/etc/wireplumber/wireplumber.conf.d/60-opi5-capture-volume.conf"
			install -Dm644 "$audio/wireplumber/opi5-capture-volume.lua" \
				"$root/usr/share/wireplumber/scripts/device/opi5-capture-volume.lua"
		fi
		unit=orangepi-opi5-mic-switch.service
		install -Dm755 "$audio/alsa/opi5-mic-switch" "$root/usr/lib/orangepi/opi5-mic-switch"
		install -Dm644 "$audio/alsa/$unit" "$root/usr/lib/systemd/system/$unit"
		install -d "$root/etc/systemd/system/multi-user.target.wants"
		ln -sfn "/usr/lib/systemd/system/$unit" "$root/etc/systemd/system/multi-user.target.wants/$unit"
		;;
esac
