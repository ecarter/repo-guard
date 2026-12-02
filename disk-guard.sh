#!/bin/bash
# disk-guard: hourly free-space check on the home volume.
#
# Below 15 GiB free, Time Machine's LocalThinning purges local snapshots and
# hourly backups fail, and builds start hitting ENOSPC. The week a
# repository lost its pack file (see repo-guard.sh) the disk was in that state.
#
# Notifies once when free space drops below the floor and once when it
# recovers past floor + 1 GiB, not every hour. Exits 1 while below the
# floor, so a launchd monitor shows it failing until there is room again.
#
#   disk-guard.sh                  what the LaunchAgent runs
#   DISK_GUARD_FLOOR_GB=20 disk-guard.sh
set -u
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

CONFIG=${REPO_GUARD_CONFIG:-$HOME/.config/repo-guard}
# Notifier: a command that takes the message as its one argument. DISK_GUARD_NOTIFY,
# else the first line of $CONFIG/notify, else a macOS notification.
NOTIFY=${DISK_GUARD_NOTIFY:-$(/usr/bin/head -n1 "$CONFIG/notify" 2>/dev/null)}
notify() {
  if [ -n "$NOTIFY" ]; then "$NOTIFY" "$1"; return; fi
  /usr/bin/osascript -e 'on run argv' -e 'display notification (item 1 of argv) with title "disk-guard"' \
    -e 'end run' "$1" >/dev/null
}
FLOOR=${DISK_GUARD_FLOOR_GB:-15}
STATE=${DISK_GUARD_STATE:-$HOME/Library/Logs/repo-guard/disk-state}
mkdir -p "$(dirname "$STATE")"

KB=$(df -k "$HOME" | awk 'NR==2 {print $4}')
[ -n "$KB" ] || { notify "Disk guard FAILED: could not read free space for $HOME"; exit 1; }
GB10=$(( KB * 10 / 1048576 ))              # free GiB, one decimal, as an integer x10
FREE="$((GB10 / 10)).$((GB10 % 10))"
PREV=$(cat "$STATE" 2>/dev/null || echo ok)
echo "[disk-guard $(date '+%F %T')] $FREE GiB free (floor $FLOOR, was $PREV)"

if [ "$GB10" -lt $((FLOOR * 10)) ]; then
  if [ "$PREV" != low ]; then
    notify "Disk guard: $FREE GiB free on the internal disk, below the $FLOOR GiB floor. Time Machine thins its snapshots below this."
    echo low > "$STATE"
  fi
  exit 1
fi
if [ "$PREV" = low ] && [ "$GB10" -ge $(((FLOOR + 1) * 10)) ]; then
  notify "Disk guard: back to $FREE GiB free."
  echo ok > "$STATE"
fi
exit 0
