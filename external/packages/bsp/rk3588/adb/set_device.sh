#!/bin/bash
set -eu

role=${1:-device}
case $role in
	device|host) ;;
	*) printf 'Usage: %s [device|host]\n' "$0" >&2; exit 2 ;;
esac

if [[ $EUID != 0 ]]; then
	exec sudo -- "$0" "$@"
fi

controller=fc000000.usb
role_file="/sys/class/usb_role/$controller-role-switch/role"
if [[ ! -w $role_file ]]; then
	role_file="/sys/kernel/debug/usb/$controller/mode"
fi
if [[ ! -w $role_file ]]; then
	printf 'No writable USB role interface for %s.\n' "$controller" >&2
	exit 1
fi

if [[ $role == host ]]; then
	systemctl stop usbdevice.service
elif grep -qsx 'BOARD=orangepicm5' /etc/orangepi-release; then
	printf 'The CM5 carrier shares VBUS between USB ports. Use a USB data cable with VBUS disconnected.\n' >&2
fi

printf '%s\n' "$role" > "$role_file"
for ((attempt = 0; attempt < 50; attempt++)); do
	if [[ $role == device && -e /sys/class/udc/$controller ]]; then
		exec systemctl restart usbdevice.service
	fi
	if [[ $role == host && $(<"$role_file") == host ]]; then
		exit 0
	fi
	sleep 0.1
done
printf '%s did not switch to the USB %s role.\n' "$controller" "$role" >&2
exit 1
