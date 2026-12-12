#!/bin/sh

# DSM's SSH and sudo environments may omit Container Manager's binaries.
if ! command -v docker >/dev/null 2>&1 && [ -x /var/packages/ContainerManager/target/usr/bin/docker ]; then
  PATH=/var/packages/ContainerManager/target/usr/bin:$PATH
  export PATH
fi

die() {
  printf '%s\n' "$*" >&2
  exit 1
}

docker_platform() {
  machine=$(docker info --format '{{.OSType}}/{{.Architecture}}') ||
    die 'Cannot read the Docker server architecture'
  case "$machine" in
    linux/x86_64|linux/amd64) printf '%s\n' linux/amd64 ;;
    linux/aarch64|linux/arm64) printf '%s\n' linux/arm64 ;;
    *) die "Unsupported Docker server: $machine (requires Linux amd64 or arm64)" ;;
  esac
}

image_platform() {
  docker image inspect -f '{{.Os}}/{{.Architecture}}' "$1"
}

check_archive_platform() {
  case "$1" in
    *-linux-amd64.tar) [ "$2" = linux/amd64 ] || die "This TAR is for linux/amd64. The Docker server needs $2." ;;
    *-linux-arm64.tar) [ "$2" = linux/arm64 ] || die "This TAR is for linux/arm64. The Docker server needs $2." ;;
  esac
}

compose() {
  if docker compose version >/dev/null 2>&1; then
    docker compose "$@"
  else
    docker-compose "$@"
  fi
}

lock_project() {
  umask 077
  exec 9>.mdnote-maintenance.lock
  flock -n 9 || die 'Another MDNote maintenance command is running in this project'
}
