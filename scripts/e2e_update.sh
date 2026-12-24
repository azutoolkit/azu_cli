#!/bin/sh
# Updates a real azu binary with a real release archive, without the network: a `curl` of its own on PATH serves the
# files of a local directory in GitHub's place, and refuses any other address.
#
# Usage: scripts/e2e_update.sh OLD_AZU ARCHIVE NEW_VERSION
#   OLD_AZU      an azu binary older than NEW_VERSION
#   ARCHIVE      what scripts/build_release_binary.sh wrote for this system
set -eu

old=${1:?usage: $0 OLD_AZU ARCHIVE NEW_VERSION}
archive=${2:?}
version=${3:?}

root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { echo "ok: $*"; }

export FAKE_RELEASE="$root/release" FAKE_VERSION="$version" TMPDIR="$root/tmp" XDG_STATE_HOME="$root/state"
mkdir -p "$root/fake" "$FAKE_RELEASE" "$TMPDIR" "$root/prefix/bin" "$root/prefix/share/man/man1"
cp "$archive" "$FAKE_RELEASE/"
name=$(basename "$archive")
sum() { if command -v sha256sum >/dev/null; then sha256sum "$@"; else shasum -a 256 "$@"; fi; }
(cd "$FAKE_RELEASE" && sum "$name" > SHA256SUMS)

cat > "$root/fake/curl" <<'CURL'
#!/bin/sh
output=/dev/stdout
for url in "$@"; do :; done
while [ $# -gt 1 ]; do
  [ "$1" = --output ] && output=$2
  shift
done
base=https://github.com/azutoolkit/azu_cli/releases
case "$url" in
  "$base/latest") printf '%s' "$base/tag/v$FAKE_VERSION" ;;
  "$base/download/v$FAKE_VERSION/"*)
    file="$FAKE_RELEASE/${url##*/}"
    [ -f "$file" ] || { printf 404; exit 22; }
    cp "$file" "$output"; printf 200 ;;
  *) echo "unexpected address: $url" >&2; exit 6 ;;
esac
CURL
chmod +x "$root/fake/curl"
export PATH="$root/fake:$PATH"

azu="$root/prefix/bin/azu"
manual="$root/prefix/share/man/man1/azu.1.gz"
cp "$old" "$azu"
echo old | gzip > "$manual"
cd "$root"
says() { "$azu" version | sed -n 's/^Azu CLI v//p'; }
before=$(says)
[ "$before" != "$version" ] || fail "OLD_AZU is $version already"

"$azu" update --check | grep -q "azu $version is available (you have $before)" || fail "--check does not name $version"
[ "$(says)" = "$before" ] || fail "--check changed the binary"
ok "--check"

cp "$FAKE_RELEASE/$name" "$root/good"
echo tampered >> "$FAKE_RELEASE/$name"
if "$azu" update > "$root/log" 2>&1; then fail "a tampered archive was installed"; fi
grep -q "does not match its checksum" "$root/log" || { cat "$root/log"; fail "the checksum is not named"; }
[ "$(says)" = "$before" ] || fail "a tampered archive replaced the binary"
mv "$root/good" "$FAKE_RELEASE/$name"
ok "a tampered archive is refused"

"$azu" update --json > "$root/document"
grep -q '"updated":true,"method":"binary"' "$root/document" || { cat "$root/document"; fail "--json"; }
[ "$(says)" = "$version" ] || fail "the binary says $(says)"
gunzip -c "$manual" | grep -q '^\.TH' || fail "the man page was not updated"
ok "updated $before to $version"

"$azu" update | grep -q "azu $version is the latest release" || fail "a second update has something to do"
[ "$(ls -A "$root/prefix/bin")" = azu ] || fail "left behind: $(ls -A "$root/prefix/bin")"
[ -z "$(ls -A "$TMPDIR")" ] || fail "left behind: $(ls -A "$TMPDIR")"
ok "a second run does nothing, and nothing is left behind"
