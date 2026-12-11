#!/bin/sh
set -eu
. "$(dirname -- "$0")/ops-common.sh"

[ "$#" -le 1 ] || die 'Usage from the Compose directory: sh scripts/deploy-nas.sh [ARCHIVE.tar]'
lock_project
image=$(compose config --images)
[ -n "$image" ] || die 'No image configured for MDNote'

if [ "$#" = 1 ]; then
  expected=$(cat -- "$1.sha256")
  actual=$(sha256sum < "$1")
  [ "${actual%% *}" = "$expected" ] || die 'Image archive checksum mismatch'
  docker image load --input "$1"
fi

[ "$(docker image inspect -f '{{.Os}}/{{.Architecture}}' "$image")" = linux/amd64 ] ||
  die 'The configured linux/amd64 image must be imported first'
compose up -d --pull never --wait --wait-timeout 120
