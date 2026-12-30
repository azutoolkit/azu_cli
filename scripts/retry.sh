#!/bin/sh
# Runs a command up to three times, for steps that fetch something: a dropped connection should not fail a run on
# master, which takes the change back out.
#   scripts/retry.sh shards install
set -u
for pause in 10 30; do
  "$@" && exit 0
  echo "'$*' failed; again in ${pause}s" >&2
  sleep "$pause"
done
exec "$@"
