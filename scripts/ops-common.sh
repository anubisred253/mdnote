#!/bin/sh

die() {
  printf '%s\n' "$*" >&2
  exit 1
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
