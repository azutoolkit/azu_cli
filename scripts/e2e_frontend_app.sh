#!/bin/sh
# End-to-end check of a project made with `azu new --frontend`: generate it with the built CLI, install its
# shards and node packages, build the assets with the real Vite, compile and boot the app, and ask it for its
# welcome page the way a browser and the Inertia client do. An Inertia project also gets `azu generate scaffold
# --inertia` and its CRUD is driven as the client drives it.
#
# Usage: scripts/e2e_frontend_app.sh [vite|inertia-react|inertia-vue|inertia-svelte]   (default: inertia-react)
# Needs: crystal, shards, node 22+, npm, curl.
#        E2E_AZU_BRANCH  pin the generated project's azu to this branch instead of the release its shard.yml
#                        requires (needed until the azu release with azu/vite and azu/inertia exists)
#        E2E_PORT        the port the app listens on (default 4190)
set -eu

FRONTEND="${1:-inertia-react}"
PORT="${E2E_PORT:-4190}"
NAME="e2e_frontend"
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
AZU_BIN="$REPO_ROOT/bin/azu"
WORK="$(mktemp -d)"
APP_PID=""

fail() { echo "FAIL: $*" >&2; [ -f "$WORK/$NAME/app.log" ] && tail -20 "$WORK/$NAME/app.log" >&2; exit 1; }
step() { echo "==> $*"; }
cleanup() { [ -n "$APP_PID" ] && kill "$APP_PID" 2>/dev/null || true; rm -rf "$WORK"; }
trap cleanup EXIT INT TERM

[ -x "$AZU_BIN" ] || fail "build the CLI first (shards build)"
unset CSRF_SECRET SESSION_SECRET INERTIA_SECRET DATABASE_URL CRYSTAL_ENV

step "azu new $NAME --frontend $FRONTEND"
cd "$WORK"
"$AZU_BIN" new "$NAME" --frontend "$FRONTEND" --author "E2E" --email e2e@example.com --no-git --yes --ui plain >new.log 2>&1 || true
cd "$NAME" || fail "the project was not generated: $(tail -5 "$WORK/new.log")"

if [ -n "${E2E_AZU_BRANCH:-}" ]; then
  awk -v ref="$E2E_AZU_BRANCH" '/^    github: azutoolkit\/azu$/ { print; print "    branch: " ref; skip = 1; next } skip && /^    version:/ { skip = 0; next } { skip = 0; print }' shard.yml >shard.yml.new && mv shard.yml.new shard.yml
  grep -q "branch: $E2E_AZU_BRANCH" shard.yml || fail "could not pin azu to $E2E_AZU_BRANCH in shard.yml"
fi

case "$FRONTEND" in
inertia-*)
  step "azu generate scaffold Post --inertia"
  AZU_UI=plain "$AZU_BIN" generate scaffold Post title:string body:text published:bool --inertia >scaffold.log 2>&1 || fail "the scaffold: $(tail -5 scaffold.log)"
  [ -f "frontend/pages/Posts/Index.$(ls frontend/pages/Welcome | sed 's/.*\.//')" ] || fail "the scaffold wrote no page component"
  ;;
esac

step "shards install"
shards install >shards.log 2>&1 || fail "shards install: $(tail -5 shards.log)"

step "npm install && npm run build"
npm install >npm.log 2>&1 || fail "npm install: $(tail -5 npm.log)"
npm run build >build.log 2>&1 || fail "vite build: $(tail -10 build.log)"
[ -f public/build/.vite/manifest.json ] || fail "the build wrote no manifest"
[ ! -e public/hot ] || fail "a build must not leave public/hot"

case "$FRONTEND" in
inertia-*)
  step "azu db:setup"
  AZU_UI=plain "$AZU_BIN" db:setup >db.log 2>&1 || fail "db:setup: $(tail -8 db.log)"
  ;;
esac

step "compile and boot"
mkdir -p bin
crystal build src/server.cr -o bin/app >compile.log 2>&1 || fail "the app does not compile: $(tail -20 compile.log)"
PORT="$PORT" ./bin/app >app.log 2>&1 &
APP_PID=$!
tries=0
until curl -fsS -o /dev/null "http://127.0.0.1:$PORT/health" 2>/dev/null; do
  tries=$((tries + 1))
  [ "$tries" -lt 50 ] || fail "the app did not answer /health"
  kill -0 "$APP_PID" 2>/dev/null || fail "the app stopped"
  sleep 0.2
done

BASE="http://127.0.0.1:$PORT"
step "the page loads the built assets"
curl -fsS "$BASE/" >page.html || fail "GET / failed"
asset="$(grep -o '/build/assets/[^"]*\.js' page.html | head -1)"
[ -n "$asset" ] || fail "the page names no built script: $(head -20 page.html)"
grep -q '/build/assets/[^"]*\.css' page.html || fail "the page names no built style sheet"
grep -q 'nonce=' page.html && fail "the asset tags carry a nonce nobody asked for"
curl -fsS -o /dev/null "$BASE$asset" || fail "the built script $asset is not served"

case "$FRONTEND" in
inertia-*)
  step "a first visit carries the page for the Inertia client"
  grep -q '<script data-page="app" type="application/json">{"component":"Welcome/Index"' page.html || fail "no Inertia page in the first visit"
  grep -q '<div id="app"></div>' page.html || fail "no root element"
  grep -q '<meta name="csrf-token" content="[^"]' page.html || fail "the root template has no CSRF token"

  step "the Inertia client gets the page as JSON"
  version="$(sed -n 's/.*"version":"\([^"]*\)".*/\1/p' page.html | head -1)"
  [ -n "$version" ] || fail "the page has no version"
  curl -fsS -D headers.txt -H "X-Inertia: true" -H "X-Inertia-Version: $version" "$BASE/" >page.json || fail "the Inertia visit failed"
  grep -qi '^x-inertia: true' headers.txt || fail "no X-Inertia header in the answer"
  grep -q '"component":"Welcome/Index"' page.json || fail "the JSON page names no component: $(cat page.json)"
  grep -q '"errors":{}' page.json || fail "props.errors is not an object"

  step "a client on another build is told to reload"
  status="$(curl -s -o /dev/null -w '%{http_code}' -H "X-Inertia: true" -H "X-Inertia-Version: stale" "$BASE/")"
  [ "$status" = 409 ] || fail "a stale version got $status, not 409"

  step "the scaffold: create, refuse, list, update, delete as the Inertia client does"
  curl -fsS -c jar -o /dev/null "$BASE/posts/new"
  token="$(curl -fsS -b jar -c jar "$BASE/posts/new" | sed -n 's/.*<meta name="csrf-token" content="\([^"]*\)".*/\1/p' | head -1)"
  [ -n "$token" ] || fail "the form page has no CSRF token"
  visit() { # METHOD PATH JSON -> status, headers in headers.txt
    curl -s -o body.txt -D headers.txt -w '%{http_code}' -b jar -c jar -X "$1" -H "X-Inertia: true" -H "X-Inertia-Version: $version" \
      -H "X-CSRF-TOKEN: $token" -H "Content-Type: application/json" -H "Referer: $BASE/posts/new" -d "$3" "$BASE$2"
  }
  status="$(visit POST /posts '{"title":"","body":"B","published":false}')"
  [ "$status" = 303 ] && grep -qi '^location: /posts/new' headers.txt || fail "an invalid post got $status: $(cat headers.txt body.txt)"
  curl -fsS -b jar -c jar -H "X-Inertia: true" -H "X-Inertia-Version: $version" "$BASE/posts/new" >page.json
  grep -q '"errors":{"title":' page.json || fail "the form page has no error for the title: $(cat page.json)"
  status="$(visit POST /posts '{"title":"First","body":"B","published":true}')"
  [ "$status" = 303 ] && grep -qi '^location: /posts/1' headers.txt || fail "a valid post got $status: $(cat headers.txt body.txt)"
  curl -fsS -H "X-Inertia: true" -H "X-Inertia-Version: $version" "$BASE/posts" >page.json
  grep -q '"component":"Posts/Index"' page.json && grep -q '"title":"First"' page.json || fail "the index does not list the post: $(cat page.json)"
  status="$(visit PATCH /posts/1 '{"title":"Second"}')"
  [ "$status" = 303 ] || fail "the update got $status: $(cat body.txt)"
  curl -fsS -H "X-Inertia: true" -H "X-Inertia-Version: $version" "$BASE/posts/1" | grep -q '"title":"Second"' || fail "the update was not saved"
  status="$(visit DELETE /posts/1 '{"id":1}')"
  [ "$status" = 303 ] || fail "the delete got $status: $(cat body.txt)"
  curl -fsS -H "X-Inertia: true" -H "X-Inertia-Version: $version" "$BASE/posts" | grep -q '"records":\[\]' || fail "the post was not deleted"
  ;;
*)
  grep -q '<h1' page.html || fail "the welcome page did not render"
  ;;
esac

echo "PASS: $FRONTEND"
