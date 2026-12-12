#!/bin/sh
set -eu

root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd -P)
docker build --platform linux/amd64 --tag "${1:-mdnote:0.2.3}" "$root"
