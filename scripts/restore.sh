#!/bin/sh
set -eu
. "$(dirname -- "$0")/ops-common.sh"

[ "$#" = 2 ] || die 'Usage: sh scripts/restore.sh ARCHIVE.tar.gz NEW_DATA_DIR'
parent=$(CDPATH='' cd -- "$(dirname -- "$2")" && pwd -P)
name=$(basename -- "$2")
case "$name" in .|..|/) die 'Specify a new data directory';; esac
target="$parent/$name"
[ ! -e "$target" ] && [ ! -L "$target" ] || die 'Restore target already exists'
umask 077
stage=$(mktemp -d "$parent/.mdnote-restore.XXXXXX")
trap 'rm -rf -- "$stage"' EXIT
trap 'exit 1' HUP INT TERM

LC_ALL=C tar -tzf "$1" > "$stage/paths"
LC_ALL=C tar -tvzf "$1" > "$stage/types"
awk 'substr($0, 1, 2) != "./" || /(^|\/)\.\.(\/|$)/ { exit 1 }' "$stage/paths" ||
  die 'Unexpected path in backup'
awk 'substr($0, 1, 1) !~ /^[-d]$/ { exit 1 }' "$stage/types" ||
  die 'The backup contains links or special files'

mkdir "$stage/data"
tar --no-same-owner --no-same-permissions -xzf "$1" -C "$stage/data"
[ -s "$stage/data/mdnote.db" ] && [ -d "$stage/data/notebooks" ] && [ -d "$stage/data/attachments" ] ||
  die 'The backup does not contain an initialized MDNote library'

chown -R -- "${MDNOTE_UID:-10001}:${MDNOTE_GID:-10001}" "$stage/data"
chmod 0750 "$stage/data"
mv -T -n -- "$stage/data" "$target"
[ ! -e "$stage/data" ] || die 'Restore target already exists'
printf '%s\n' "$target"
