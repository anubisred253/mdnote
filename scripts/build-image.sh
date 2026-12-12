#!/bin/sh
set -eu

root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd -P)
. "$root/scripts/ops-common.sh"
platform=$(docker_platform)
docker build --platform "$platform" --tag "${1:-mdnote:0.2.5}" "$root"
