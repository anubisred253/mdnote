#!/bin/sh
set -eu
umask 077

release_version=''
[ "$#" -ge 2 ] && [ "$#" -le 3 ] ||
  { echo 'Usage: sh mdnote-setup.sh install|upgrade PROJECT [VERSION]' >&2; exit 1; }
action=$1
project=$2
version=${3:-$release_version}
printf '%s\n' "$version" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' ||
  { echo 'No release version was supplied. Use a release installer or specify a version.' >&2; exit 1; }
release=${MDNOTE_RELEASE_BASE:-https://github.com/anubisred253/mdnote/releases/download}/v$version
repository=${MDNOTE_IMAGE_REPOSITORY:-ghcr.io/anubisred253/mdnote}
kit="mdnote-$version-deploy.tar.gz"
temp=$(mktemp -d)
trap 'rm -f -- "$temp/$kit" "$temp/$kit.sha256" "$temp/compose.yaml" "$temp/.env.example" "$temp"/scripts/*.sh; if [ -d "$temp/scripts" ]; then rmdir -- "$temp/scripts"; fi; rmdir -- "$temp"' EXIT
trap 'exit 1' HUP INT TERM
curl -fsSL "$release/$kit" -o "$temp/$kit"
curl -fsSL "$release/$kit.sha256" -o "$temp/$kit.sha256"
hash=$(sha256sum < "$temp/$kit")
[ "${hash%% *}" = "$(cat "$temp/$kit.sha256")" ] ||
  { echo 'Deployment bundle checksum mismatch' >&2; exit 1; }
tar -xzf "$temp/$kit" -C "$temp"
sh "$temp/scripts/mdnote.sh" "$action" "$project" "$repository:$version"
