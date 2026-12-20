# unraid-cache-mover
  Plugin to move playing Media Files from array disks to a pool device in user Share
  while watching and keep them there by rules, incl. live switching in background.

This is a fork of [alturismo/unraid-cache-mover](https://github.com/alturismo/unraid-cache-mover)
with safety, performance and cleaner fixes (see [Changes in this fork](#changes-in-this-fork)).

## Installation
Plugins > Install Plugin
```
https://raw.githubusercontent.com/lasyan3/unraid-cache-mover/main/cache-mover.plg
```
Installing over the original plugin keeps your settings (`/boot/config/plugins/cache-mover/cachemoversettings`).
Do **not** uninstall the original first: uninstalling deletes that folder, settings included.

## Usage
Once setted up, Media Files from Array disks (HDD) are copied to a pool ssd while they are played.

The played file is copied first, then the playback is switched, then the rest of the folder
(subs, next episodes, the whole season) is copied once every played file is cached.

The plugin can either (switch mode options):
1) `switch` - Live switch internally to cache (/mnt/user/... access is mandatory for Media Server, Players, ...)
2) `close` - Hard cut file access internally. Player will stall and you will know when to stop/start - Pool reading will then be active now.
3) `nothing` - Do nothing. You have to manually know when you want to stop/start to use pool instead array disks.

The switch only happens when the copy succeeded and is complete, and when the file descriptor still
points to the played file right before switching. The read position is kept. If anything is not right,
the switch is skipped and playback simply continues from the array disk.

### Modes
- regular (Media Server Mode empty): looks for media files opened read only on `/mnt/disk*`
- `only`: asks the Media Server (plex, emby, jelly, jelly12) what is played
- `multi`: both

Every played file is handled on each run, a file must still be played after `Waiting time` seconds.
Files opened for writing (downloads, imports) are skipped.

### Preparation
step by step through the setup options
mover tuning exclusions are builtin, if not in use, consider your mover settings (files get moved back ...)
```
Settings --> Cache Mover
```

Notes on some settings:
- `Subfolder Keep Hours Secondary` is a regular expression followed by `/`, like `/TVRIPS` or `/(animes|tv)`
- `Expire Target Dir`: `user0` or empty, never `user` (it includes the pool, the cleaner refuses it)
- `rsync copy command`: `rsync -aht --mkpath` is enough, `-z` is useless for a local copy and
  `--stats` adds about 20 lines to the log for every copy. Copies run with low io priority (ionice).

### Cleaner
Runs on its own cron (Cache Cleaner Cron) or by hand:
```
/usr/local/emhttp/plugins/cache-mover/scripts/cache_mover3
```
For every cached folder older than its keep hours (last access time):
- each pool file with an identical copy (same path, same size) on the array is removed from the pool
  (or moved to the pool recycle folder)
- files only on the pool are left to the regular mover, the folder is untracked
- files that differ from the array copy are reported, the folder stays tracked and is reported on every run

Pool media folders left in the mover tuning list by older versions are tracked again and cleaned.

### Logs
Settings --> Cache Mover --> CACHE MOVER LOG. The logs are read from syslog (enable `syslog`).
`Clear Logs` writes a marker in syslog, only newer lines are shown. Same from a terminal:
```
/usr/local/emhttp/plugins/cache-mover/scripts/cache_logs.sh clear
```

## Changes in this fork
- live switch: re-checked right before gdb, only after a successful and complete copy,
  opened read only, read position kept, result verified
- free space check before copying, rsync exit code checked, low io priority
- pool directories get the owner / mode of the array directories (no more root 755 folders in shares)
- every played file handled per run instead of one, played files first, folders afterwards
- Plex: played file found from the session part (right version for multi version items, works when transcoding)
- no more full disk scan to find the played file in Media Server mode
- multi mode also asks the Media Server when nothing is open on disks
- cleaner: per file comparison instead of rounded `du -sh`, works with folders split across disks,
  exact list handling (removing `Season 1` removed `Season 10` too), access time read before listing,
  empty secondary subfolder no longer matches everything, orphan folders adopted
- Clear Logs button, log page refreshes the logs itself
- Jellyfin 12 API (`jelly12`)

## Release (maintainer)
1. change files under `src/`
2. rebuild the package from `src/`:
   ```
   cd src && { echo ./; find usr | sort; } | tar --owner=0 --group=0 --numeric-owner --no-recursion -T - -cJf ../packages/cache-mover.txz
   ```
3. update `packages/cache-mover.txz.md5`, the `SHA256` and the `version` in `cache-mover.plg`, add a `CHANGES` entry
4. versions must be numeric (`2026.12.20.5`), Unraid does not see `2026.12.20a` as newer
5. after pushing, raw.githubusercontent.com may serve the old `.plg` for up to 5 minutes

## Information
Warning, this plugin can also delete existing files, be aware about your settings and pathes
