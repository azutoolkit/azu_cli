#!/bin/bash
# Generates a desktop app (`azu new --native`) with a scaffold, makes its installer (`azu native:build`) and uses it.
#
# Linux: the .deb is installed in an empty Ubuntu, without Crystal, Rust or Node. A post is written in the real window
# and found again after a restart, then after an update with one more migration. Needs docker (NATIVE_BUILD_ONLY=1 stops
# before it and says where the files are).
# macOS: the .app is started, has to ask its server for the page and must not open a port.
#
# Usage: scripts/e2e_native_app.sh        AZU=path of the azu binary (default bin/azu); KEEP_TMP=1 keeps the project
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
azu=${AZU:-$root/bin/azu}
export AZU_UI=plain
unset CSRF_SECRET SESSION_SECRET INERTIA_SECRET DATABASE_URL CRYSTAL_ENV PORT 2> /dev/null || true

work=$(mktemp -d)
cleanup() {
  [ -n "${window:-}" ] && kill "$window" 2> /dev/null || true
  if [ -n "${KEEP_TMP:-}${NATIVE_BUILD_ONLY:-}" ]; then echo "kept: $work"; else rm -rf "$work"; fi
}
trap cleanup EXIT
fail() { echo "FAILED: $*" >&2; exit 1; }

cd "$work"
"$azu" new my-notes --native > new.log 2>&1 || { cat new.log; fail "azu new --native"; }
grep -q '\[ok\] Type-check' new.log || { cat new.log; fail "the project does not compile"; }
cd my-notes
npm install --no-audit --no-fund
"$azu" generate scaffold Post title:string body:text --inertia --yes
"$azu" db:setup

# --fast: the server without optimizations, minutes less. scripts/e2e_docker.sh runs an optimized build.
make_bundle() {
  "$azu" native:build --fast --json "$@" > "$work/bundle.json" || { cat "$work/bundle.json"; fail "azu native:build"; }
}

if [ "$(uname -s)" = Darwin ]; then
  make_bundle --bundles app
  app=$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["files"][0]["path"])' "$work/bundle.json")
  foreign=$(otool -L "$app/Contents/MacOS/"* | grep -E '^\s' | grep -vE '^\s+(/usr/lib/|/System/)' || true)
  [ -z "$foreign" ] || fail "the app needs $foreign"
  # Under the hardened runtime, which Apple asks for before it notarizes an app: no code made at run time.
  codesign --force --deep --options runtime --sign - "$app"
  codesign --display --verbose "$app/Contents/MacOS/my_notes-server" 2>&1 | grep -q runtime || fail "the server is not under the hardened runtime"
  export HOME=$work/home
  mkdir -p "$HOME"
  # As the Finder starts it: none of a developer's variables.
  env -i HOME="$HOME" PATH=/usr/bin:/bin:/usr/sbin:/sbin TMPDIR="${TMPDIR:-/tmp}" "$app/Contents/MacOS/my_notes" > "$work/window.log" 2>&1 &
  window=$!
  for _ in $(seq 120); do
    grep -rqs "GET Path: / .*Status: 200" "$HOME/Library" && served=1 && break
    kill -0 "$window" 2> /dev/null || break
    sleep 0.5
  done
  if [ -z "${served:-}" ]; then
    cat "$work/window.log"; find "$HOME/Library" -name '*.log' -exec tail -40 {} +
    fail "the window did not ask for the page"
  fi
  echo "ok: the window asked for the page"
  server=$(pgrep -f my_notes-server | head -1)
  if lsof -nP -a -p "$window,$server" -iTCP -sTCP:LISTEN; then fail "the app listens on a port"; fi
  echo "ok: no network port"
  find "$HOME/Library" -name app.db | grep -q . || fail "no database in the person's folder"
  kill "$window"; wait "$window" 2> /dev/null || true
  window=
  for _ in $(seq 20); do pgrep -f my_notes-server > /dev/null || break; sleep 0.5; done
  if pgrep -f my_notes-server; then fail "the server is still running after its window closed"; fi
  echo "ok: the server ended with its window"
  exit 0
fi

make_bundle
bundle() { python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["files"][0]["path"])' "$work/bundle.json"; }
mkdir "$work/debs"
mv "$(bundle)" "$work/debs/first.deb"
"$azu" generate migration AddSubtitleToPosts 'subtitle:string?' --yes
"$azu" db:migrate
sed -i 's/^version: 0\.1\.0$/version: 0.2.0/' shard.yml
make_bundle
mv "$(bundle)" "$work/debs/second.deb"
cp "$root/scripts/native_clean_system.sh" "$root/scripts/native_window.py" "$work/debs/"
[ -z "${NATIVE_BUILD_ONLY:-}" ] || exit 0

docker run --rm --shm-size 512m -v "$work/debs:/debs:ro" ubuntu:24.04 \
  /debs/native_clean_system.sh /debs/first.deb /debs/second.deb my_notes com.example.my-notes
