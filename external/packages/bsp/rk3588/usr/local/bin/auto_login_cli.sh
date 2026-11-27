#!/bin/bash

configure_serial_autologin() (
	set -e
	local user=${1:-root} temp_file
	local dropin=/etc/systemd/system/serial-getty@.service.d/override.conf

	if [[ $EUID -ne 0 ]]; then
		exec sudo -- "$0" "$@"
	fi

	if [[ $# -gt 1 ]] || [[ $user != -d && ! $user =~ ^[A-Za-z_][A-Za-z0-9_.-]*$ ]]; then
		echo "Usage: auto_login_cli.sh [username|-d]" >&2
		return 2
	fi
	if [[ $user != -d ]] && ! getent -s files passwd "$user" >/dev/null; then
		echo "Unknown local account: $user" >&2
		return 1
	fi

	install -d "${dropin%/*}"
	if [[ $user == -d ]]; then
		# Mask the BSP drop-in while keeping the serial getty enabled.
		ln -sfnT /dev/null "$dropin"
	else
		temp_file=$(mktemp "${dropin}.XXXXXX")
		trap 'rm -f -- "$temp_file"' EXIT
		printf '[Service]\nSetCredential=agetty.autologin:%s\n' "$user" > "$temp_file"
		chmod 644 "$temp_file"
		mv -fT -- "$temp_file" "$dropin"
	fi
	systemctl daemon-reload
)

if grep -Fqx -e 'ImportCredential=agetty.autologin' -e 'SetCredential=agetty.autologin:root' \
	/usr/lib/systemd/system/serial-getty@.service.d/override.conf 2>/dev/null; then
	configure_serial_autologin "$@"
	exit $?
fi

if [[ -z $1 ]]; then
	user=root
else
	user=$1
fi

[[ -d /lib/systemd/system/getty@.service.d/ ]] && rm /lib/systemd/system/getty@.service.d/ -rf
[[ -f /lib/systemd/system/serial-getty@.service.d/override.conf ]] && rm /lib/systemd/system/serial-getty@.service.d/override.conf -f
[[ -d /etc/systemd/system/getty@.service.d/ ]] && rm /etc/systemd/system/getty@.service.d/ -rf
[[ -f /etc/systemd/system/serial-getty@.service.d/override.conf ]] && rm /etc/systemd/system/serial-getty@.service.d/override.conf -f

if [[ $1 == "-d" ]]; then
	exit
fi

mkdir -p /etc/systemd/system/getty@.service.d/
mkdir -p /etc/systemd/system/serial-getty@.service.d/
cat <<-EOF >  \
/etc/systemd/system/serial-getty@.service.d/override.conf
[Service]
ExecStartPre=/bin/sh -c 'exec /bin/sleep 10'
ExecStart=
ExecStart=-/sbin/agetty --noissue --autologin ${user} %I \$TERM
Type=idle
EOF
cp /etc/systemd/system/serial-getty@.service.d/override.conf  \
/etc/systemd/system/getty@.service.d/override.conf
