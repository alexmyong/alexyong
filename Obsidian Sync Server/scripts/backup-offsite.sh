#!/bin/bash
# Runs hourly on the Pi (backup-offsite.timer):
# 1. Once a day, snapshots the Obsidian sync database (CouchDB) into
#    ~/obsidian-livesync-backups, keeping the newest 14 snapshots.
# 2. Once a day, mirrors ~/Obsidian Backups and ~/obsidian-livesync-backups to the
#    Mac mini (~/pi-backups), so the backups also live on a second machine.
#    If the mini is asleep or offline it tries again next hour.
set -uo pipefail

HOME_DIR=/home/alex
SNAPSHOTS="$HOME_DIR/obsidian-livesync-backups"
KEEP=14
TODAY="$(date +%F)"
STATE=/var/lib/backup-offsite
mkdir -p "$STATE" "$SNAPSHOTS"

log() { echo "$*"; }

if [ ! -d "$SNAPSHOTS/couchdb-data-$TODAY" ]; then
  # CouchDB only ever appends to its files, so copying them while it runs is safe.
  cp -a "$HOME_DIR/obsidian-livesync/data" "$SNAPSHOTS/.couchdb-data-in-progress" \
    && mv "$SNAPSHOTS/.couchdb-data-in-progress" "$SNAPSHOTS/couchdb-data-$TODAY" \
    && chown -R alex:alex "$SNAPSHOTS/couchdb-data-$TODAY" \
    && log "snapshot couchdb-data-$TODAY made" \
    || { log "FAILED: database snapshot"; rm -rf "$SNAPSHOTS/.couchdb-data-in-progress"; }
  ls -1d "$SNAPSHOTS"/couchdb-data-20* 2>/dev/null | head -n -"$KEEP" | while read -r old; do
    rm -rf -- "$old" && log "removed old snapshot $(basename "$old")"
  done
fi
chown alex:alex "$SNAPSHOTS"

[ "$(cat "$STATE/last-mirror" 2>/dev/null)" = "$TODAY" ] && exit 0

if runuser -u alex -- rsync -aH --delete -e "ssh -o BatchMode=yes -o ConnectTimeout=15" \
    "$HOME_DIR/Obsidian Backups" "$SNAPSHOTS" macmini:pi-backups/; then
  echo "$TODAY" > "$STATE/last-mirror"
  log "mirrored backups to the Mac mini"
else
  log "mini not reachable or copy failed; will retry next hour"
fi
