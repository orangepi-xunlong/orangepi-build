#!/bin/bash

source /etc/orangepi-release
[[ ${BOARD} == orangepi900 ]] || exit 0
export LC_ALL=C
export PATH=/usr/local/bin:/usr/bin:/bin

es8388_card=$(aplay -l | awk -F '[: ]+' '/^card [0-9]+:.*es8388/ { print $2; exit }')
[[ $es8388_card =~ ^[0-9]+$ ]] || exit 0
jack_num=$(tinymix -D "$es8388_card" | awk '/Headphone Jack/ { print $1; exit }')
[[ $jack_num =~ ^[0-9]+$ ]] || exit 0

if [[ $(tinymix -D ${es8388_card} $jack_num | cut -d ":" -f 2) == *On ]]; then

	#for playback
	tinymix -D ${es8388_card} 25 2
	tinymix -D ${es8388_card} 27 2

	#for capture
	tinymix -D ${es8388_card} 35 0
	tinymix -D ${es8388_card} 36 0
	tinymix -D ${es8388_card} 37 0

else

	#for playback
	tinymix -D ${es8388_card} 25 0
	tinymix -D ${es8388_card} 27 0

	#for capture
	tinymix -D ${es8388_card} 35 1
	tinymix -D ${es8388_card} 36 1
	tinymix -D ${es8388_card} 37 1

fi

tinymix -D ${es8388_card} 3 4
tinymix -D ${es8388_card} 4 2
tinymix -D ${es8388_card} 14 192
tinymix -D ${es8388_card} 16 4
tinymix -D ${es8388_card} 17 4
tinymix -D ${es8388_card} 23 30
tinymix -D ${es8388_card} 24 30
