#!/bin/sh
# Installs a native app in a system that has nothing of a developer's, and uses it (scripts/native_window.py).
# scripts/e2e_native_app.sh runs this in an empty Ubuntu.
#
# Usage: native_clean_system.sh FIRST.deb SECOND.deb PROGRAM IDENTIFIER     SECOND: a later version with one more migration
set -eu
first=$1 second=$2 program=$3 identifier=$4
here=$(cd "$(dirname "$0")" && pwd)
export DEBIAN_FRONTEND=noninteractive
quiet() { "$@" > /tmp/quiet.log 2>&1 || { tail -30 /tmp/quiet.log; echo "FAILED: $*"; exit 1; }; }

for tool in crystal cargo node; do
  if command -v "$tool" > /dev/null; then echo "FAILED: $tool is installed, so this system is not a clean one"; exit 1; fi
done

quiet apt-get update
quiet apt-get install -y --no-install-recommends "$first"
if ldd "/usr/bin/$program" "/usr/bin/$program-server" | grep "not found"; then
  echo "FAILED: the package does not ask for every library it needs"; exit 1
fi
echo "ok: installed with $(dpkg-query -W -f '${Depends}' "$(dpkg-deb -f "$first" Package)")"

quiet apt-get install -y --no-install-recommends webkit2gtk-driver xvfb dbus python3
use() { python3 "$here/native_window.py" "/usr/bin/$program" "$identifier" "$@"; }
use create "Kept across versions" noport find "Kept across versions" copies 0
quiet apt-get install -y "$second"
use find "Kept across versions" copies 1 create "Written after the update"
use copies 1
quiet apt-get install -y --allow-downgrades "$first"
use refused
