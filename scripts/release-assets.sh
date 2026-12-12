#!/bin/sh
set -eu

root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd -P)
. "$root/scripts/ops-common.sh"
[ "$#" = 3 ] || die 'Usage: sh scripts/release-assets.sh VERSION IMAGE:VERSION OUTPUT_DIR'
version=$1
image=$2
output=$3
printf '%s\n' "$version" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' || die 'Invalid release version'
[ "${image##*:}" = "$version" ] || die 'The image tag must match the release version'
platform=$(image_platform "$image")
case "$platform" in linux/amd64|linux/arm64) ;; *) die 'Expected a Linux amd64 or arm64 image' ;; esac
mkdir -p -- "$output"
kit="mdnote-$version-deploy.tar.gz"
[ ! -e "$output/$kit" ] || die 'Deployment bundle already exists'
sh "$root/scripts/export-image.sh" "$image" "$output/mdnote-$version-linux-${platform#linux/}.tar"
tar -czf "$output/$kit" -C "$root" compose.yaml .env.example \
  scripts/mdnote.sh scripts/ops-common.sh scripts/backup.sh scripts/restore.sh scripts/deploy-nas.sh
hash=$(sha256sum < "$output/$kit")
printf '%s\n' "${hash%% *}" > "$output/$kit.sha256"
sed "s/^release_version=''$/release_version='$version'/" "$root/scripts/bootstrap.sh" > "$output/mdnote-setup.sh"
