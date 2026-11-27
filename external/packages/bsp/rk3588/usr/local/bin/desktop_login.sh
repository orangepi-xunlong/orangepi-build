#!/bin/bash

configure_gdm_autologin() (
	set -e
	local config=$1
	shift
	local enabled=true user=${1:-${SUDO_USER:-${USER:-}}}
	local temp_file

	if [[ $EUID -ne 0 ]]; then
		exec sudo -- "$0" "$@"
	fi

	if [[ $# -gt 1 ]]; then
		echo "Usage: desktop_login.sh [username|-d]" >&2
		return 2
	elif [[ $user == -d ]]; then
		enabled=false
		user=
	elif [[ ! $user =~ ^[A-Za-z_][A-Za-z0-9_.-]*$ ]] ||
		! getent passwd "$user" | awk -F: '$3 >= 1000 && $3 != 65534 { found = 1 } END { exit !found }'; then
		echo "Choose an existing desktop account: desktop_login.sh username" >&2
		return 1
	fi

	temp_file=$(mktemp "${config}.XXXXXX")
	trap 'rm -f -- "$temp_file"' EXIT
	awk -v enabled="$enabled" -v username="$user" '
		function write_autologin() {
			print "AutomaticLoginEnable=" enabled
			if (enabled == "true")
				print "AutomaticLogin=" username
		}
		/^[[:space:]]*\[/ {
			in_daemon = ($0 ~ /^[[:space:]]*\[daemon\][[:space:]]*$/)
			if (in_daemon && !seen_daemon++) {
				print
				write_autologin()
				next
			}
		}
		in_daemon && /^[[:space:]]*#?[[:space:]]*AutomaticLogin(Enable)?[[:space:]]*=/ { next }
		{ print }
		END {
			if (!seen_daemon) {
				print "[daemon]"
				write_autologin()
			}
		}
	' "$config" > "$temp_file"
	chmod --reference="$config" "$temp_file"
	mv -fT -- "$temp_file" "$config"
	echo "Desktop autologin updated. Reboot to apply."
)

display_manager=$(readlink /etc/systemd/system/display-manager.service)
if [[ $display_manager =~ (^|/)gdm3?\.service$ ]]; then
	gdm_config=/etc/gdm3/custom.conf
	[[ -f $gdm_config ]] || gdm_config=/etc/gdm3/daemon.conf
	configure_gdm_autologin "$gdm_config" "$@"
	exit $?
fi
if [[ ${1:-} == -d ]]; then
	exec sudo sed -i 's/^autologin-user=.*/#&/' /etc/lightdm/lightdm.conf.d/22-orangepi-autologin.conf
fi

if [[ -z $1 ]]; then
        user=root
else
        user=$1
fi

sudo sed -i '/autologin-user=/d' /etc/lightdm/lightdm.conf.d/22-orangepi-autologin.conf
sudo echo autologin-user=${user} >> /etc/lightdm/lightdm.conf.d/22-orangepi-autologin.conf
sudo sed -i 's/root/anything/' /etc/pam.d/lightdm-autologin
