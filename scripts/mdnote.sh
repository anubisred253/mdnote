#!/bin/sh
set -eu
umask 077

bundle=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd -P)
. "$bundle/scripts/ops-common.sh"

[ "$#" -ge 3 ] && [ "$#" -le 4 ] ||
  die 'Usage: sh scripts/mdnote.sh install|upgrade PROJECT IMAGE:VERSION [OFFLINE.tar|ARCHIVE_DIRECTORY]'
action=$1
project=$2
target=$3
archive=${4:-}
unset MDNOTE_IMAGE COMPOSE_FILE COMPOSE_PROJECT_NAME SECRET_KEY_BASE MDNOTE_PUBLIC_URL \
  MDNOTE_DATA_DIR MDNOTE_UID MDNOTE_GID
case "$action" in install|upgrade) ;; *) die 'Expected install or upgrade';; esac
case "$target" in -*) die 'Invalid image reference';; esac
version=${target##*:}
case "$target" in *@*|*' '*) die 'Expected a version tag';; esac
printf '%s\n' "$version" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' ||
  die 'Use an explicit version in X.Y.Z form'
if [ -n "$archive" ]; then
  archive=$(realpath -- "$archive")
fi
platform=$(docker_platform)
if [ -d "$archive" ]; then
  archive="$archive/mdnote-$version-linux-${platform#linux/}.tar"
fi

prepare_image() {
  if [ -n "$archive" ]; then
    check_archive_platform "$archive" "$platform"
    [ -f "$archive" ] && [ -f "$archive.sha256" ] || die "Missing archive or checksum: $archive"
    expected=$(cat -- "$archive.sha256")
    actual=$(sha256sum < "$archive")
    [ "${actual%% *}" = "$expected" ] || die 'Image archive checksum mismatch'
    loaded=$(docker image load --input "$archive")
    printf '%s\n' "$loaded"
    printf '%s\n' "$loaded" | grep -Fx "Loaded image: $target" >/dev/null ||
      die 'The archive did not load the requested image tag'
  else
    docker image pull --platform "$platform" "$target"
  fi
  [ "$(image_platform "$target")" = "$platform" ] ||
    die "The image must match the Docker server platform ($platform)"
}

install_project() {
  [ ! -e "$project" ] && [ ! -L "$project" ] || die 'Install into a new project directory'
  username=${MDNOTE_USERNAME:-admin}
  bind=${MDNOTE_BIND_IP:-127.0.0.1}
  port=${MDNOTE_PORT:-8780}
  case "$port" in ''|*[!0-9]*) die 'Invalid port';; esac
  [ "$port" -gt 0 ] && [ "$port" -le 65535 ] || die 'Invalid port'
  printf '%s\n' "$username" | LC_ALL=C grep -Eq '^[A-Za-z0-9_.-]{1,64}$' ||
    die 'Use 1–64 letters, digits, dots, underscores or hyphens for the username'
  if [ -n "${MDNOTE_PASSWORD_FILE:-}" ]; then
    IFS= read -r password < "$MDNOTE_PASSWORD_FILE" || die 'Password file must contain a line'
  else
    tty_state=$(stty -g < /dev/tty) || die 'A terminal or MDNOTE_PASSWORD_FILE is required'
    trap 'stty "$tty_state" < /dev/tty' EXIT
    trap 'exit 1' HUP INT TERM
    printf 'Initial MDNote password (at least 12 characters): ' > /dev/tty
    stty -echo < /dev/tty
    IFS= read -r password < /dev/tty
    stty "$tty_state" < /dev/tty
    printf '\n' > /dev/tty
    trap - EXIT HUP INT TERM
  fi
  [ "${#password}" -ge 12 ] && [ "${#password}" -le 1024 ] || die 'Invalid password length'
  prepare_image
  secret=$(openssl rand -hex 32)
  mkdir -- "$project"
  install -d -m 0750 -o 10001 -g 10001 -- "$project/data"
  install -m 0644 -- "$bundle/compose.yaml" "$project/compose.yaml"
  cd "$project"
  lock_project
  printf '%s\n' "MDNOTE_IMAGE=$target" "MDNOTE_BIND_IP=$bind" "MDNOTE_PORT=$port" \
    "MDNOTE_PUBLIC_URL=http://$bind:$port" "SECRET_KEY_BASE=$secret" > .env
  unset secret
  [ -z "$(compose ps --all --quiet)" ] || die 'The Compose project name is already in use'
  compose up -d --pull never --wait --wait-timeout 120
  printf '%s\n' "$password" | compose exec -T -e "MDNOTE_INITIAL_USERNAME=$username" \
    mdnote /app/bin/mdnote eval 'MDNote.Release.create_user()'
  unset password
  printf 'Installed MDNote %s at http://%s:%s\n' "$version" "$bind" "$port"
}

upgrade_project() {
  unset MDNOTE_BIND_IP MDNOTE_PORT
  cd -- "$project"
  [ -f compose.yaml ] && [ -f .env ] || die 'Expected an existing MDNote Compose project'
  lock_project
  current=$(compose config --images)
  if [ "$current" = "$target" ]; then
    if [ "$(image_platform "$target" 2>/dev/null)" != "$platform" ]; then
      prepare_image
    fi
    compose up -d --pull never --wait --wait-timeout 120
    printf 'MDNote %s is already selected\n' "$version"
    return
  fi
  current_version=${current##*:}
  printf '%s\n' "$current_version" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' ||
    die 'The existing project must use a versioned image'
  newest=$(printf '%s\n' "$current_version" "$version" | sort -V | tail -n 1)
  [ "$newest" = "$version" ] || die 'Restore a matching snapshot to downgrade'
  container=$(compose ps --quiet mdnote)
  [ -n "$container" ] &&
    [ "$(docker inspect -f '{{.State.Health.Status}}' "$container")" = healthy ] ||
    die 'Check the existing service before upgrading'
  [ "$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project.working_dir"}}' "$container")" = "$(pwd -P)" ] ||
    die 'The running Compose service belongs to another directory'
  prepare_image
  backup_dir=${MDNOTE_BACKUP_DIR:-./backups}
  mkdir -p -- "$backup_dir"
  backup_dir=$(CDPATH='' cd -- "$backup_dir" && pwd -P)
  stamp=$(date -u +%Y%m%d-%H%M%S)
  prefix="$backup_dir/mdnote-before-$version-$stamp"
  (set -C; cat .env > "$prefix.env")
  next=$(mktemp .env.mdnote.XXXXXXXX)
  switched=false
  finish_upgrade() {
    status=$?
    rm -f -- "$next"
    if [ "$status" != 0 ] && [ "$switched" = false ]; then
      compose start mdnote >&2 || :
    fi
    exit "$status"
  }
  trap finish_upgrade EXIT
  trap 'exit 1' HUP INT TERM
  sh "$bundle/scripts/backup.sh" --upgrade-lock-held "$prefix.tar.gz"
  hash=$(sha256sum < "$prefix.tar.gz")
  printf '%s\n' "${hash%% *}" > "$prefix.tar.gz.sha256"
  awk '!/^MDNOTE_IMAGE=/' .env > "$next"
  printf 'MDNOTE_IMAGE=%s\n' "$target" >> "$next"
  mv -f -- "$next" .env
  switched=true
  if ! compose up -d --pull never --wait --wait-timeout 120; then
    compose stop mdnote >&2 || :
    die "Upgrade failed. Restore $prefix.tar.gz into a separate directory with $prefix.env and $current."
  fi
  printf 'Upgraded to MDNote %s. Backup: %s.tar.gz\n' "$version" "$prefix"
}

case "$action" in
  install) install_project ;;
  upgrade) upgrade_project ;;
esac
