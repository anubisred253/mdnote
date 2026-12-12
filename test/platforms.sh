#!/bin/sh
# Exercise the installer and packaging scripts against both Docker server architectures.
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd -P)
work=$(mktemp -d /tmp/mdnote-platforms.XXXXXXXX)
trap 'case "$work" in /tmp/mdnote-platforms.*) rm -rf -- "$work";; esac' EXIT
mkdir "$work/bin" "$work/images"

cat > "$work/bin/docker" <<'EOF'
#!/bin/sh
set -eu
case "$1 $2" in
  'info --format') printf '%s\n' "$SERVER_PLATFORM" ;;
  'image pull')
    test "$3" = --platform
    test "$4" = "$EXPECTED_PLATFORM"
    printf 'pull %s %s\n' "$4" "$5" >> "$DOCKER_LOG"
    ;;
  'image inspect') printf '%s\n' "$EXPECTED_PLATFORM" ;;
  'image load')
    test "$3" = --input
    case "$4" in *"-linux-${EXPECTED_PLATFORM#linux/}.tar") ;; *) exit 1 ;; esac
    printf 'load %s\n' "${4##*/}" >> "$DOCKER_LOG"
    printf 'Loaded image: mdnote:0.2.4\n'
    ;;
  'image save')
    test "$3" = --output
    printf 'fixture %s\n' "$EXPECTED_PLATFORM" > "$4"
    ;;
  'compose version'|'compose up') ;;
  'compose config') sed -n 's/^MDNOTE_IMAGE=//p' .env ;;
  'compose ps')
    if [ "$(pwd -P)" = "${UPGRADE_PROJECT:-}" ]; then printf '%s\n' mdnote-fixture; fi
    ;;
  'compose stop') : > "${UPGRADE_PROJECT:?}/.stopped" ;;
  'inspect -f')
    case "$3" in
      *State.Health.Status*) printf '%s\n' healthy ;;
      *working_dir*) printf '%s\n' "$UPGRADE_PROJECT" ;;
      *Mounts*) printf '%s\n' "$UPGRADE_DATA" ;;
      *State.Running*) if [ -e "$UPGRADE_PROJECT/.stopped" ]; then echo false; else echo true; fi ;;
      *) exit 1 ;;
    esac
    ;;
  'compose exec') IFS= read -r _password ;;
  *) printf 'Unexpected Docker invocation: %s\n' "$*" >&2; exit 1 ;;
esac
EOF
cat > "$work/bin/install" <<'EOF'
#!/bin/sh
set -eu
case "$1" in
  -d) shift 8; mkdir -- "$1" ;;
  -m) shift 3; cp "$1" "$2" ;;
  *) exit 1 ;;
esac
EOF
printf '#!/bin/sh\nexit 0\n' > "$work/bin/flock"
cat > "$work/bin/curl" <<'EOF'
#!/bin/sh
set -eu
test "$1" = -fsSL
case "$2" in */v0.2.4/mdnote-0.2.4-deploy.tar.gz|*/v0.2.4/mdnote-0.2.4-deploy.tar.gz.sha256) ;; *) exit 1 ;; esac
test "$3" = -o
cp "$RELEASE_FIXTURE/${2##*/}" "$4"
EOF
chmod +x "$work/bin/docker" "$work/bin/install" "$work/bin/flock" "$work/bin/curl"
printf '%s\n' 'fixture-install-password' > "$work/password"
export PATH="$work/bin:$PATH" DOCKER_LOG="$work/docker.log" MDNOTE_PASSWORD_FILE="$work/password"

for arch in amd64 arm64; do
  case "$arch" in amd64) SERVER_PLATFORM=linux/x86_64 ;; arm64) SERVER_PLATFORM=linux/aarch64 ;; esac
  EXPECTED_PLATFORM=linux/$arch
  export SERVER_PLATFORM EXPECTED_PLATFORM
  sh "$root/scripts/release-assets.sh" 0.2.4 mdnote:0.2.4 "$work/$arch"
  kit="$work/$arch/mdnote-0.2.4-deploy.tar.gz"
  printf '%s  %s\n' "$(cat "$kit.sha256")" "$kit" | sha256sum -c -
  grep -Fx "release_version='0.2.4'" "$work/$arch/mdnote-setup.sh"
  cp "$work/$arch"/mdnote-0.2.4-linux-*.tar* "$work/images/"
done

for arch in amd64 arm64; do
  case "$arch" in amd64) SERVER_PLATFORM=linux/x86_64 ;; arm64) SERVER_PLATFORM=linux/aarch64 ;; esac
  EXPECTED_PLATFORM=linux/$arch
  sh "$root/scripts/mdnote.sh" install "$work/online-$arch" mdnote:0.2.4
  sh "$root/scripts/mdnote.sh" install "$work/offline-$arch" mdnote:0.2.4 "$work/images"
  test -d "$work/offline-$arch/data"
  grep -Fx "pull linux/$arch mdnote:0.2.4" "$DOCKER_LOG"
  grep -Fx "load mdnote-0.2.4-linux-$arch.tar" "$DOCKER_LOG"
done

if sh "$root/scripts/mdnote.sh" install "$work/wrong-platform" mdnote:0.2.4 "$work/images/mdnote-0.2.4-linux-amd64.tar" >"$work/error" 2>&1; then
  echo 'The installer accepted an amd64 archive on an arm64 server' >&2
  exit 1
fi
grep -F 'Docker server needs linux/arm64' "$work/error"
test ! -e "$work/wrong-platform"
SERVER_PLATFORM=linux/armv7l
if sh "$root/scripts/mdnote.sh" install "$work/unsupported" mdnote:0.2.4 >"$work/error" 2>&1; then
  echo 'The installer accepted an unsupported architecture' >&2
  exit 1
fi
grep -F 'Unsupported Docker server' "$work/error"
test ! -e "$work/unsupported"

SERVER_PLATFORM=linux/x86_64
EXPECTED_PLATFORM=linux/amd64
UPGRADE_PROJECT="$work/nas"
UPGRADE_DATA="$work/nas-data"
RELEASE_FIXTURE="$work/amd64"
MDNOTE_BACKUP_DIR="$work/volume2/mdnote-backups"
export UPGRADE_PROJECT UPGRADE_DATA RELEASE_FIXTURE MDNOTE_BACKUP_DIR
mkdir -p "$UPGRADE_PROJECT" "$UPGRADE_DATA/notebooks" "$UPGRADE_DATA/attachments" "$work/volume2"
cp "$root/compose.yaml" "$UPGRADE_PROJECT/compose.yaml"
printf '%s\n' +  'MDNOTE_IMAGE=mdnote:0.2.3' +  "MDNOTE_DATA_DIR=$UPGRADE_DATA" +  'MDNOTE_BIND_IP=192.0.2.10' +  'MDNOTE_PORT=8780' > "$UPGRADE_PROJECT/.env"
printf 'database fixture\n' > "$UPGRADE_DATA/mdnote.db"
cp "$UPGRADE_PROJECT/.env" "$work/before.env"
sh "$RELEASE_FIXTURE/mdnote-setup.sh" upgrade "$UPGRADE_PROJECT"
grep -Fx 'MDNOTE_IMAGE=ghcr.io/anubisred253/mdnote:0.2.4' "$UPGRADE_PROJECT/.env"
sed '/^MDNOTE_IMAGE=/d' "$UPGRADE_PROJECT/.env" > "$work/after-settings"
sed '/^MDNOTE_IMAGE=/d' "$work/before.env" | cmp - "$work/after-settings"
set -- "$MDNOTE_BACKUP_DIR"/mdnote-before-0.2.4-*.tar.gz
test "$#" -eq 1
printf '%s  %s\n' "$(cat "$1.sha256")" "$1" | sha256sum -c -
tar -tzf "$1" | grep -Fx './mdnote.db'
cmp "$work/before.env" "${1%.tar.gz}.env"
printf '%s\n' 'Both platforms, automatic offline selection and platform rejection passed.'
