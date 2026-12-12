#!/bin/sh
set -eu
. "$(dirname -- "$0")/ops-common.sh"

[ "$#" = 2 ] || die 'Usage: sh scripts/export-image.sh IMAGE ARCHIVE.tar'
image=$1
archive=$2
umask 077
platform=$(image_platform "$image")
case "$platform" in linux/amd64|linux/arm64) ;; *) die 'Expected a Linux amd64 or arm64 image' ;; esac
check_archive_platform "$archive" "$platform"
[ ! -e "$archive" ] && [ ! -e "$archive.sha256" ] || die 'Archive or checksum already exists'
temp=$(mktemp -d "$(dirname -- "$archive")/.mdnote-export.XXXXXX")
trap 'rm -f -- "$temp/image.tar"; rmdir -- "$temp"' EXIT
trap 'exit 1' HUP INT TERM

docker image save --output "$temp/image.tar" "$image"
checksum=$(sha256sum < "$temp/image.tar")
ln -T -- "$temp/image.tar" "$archive"
if ! (set -C; printf '%s\n' "${checksum%% *}" > "$archive.sha256"); then
  rm -f -- "$archive"
  die 'Could not write image checksum'
fi
printf '%s\n' "$archive"
