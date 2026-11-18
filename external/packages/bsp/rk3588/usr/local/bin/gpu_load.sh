#!/bin/bash

# The GPU address differs between Rockchip SoCs and driver configurations.
gpu_load_file=
for path in /sys/class/devfreq/*gpu*/load; do
	[[ -r $path ]] || continue
	gpu_load_file=$path
	break
done

if [[ -z $gpu_load_file ]]; then
	echo 'GPU devfreq load counter not found.' >&2
	exit 1
fi

while IFS=@ read -r gpu_load gpu_frequency < "$gpu_load_file"; do
	printf '%s : GPU load is : %s%%\n' "$(date '+%H:%M:%S')" "$gpu_load"
	sleep 1
done
