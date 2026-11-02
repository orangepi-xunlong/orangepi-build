#!/bin/bash

source /etc/orangepi-release

rootpart=$(findmnt -n -o SOURCE /)
rootdevice=$(lsblk -n -o PKNAME $rootpart | head -1)
[[ -z $rootdevice ]] && rootdevice=$(echo $rootpart | sed -e "s/^\/dev\///" | sed "s/p.*//")
rootdevicepath="/dev/$rootdevice"

uboot_image=/usr/lib/linux-u-boot-current-orangepiaifly_${VERSION}_arm64/boot_image.bin
uboot_env=/usr/lib/linux-u-boot-current-orangepiaifly_${VERSION}_arm64/bootenv.bin
kernel_image=/boot/uImage

sudo dd if=${uboot_image}  of=${rootdevicepath} bs=1M count=1 conv=fsync
sudo dd if=${uboot_env}  of=${rootdevicepath} bs=1M seek=1 conv=fsync
sudo dd if=${kernel_image} of=${rootdevicepath} bs=1M seek=2 conv=fsync

sync
