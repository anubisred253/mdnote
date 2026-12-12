#!/bin/sh
# Run on a disposable Linux engine with registry:3 and the two MDNote fixtures.
set -eu
umask 077
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd -P)
work=$(mktemp -d /tmp/mdnote-release.XXXXXXXX)
registry="mdnote-registry-${work##*.}"
token=$(printf '%s' "${work##*.}" | tr '[:upper:]' '[:lower:]')
online="$work/mdnote-online-$token"
offline="$work/mdnote-offline-$token"
repo=127.0.0.1:19500/mdnote
http_pid=
cleanup() {
  status=$?
  trap - EXIT HUP INT TERM
  for project in "$online" "$offline"; do
    if [ -f "$project/.env" ]; then
      (cd "$project" && docker compose down) || status=1
    fi
  done
  if [ -n "$http_pid" ]; then kill "$http_pid" 2>/dev/null || :; fi
  if docker inspect --type container "$registry" >/dev/null 2>&1; then docker rm -fv "$registry" >/dev/null || status=1; fi
  case "$work" in /tmp/mdnote-release.*) rm -rf -- "$work";; *) exit 1;; esac
  exit "$status"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

await_http() {
  attempts=0
  until curl -fsS "$1" >/dev/null 2>&1; do
    attempts=$((attempts + 1))
    [ "$attempts" -lt 20 ] || return 1
    sleep 1
  done
}

docker run -d --name "$registry" -p 127.0.0.1:19500:5000 registry:3 >/dev/null
await_http http://127.0.0.1:19500/v2/
for version in 0.1.0 0.2.0; do
  docker image tag "mdnote:$version" "$repo:$version"
  docker image push "$repo:$version"
  sh "$root/scripts/release-assets.sh" "$version" "$repo:$version" "$work/releases/v$version"
  docker image rm "$repo:$version"
done

python3 -m http.server 19501 --bind 127.0.0.1 --directory "$work/releases" > "$work/http.log" 2>&1 &
http_pid=$!
await_http http://127.0.0.1:19501/
openssl rand -hex 24 > "$work/password"
export MDNOTE_PASSWORD_FILE="$work/password" MDNOTE_USERNAME=release-test
export MDNOTE_IMAGE_REPOSITORY="$repo" MDNOTE_RELEASE_BASE=http://127.0.0.1:19501

MDNOTE_PORT=19502 sh "$root/scripts/bootstrap.sh" install "$online" 0.1.0
(
  cd "$online"
  docker compose exec -T -e PHX_SERVER=false mdnote /app/bin/mdnote eval '
    {:ok, _} = Application.ensure_all_started(:mdnote)
    alias MDNote.Library
    root = Application.fetch_env!(:mdnote, :data_dir)
    {:ok, book} = Library.create_notebook(%{"name" => "验收库"})
    {:ok, attachment} = MDNote.Library.Attachments.store(root, "test.txt", "attachment bytes")
    {:ok, _} = Library.create_note(%{"title" => "笔记", "notebook_id" => book.id,
      "content" => "# Release fixture\n\n[Attachment](../../" <> attachment.relative_path <> ")\n"})
  '
)
cp "$online/.env" "$work/original.env"
sh "$root/scripts/bootstrap.sh" upgrade "$online" 0.2.0
grep -Fx "MDNOTE_IMAGE=$repo:0.2.0" "$online/.env"
sed '/^MDNOTE_IMAGE=/d' "$online/.env" > "$work/current-settings"
sed '/^MDNOTE_IMAGE=/d' "$work/original.env" | cmp - "$work/current-settings"
(
  cd "$online"
  docker compose exec -T -e PHX_SERVER=false mdnote /app/bin/mdnote eval '
    {:ok, _} = Application.ensure_all_started(:mdnote)
    alias MDNote.{Library, Repo}
    [note] = Repo.all(MDNote.Library.Note)
    {:ok, %{content: "# Release fixture" <> _, favorite: false}} = Library.get_note(note.id)
    [attachment] = Repo.all(MDNote.Library.Attachment)
    {:ok, _, "attachment bytes"} = MDNote.Library.Attachments.get(attachment.id)
    [_] = Repo.query!("SELECT id FROM users WHERE username = ?", ["release-test"]).rows
    IO.puts("Upgraded note, attachment and account verified")
  '
)
set -- "$online"/backups/*.tar.gz
[ "$#" = 1 ] && [ -s "$1" ]
tar -tzf "$1" | grep -Fx './mdnote.db'
sh "$root/scripts/restore.sh" "$1" "$work/rollback-check"
test -s "$work/rollback-check/mdnote.db"

docker rm -fv "$registry" >/dev/null
(cd "$online" && docker compose down)
docker image rm "$repo:0.2.0"
kit="$work/releases/v0.2.0"
mkdir "$work/bundle"
tar -xzf "$kit/mdnote-0.2.0-deploy.tar.gz" -C "$work/bundle"
MDNOTE_PORT=19503 sh "$work/bundle/scripts/mdnote.sh" install "$offline" "$repo:0.2.0" \
  "$kit/mdnote-0.2.0-linux-amd64.tar"
curl -fsS http://127.0.0.1:19503/healthz
printf '\nRegistry installation, upgrade, snapshot recovery and offline installation passed\n'
