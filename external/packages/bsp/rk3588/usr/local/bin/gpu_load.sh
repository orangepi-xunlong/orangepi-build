#!/bin/bash

print_load()
{
	printf '%s : GPU load is : %s%%\n' "$(date '+%H:%M:%S')" "$1"
}

gpu_devfreq=
for path in /sys/class/devfreq/*gpu*; do
	[[ -d $path ]] || continue
	[[ -n $gpu_devfreq ]] || gpu_devfreq=$path
	if [[ -r $path/load ]]; then
		while IFS=@ read -r gpu_load _ < "$path/load"; do
			print_load "$gpu_load"
			sleep 1
		done
		exit
	fi
done

if [[ -z $gpu_devfreq ]]; then
	echo 'GPU devfreq device not found.' >&2
	exit 1
fi

if (( EUID != 0 )); then
	echo 'Run sudo gpu_load.sh to read GPU load through tracefs.' >&2
	exit 1
fi

event_path=events/devfreq/devfreq_monitor
trace_root=/sys/kernel/tracing
if [[ ! -d $trace_root/$event_path ]]; then
	trace_root=/sys/kernel/debug/tracing
fi
if [[ ! -d $trace_root/$event_path ]]; then
	echo 'GPU devfreq trace event not found.' >&2
	exit 1
fi

# Use a private trace buffer so other tracing sessions keep their settings.
trace=$(mktemp -d "$trace_root/instances/gpu-load.XXXXXX") || exit 1
trap 'rmdir "$trace"' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

printf 'dev_name == "%s"\n' "${gpu_devfreq##*/}" > "$trace/$event_path/filter" || exit 1
printf '1\n' > "$trace/$event_path/enable" || exit 1
printf '1\n' > "$trace/tracing_on" || exit 1

while sleep 1; do
	printf '0\n' > "$trace/tracing_on" || exit 1
	gpu_load=$(awk -F 'load=' '
		/devfreq_monitor:/ && $2 ~ /^[0-9]+/ { load = $2 + 0 }
		END { if (load != "") print load }
	' "$trace/trace") || exit 1
	: > "$trace/trace" || exit 1
	printf '1\n' > "$trace/tracing_on" || exit 1

	if [[ -n $gpu_load ]]; then
		print_load "$gpu_load"
	elif [[ $(cat "$gpu_devfreq/device/power/runtime_status" 2>/dev/null) == suspended ]]; then
		printf '%s : GPU is suspended.\n' "$(date '+%H:%M:%S')"
	else
		printf '%s : No GPU load sample.\n' "$(date '+%H:%M:%S')"
	fi
done
