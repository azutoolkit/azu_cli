#!/bin/sh
# Builds the archive a release carries for this system: OUT/azu-<linux|darwin>-<x86_64|arm64>.tar.gz, holding the azu
# binary, its man page and the licence. `azu update` downloads it (src/azu_cli/self_update). The binary must run on a
# machine without Crystal or its libraries, so the build fails when it is linked to anything the system does not have.
#
# Usage: scripts/build_release_binary.sh OUT [VERSION]     VERSION: fail unless the binary says it is this one
#
# Linux: run it in crystallang/crystal:<version>-alpine, whose musl and static libraries make a binary for every
# distribution. macOS: it needs Homebrew's crystal, openssl@3, libyaml, pcre2 and bdw-gc.
set -eu

out=${1:?usage: $0 OUT [VERSION]}
expected=${2:-}
cd "$(dirname "$0")/.."

case "$(uname -s)" in
  Linux) os=linux ;;
  Darwin) os=darwin ;;
  *) echo "no release binary for $(uname -s)" >&2; exit 1 ;;
esac
case "$(uname -m)" in
  x86_64) cpu=x86_64 ;;
  arm64 | aarch64) cpu=arm64 ;;
  *) echo "no release binary for $(uname -m)" >&2; exit 1 ;;
esac

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$out" "$work/static"
shards install --production

if [ "$os" = linux ]; then
  crystal build src/azu_cli.cr -o "$work/azu" --no-debug --static
  strip "$work/azu"
  linked=$(readelf -d "$work/azu" | grep NEEDED || true)
else
  # The linker takes the first directory that has a library, and there is no .dylib in this one.
  for formula in openssl@3 libyaml pcre2 bdw-gc; do
    ln -s "$(brew --prefix "$formula")"/lib/*.a "$work/static/"
  done
  crystal build src/azu_cli.cr -o "$work/azu" --no-debug --link-flags "-L$work/static"
  linked=$(otool -L "$work/azu" | tail -n +2 | grep -vE '^[[:space:]]+(/usr/lib/|/System/)' || true)
fi
if [ -n "$linked" ]; then
  echo "the binary needs libraries a user may not have:" >&2
  echo "$linked" >&2
  exit 1
fi

said=$(cd "$work" && AZU_UI=plain ./azu version | sed -n 's/^Azu CLI v//p')
if [ -n "$expected" ] && [ "$said" != "$expected" ]; then
  echo "the binary says it is $said, not $expected" >&2
  exit 1
fi

cp docs/man/azu.1 LICENSE "$work/"
archive="azu-$os-$cpu.tar.gz"
tar -czf "$out/$archive" -C "$work" azu azu.1 LICENSE
echo "$out/$archive: azu $said"
