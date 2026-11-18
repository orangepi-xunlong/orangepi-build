#!/bin/bash

release=$(lsb_release -cs)

sudo apt update
if [[ $release =~ focal|bionic|buster ]]; then
	sudo apt-get -y install qt5-default qttools5-dev-tools qtbase5-doc-html qt5-assistant qt5-doc
	sudo apt-get -y install qtcreator qmlscene gdb qtdeclarative5-dev qtbase5-examples cmake
	sudo chown orangepi:orangepi /usr/lib/aarch64-linux-gnu/qt5/examples -R
	qmake -v
elif [[ $release =~ bullseye|bookworm|jammy ]]; then
	sudo apt-get -y install qttools5-dev-tools qtbase5-doc-html qt5-assistant qt5-doc qt5-qmake qt5-qmake-bin
	sudo apt-get -y install qtcreator qmlscene gdb qtdeclarative5-dev qtbase5-examples cmake
	sudo chown orangepi:orangepi /usr/lib/aarch64-linux-gnu/qt5/examples -R
	qmake -v
elif [[ $release =~ trixie|resolute ]]; then
	# Debian 13 / Ubuntu 26.04: Qt6
	sudo apt-get -y install qt6-base-dev qt6-base-dev-tools qt6-tools-dev qt6-tools-dev-tools \
		qt6-declarative-dev qt6-svg-dev qt6-wayland qt6-base-examples qt6-base-doc-html qt6-base-doc
	sudo apt-get -y install qtcreator gdb cmake build-essential
	[ -d /usr/lib/aarch64-linux-gnu/qt6/examples ] && \
		sudo chown orangepi:orangepi /usr/lib/aarch64-linux-gnu/qt6/examples -R
	qmake6 -v
else
	echo "Unsupported system!"
	exit
fi
