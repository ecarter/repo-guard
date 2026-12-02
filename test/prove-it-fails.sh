#!/bin/bash
# Proves repo-guard.sh can fail: builds a scratch root holding one healthy
# clone and one clone whose pack file is deleted (the failure it was built
# for), runs the guard against it with a dry notifier, and checks that
# it exits 1, names the broken repo and passes the healthy one.
#
#   test/prove-it-fails.sh <any small local repo to copy>
set -u
SRC=${1:?usage: prove-it-fails.sh <small local repo>}
HERE=$(cd "$(dirname "$0")/.." && pwd)
ROOT=$(mktemp -d "${TMPDIR:-/tmp}/repo-guard-test.XXXXXX")
trap 'rm -rf "${ROOT:?}"' EXIT

git clone -q --no-hardlinks "$SRC" "$ROOT/good" &&
  git clone -q --no-hardlinks "$SRC" "$ROOT/broken" &&
  git -C "$ROOT/broken" repack -adq || { echo "setup failed"; exit 2; }
rm "$ROOT"/broken/.git/objects/pack/pack-*.pack

OUT=$(REPO_GUARD_NOTIFY=echo "$HERE/repo-guard.sh" "$ROOT" 2>&1); STATUS=$?
ok=1
[ "$STATUS" -eq 1 ] || { echo "FAIL: guard exited $STATUS, expected 1"; ok=0; }
echo "$OUT" | grep -q "FAIL $ROOT/broken: HEAD does not resolve" || { echo "FAIL: broken repo not reported"; ok=0; }
echo "$OUT" | grep -q "ok   $ROOT/good" || { echo "FAIL: healthy repo not passed"; ok=0; }
[ $ok -eq 1 ] && echo "PASS: the guard fails on a missing pack and passes a healthy repo" && exit 0
echo "$OUT"; exit 1
