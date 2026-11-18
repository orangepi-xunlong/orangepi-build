#!/bin/bash
set -e

if [[ $EUID -ne 0 ]]; then
	exec sudo -- bash "$0" "$@"
fi

installer=$(mktemp /tmp/bt-panel-install.XXXXXX)
trap 'rm -f "$installer"' EXIT
url=https://download.bt.cn/install/install_panel.sh

if command -v curl >/dev/null 2>&1; then
	curl --fail --location --silent --show-error --connect-timeout 10 \
		--max-time 120 --retry 2 --output "$installer" "$url"
else
	wget --timeout=30 --tries=3 -O "$installer" "$url"
fi

bash -n "$installer"
bash "$installer" "$@"
