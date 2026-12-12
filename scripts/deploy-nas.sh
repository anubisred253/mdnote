#!/bin/sh
set -eu
. "$(dirname -- "$0")/ops-common.sh"

[ "$#" -le 1 ] || die 'Usage from the Compose directory: sh scripts/deploy-nas.sh [ARCHIVE.tar]'
lock_project
image=$(compose config --images)
[ -n "$image" ] || die 'No image configured for MDNote'
platform=$(docker_platform)

if [ "$#" = 1 ]; then
  check_archive_platform "$1" "$platform"
  expected=$(cat -- "$1.sha256")
  actual=$(sha256sum < "$1")
  [ "${actual%% *}" = "$expected" ] || die 'Image archive checksum mismatch'
  docker image load --input "$1"
fi

[ "$(image_platform "$image")" = "$platform" ] ||
  die "The configured $platform image must be imported first"
compose up -d --pull never --wait --wait-timeout 120
