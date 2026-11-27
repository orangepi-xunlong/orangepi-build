#!/usr/bin/env bash
set -eu

root=${1:?Usage: install.sh ROOTFS ARCH BOARD}
arch=${2:?Missing architecture}
board=${3:?Missing board}
assets=$(cd -- "$(dirname -- "$0")" && pwd)
bsp="$assets/../.."
# Reuse RK3576's UDC arrival handling for the DWC3 driver.
udc="$bsp/rk3576"

rsync -a "$assets/rootfs/" "$root/"
install -Dm755 "$bsp/adb/adbd-$arch" "$root/usr/bin/adbd"
install -Dm644 "$udc/etc/usbdevice.d/rk3576.sh" "$root/etc/usbdevice.d/rk3588.sh"
install -Dm644 "$udc/usr/lib/udev/rules.d/62-usbdevice-udc.rules" \
	"$root/usr/lib/udev/rules.d/62-usbdevice-udc.rules"
install -Dm644 "$udc/usr/lib/systemd/system/usbdevice-udc.service" \
	"$root/usr/lib/systemd/system/usbdevice-udc.service"

for unit in usbdevice.service usbdevice-udc.service; do
	install -Dm644 "$assets/adbd-order.conf" \
		"$root/usr/lib/systemd/system/$unit.d/adbd-order.conf"
done

install -d "$root/etc/systemd/system/sysinit.target.wants"
ln -sfn /usr/lib/systemd/system/orangepi-adbd.service \
	"$root/etc/systemd/system/sysinit.target.wants/orangepi-adbd.service"

case $board in
	orangepi5|orangepi5b|orangepi5plus|orangepicm5-tablet)
		ln -sfn /usr/lib/systemd/system/usbdevice.service \
			"$root/etc/systemd/system/sysinit.target.wants/usbdevice.service"
		;;
	*)
		install -Dm755 "$assets/set_device.sh" "$root/usr/local/bin/set_device.sh"
		;;
esac
