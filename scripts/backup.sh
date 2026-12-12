#!/bin/sh
set -eu
. "$(dirname -- "$0")/ops-common.sh"

keep_stopped=false
if [ "${1:-}" = --upgrade-lock-held ]; then
  shift
  flock -n 9 || die 'Upgrade lock is missing'
  keep_stopped=true
else
  lock_project
fi
[ "$#" = 1 ] || die 'Usage from the Compose directory: sh scripts/backup.sh NEW_ARCHIVE.tar.gz'
archive_dir=$(CDPATH='' cd -- "$(dirname -- "$1")" && pwd -P)
archive="$archive_dir/$(basename -- "$1")"
[ ! -e "$archive" ] || die 'Backup archive already exists'
container=$(compose ps --all --quiet mdnote)
[ -n "$container" ] || die 'Create the MDNote service before backing up its data'
source=$(docker inspect -f '{{range .Mounts}}{{if and (eq .Destination "/app/data") (eq .Type "bind")}}{{.Source}}{{end}}{{end}}' "$container")
[ -n "$source" ] || die 'The MDNote data bind mount was not found'
data=$(CDPATH='' cd -- "$source" && pwd -P)
case "$archive" in "$data"/*) die 'Store backups outside the live data directory';; esac
[ -f "$data/mdnote.db" ] && [ -d "$data/notebooks" ] && [ -d "$data/attachments" ] ||
  die 'The data mount does not contain an initialized MDNote library'

resume=$(docker inspect -f '{{.State.Running}}' "$container")
temp=$(mktemp "$archive_dir/.mdnote-backup.XXXXXX")
finish() {
  status=$?
  rm -f -- "$temp" || status=1
  if [ "$resume" = true ] && { [ "$keep_stopped" = false ] || [ "$status" != 0 ]; }; then
    compose start mdnote >&2 || status=1
  fi
  exit "$status"
}
trap finish EXIT
trap 'exit 1' HUP INT TERM

compose stop mdnote >&2
[ "$(docker inspect -f '{{.State.Running}}' "$container")" = false ] ||
  die 'The application did not stop'
special=$(find "$data" ! -type d ! -type f -print)
[ -z "$special" ] || die 'The data directory contains links or special files'
tar --hard-dereference -czf "$temp" -C "$data" .
tar -tzf "$temp" >/dev/null
ln -T -- "$temp" "$archive"
printf '%s\n' "$archive"
