# repo-guard

Two macOS LaunchAgents that catch a damaged git repository within a day, while
a backup still has the missing objects, and warn before the disk gets so full
that Time Machine starts thinning its snapshots.

They were built after a repository lost its main pack file and nothing noticed
for a week. Time Machine kept about 3 days, so four unpushed branches lost 71
commits.

| Script | When | Fails (notification + exit 1) when |
|---|---|---|
| `repo-guard.sh` | daily 07:30 | any repo one level under a root has a HEAD or branch tip whose commit or tree cannot be read, or fails `git fsck --connectivity-only` |
| `disk-guard.sh` | hourly | free space on the home volume is below 15 GiB (alerts once per drop, once on recovery) |

Both run at `Nice 10`, read nothing in `~/Documents` (iCloud dataless files
hang launchd jobs) and write nothing to any repo. Logs:
`~/Library/Logs/repo-guard/`.

## Configure

Both read `~/.config/repo-guard/` (or `$REPO_GUARD_CONFIG`). Every file is optional.

| File | Default | Meaning |
|---|---|---|
| `roots` | `~/src` | One directory per line (`~` allowed, `#` comments). Every repository one level under each is checked. |
| `notify` | macOS notification | A command that takes the message as its one argument, for example a script that sends a chat message. |

`REPO_GUARD_NOTIFY` and `DISK_GUARD_NOTIFY` override `notify` for one run.
`DISK_GUARD_FLOOR_GB` (default 15) and `DISK_GUARD_STATE` set the disk floor
and where the disk guard remembers its last state.

## Install

Keep the repository outside `~/Documents`: TCC stops LaunchAgents reading there.

    for name in repo-guard disk-guard; do
      sed "s#REPO#$PWD#g; s#HOME#$HOME#g" launchd/$name.plist.example \
        > ~/Library/LaunchAgents/local.$name.plist
      launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/local.$name.plist
    done

Run either one now instead of waiting for its schedule:

    launchctl kickstart gui/$(id -u)/local.repo-guard
    launchctl kickstart gui/$(id -u)/local.disk-guard

`RunAtLoad` may not fire disk-guard at bootstrap; the hourly `StartInterval`
does. Kickstart it once after installing to see a reading straight away.

After editing a script, nothing needs reloading: launchd runs the file in
place. After editing a template, write the plist again, then
`launchctl bootout gui/$(id -u)/<label>` and bootstrap it.

## Prove it can fail

    test/prove-it-fails.sh <any small local repo>

Clones the repo twice into a temp dir, deletes one clone's pack file and
checks that the guard exits 1, names the broken clone and passes the other.
`REPO_GUARD_NOTIFY=echo` (or `DISK_GUARD_NOTIFY=echo`) keeps a manual run to
the terminal. A huge `DISK_GUARD_FLOOR_GB` with a scratch `DISK_GUARD_STATE`
tests the disk guard's low and recovered paths without filling the disk.

## If it fires

Do not run any git write in the damaged repo (no gc, fetch --prune,
fsck --lost-found, commit). Copy or move its `.git` aside first, then check
your Time Machine snapshots.

## License

MIT. See [LICENSE](LICENSE).
