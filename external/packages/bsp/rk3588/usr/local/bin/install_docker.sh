#!/bin/bash

set -e

distributor_id=$(lsb_release -is)
distributor_id=${distributor_id,}
release=$(lsb_release -cs)

if [[ ! -e /etc/apt/sources.list.d/docker.list && ! -e /etc/apt/sources.list.d/docker.sources ]]; then
	sudo apt-get update
	sudo apt-get install -y ca-certificates curl

	workdir=$(mktemp -d)
	trap 'rm -rf -- "$workdir"' EXIT
	repository="https://download.docker.com/linux/$distributor_id"
	curl -fsSL "$repository/gpg" -o "$workdir/docker.asc"
	cat > "$workdir/docker.sources" <<-EOF
	Types: deb
	URIs: $repository
	Suites: $release
	Components: stable
	Architectures: $(dpkg --print-architecture)
	Signed-By: /etc/apt/keyrings/docker.asc
	EOF
	sudo install -Dm644 "$workdir/docker.asc" /etc/apt/keyrings/docker.asc
	sudo install -Dm644 "$workdir/docker.sources" /etc/apt/sources.list.d/docker.sources
fi

sudo apt-get update
sudo apt-get install -y --no-remove docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin

docker_user=$(id -un)
if (( EUID == 0 )); then
	docker_user=${SUDO_USER:-$docker_user}
fi
docker_uid=$(id -u -- "$docker_user")

if (( docker_uid != 0 )); then
	sudo groupadd -f docker
	sudo usermod -aG docker -- "$docker_user"
	printf 'Log out and back in to use Docker without sudo.\n'
fi
