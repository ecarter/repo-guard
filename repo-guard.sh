#!/bin/bash
# repo-guard: daily integrity check of every git repository one level under
# each root: the lines of ~/.config/repo-guard/roots (~ allowed, # comments),
# or ~/src when that file is missing.
#
#   repo-guard.sh                  what the LaunchAgent runs
#   repo-guard.sh <root>...        check other roots (the self-test uses this)
#
# For each repository directory (a .git directory or a worktree's .git file):
#   - HEAD resolves to a commit and its tree exists (an unborn HEAD in a repo
#     with no commits is fine)
#   - every branch tip passes `git rev-parse --verify` and `git cat-file -e`
#     on its commit and tree
#   - `git fsck --connectivity-only` passes, once per object store, so the
#     worktrees of one repository are not fscked four times
# Any failure sends one notification and exits 1.
#
# Why: a repository once lost its main pack file and nothing noticed for a
# week. Time Machine kept about 3 days, so four unpushed branches lost 71
# commits. A daily check finds the next one while a backup still has it.
#
# Never writes to a repository: no gc, no fetch, and GIT_NO_LAZY_FETCH stops
# a partial clone from reaching the network for a missing object.
# Avoids ~/Documents: iCloud dataless files there hang launchd jobs.
set -u

GIT=/usr/bin/git
CONFIG=${REPO_GUARD_CONFIG:-$HOME/.config/repo-guard}
# Notifier: a command that takes the message as its one argument. REPO_GUARD_NOTIFY,
# else the first line of $CONFIG/notify, else a macOS notification.
NOTIFY=${REPO_GUARD_NOTIFY:-$(/usr/bin/head -n1 "$CONFIG/notify" 2>/dev/null)}
notify() {
  if [ -n "$NOTIFY" ]; then "$NOTIFY" "$1"; return; fi
  /usr/bin/osascript -e 'on run argv' -e 'display notification (item 1 of argv) with title "repo-guard"' \
    -e 'end run' "$1" >/dev/null
}
STEP_TIMEOUT=${REPO_GUARD_TIMEOUT:-900}   # seconds per git command
export GIT_NO_LAZY_FETCH=1 GIT_TERMINAL_PROMPT=0 GIT_OPTIONAL_LOCKS=0
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

if [ $# -gt 0 ]; then
  ROOTS=("$@")
elif [ -s "$CONFIG/roots" ]; then
  ROOTS=()
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in ''|'#'*) continue ;; esac
    ROOTS+=("${line/#\~/$HOME}")
  done < "$CONFIG/roots"
else
  ROOTS=("$HOME/src")
fi

# Run a command with a time limit; perl's alarm survives the exec.
limit() { /usr/bin/nice -n 10 /usr/bin/perl -e 'alarm shift; exec @ARGV or exit 127' "$STEP_TIMEOUT" "$@"; }

log() { echo "[repo-guard $(date '+%F %T')] $*"; }

CHECKED=0
FAILS=()
SEEN_STORES=$'\n'

check_repo() {
  local dir=$1 why=() common head ref n=0 sha name out
  common=$(limit $GIT -C "$dir" rev-parse --path-format=absolute --git-common-dir 2>&1) ||
    { FAILS+=("$dir: not a readable repository ($common)"); return; }

  # HEAD. An unborn branch is fine only when its ref really does not exist.
  if ! limit $GIT -C "$dir" rev-parse -q --verify 'HEAD^{commit}' >/dev/null 2>&1; then
    ref=$(limit $GIT -C "$dir" symbolic-ref -q HEAD 2>/dev/null)
    # %(refname) never reads the object: the default format skips refs whose
    # object is missing, which would make a broken repo look empty.
    if [ -n "$ref" ] && [ -z "$(limit $GIT -C "$dir" for-each-ref --count=1 --format='%(refname)' refs/heads 2>/dev/null)" ]; then
      :  # no commits yet
    else
      why+=("HEAD does not resolve to a commit")
    fi
  elif ! limit $GIT -C "$dir" cat-file -e 'HEAD^{tree}' 2>/dev/null; then
    why+=("HEAD's tree is missing")
  fi

  # Every branch tip, commit and tree.
  while read -r sha name; do
    [ -n "$sha" ] || continue
    n=$((n + 1))
    if ! limit $GIT -C "$dir" rev-parse -q --verify "$sha^{commit}" >/dev/null 2>&1 ||
       ! limit $GIT -C "$dir" cat-file -e "$sha^{commit}" 2>/dev/null ||
       ! limit $GIT -C "$dir" cat-file -e "$sha^{tree}" 2>/dev/null; then
      why+=("branch $name ($sha) is unreadable")
    fi
  done < <(limit $GIT -C "$dir" for-each-ref --format='%(objectname) %(refname:short)' refs/heads 2>/dev/null)

  # Connectivity, once per object store.
  case "$SEEN_STORES" in
    *$'\n'"$common"$'\n'*) ;;
    *)
      SEEN_STORES+="$common"$'\n'
      if ! out=$(limit $GIT -C "$dir" fsck --connectivity-only --no-dangling --no-progress 2>&1); then
        why+=("fsck --connectivity-only failed: $(echo "$out" | grep -vE '^(dangling|Checking)' | head -2 | tr '\n' ' ' | cut -c1-200)")
      fi
      ;;
  esac

  CHECKED=$((CHECKED + 1))
  if [ ${#why[@]} -gt 0 ]; then
    local IFS='; '
    FAILS+=("$dir: ${why[*]}")
    log "FAIL $dir: ${why[*]}"
  else
    log "ok   $dir ($n branches)"
  fi
}

START=$(date +%s)
for root in "${ROOTS[@]}"; do
  case "$root" in "$HOME/Documents"|"$HOME/Documents/"*) log "skipping $root (iCloud)"; continue ;; esac
  [ -d "$root" ] || { FAILS+=("$root: root folder is missing"); continue; }
  for d in "$root"/*/; do
    d=${d%/}
    [ -e "$d/.git" ] || continue
    case "$(cd "$d" && pwd -P)" in "$HOME/Documents"*) log "skipping $d (resolves into ~/Documents)"; continue ;; esac
    check_repo "$d"
  done
done

SECS=$(( $(date +%s) - START ))
if [ ${#FAILS[@]} -gt 0 ]; then
  log "FAILED: ${#FAILS[@]} problem(s) in $CHECKED repositories checked (${SECS}s)"
  MSG="Repo guard FAILED: ${#FAILS[@]} problem(s) across $CHECKED repos. Back up before any git write; see ~/Library/Logs/repo-guard/repo-guard.log"
  for f in "${FAILS[@]}"; do MSG+=$'\n'"- ${f/#$HOME/~}"; done
  [ -z "$NOTIFY" ] || [ -x "$NOTIFY" ] || [ "$NOTIFY" = echo ] || log "notifier $NOTIFY is missing"
  notify "$MSG"
  exit 1
fi
if [ "$CHECKED" -eq 0 ]; then
  log "FAILED: no repositories found under ${ROOTS[*]}"
  notify "Repo guard FAILED: found no repositories under ${ROOTS[*]/#$HOME/~}"
  exit 1
fi
log "all $CHECKED repositories ok (${SECS}s)"
exit 0
