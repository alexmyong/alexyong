#!/bin/bash
# Copies this vault to the Raspberry Pi as plain files, twice a day (8am and 8pm), from whichever Mac
# (the file keeps its old name because the plugin looks it up by name)
# opens Obsidian first. It only reads the vault. Unchanged files are hard-linked to
# the previous backup and take no extra space. Every backup is kept.
# Usage: backup-to-mini.sh <vault path>
set -uo pipefail
export PATH="/usr/bin:/bin:/usr/sbin:/sbin"

VAULT="${1:?vault path required}"
HOST="rpi"
ROOT="${OBSIDIAN_BACKUP_ROOT:-Obsidian Backups}"
ROOT_RSYNC="${ROOT// /\\ }"
LOCK_MAX_MINUTES=60
ALERT_AFTER_DAYS=1
LAST_SUCCESS="$HOME/.local/state/obsidian-backup-last-success"
LAST_ALERT="$HOME/.local/state/obsidian-backup-last-alert"
# Each backup belongs to a slot: 08:00-19:59 is today's 0800, 20:00 onward is today's 2000,
# and before 08:00 still counts as the previous evening's 2000. A slot is only backed up once.
HOUR=$((10#$(date +%H)))
if [ "$HOUR" -ge 20 ]; then SLOT="$(date +%F)_2000"
elif [ "$HOUR" -ge 8 ]; then SLOT="$(date +%F)_0800"
else SLOT="$(date -v-1d +%F)_2000"; fi
SSH_OPTS=(-o BatchMode=yes -o ConnectTimeout=15)

log() { echo "$(date '+%F %T') $*"; }
remote() { ssh "${SSH_OPTS[@]}" "$HOST" "$@"; }

# A single failed try is normal (the Pi or network may be briefly away), so only speak up
# once there has been no successful backup for over a day, and then at most once a day.
fail() {
  log "FAILED: $*"
  mkdir -p "$(dirname "$LAST_SUCCESS")"
  [ -f "$LAST_SUCCESS" ] || date +%s > "$LAST_SUCCESS"
  if [ $(($(date +%s) - $(cat "$LAST_SUCCESS"))) -gt $((ALERT_AFTER_DAYS * 86400)) ] \
     && [ "$(cat "$LAST_ALERT" 2>/dev/null)" != "$(date +%F)" ]; then
    osascript -e "display notification \"No backup to the Raspberry Pi for over a day. See ~/Library/Logs/obsidian-backup.log\" with title \"Obsidian backup\"" || true
    date +%F > "$LAST_ALERT"
  fi
  exit 1
}

count() { find "$1" -type f ! -name .DS_Store | wc -l | tr -d ' '; }

[ -f "$VAULT/.obsidian/app.json" ] || fail "vault not readable at $VAULT"
remote "mkdir -p \"\$HOME/$ROOT\" && chmod 700 \"\$HOME/$ROOT\"" || fail "can't reach $HOST"
remote "test -d \"\$HOME/$ROOT/$SLOT\"" && exit 0

# mkdir is atomic, so only one Mac wins each slot's backup. An old lock means a crashed run.
remote "cd \"\$HOME/$ROOT\" && find .lock -maxdepth 0 -mmin +$LOCK_MAX_MINUTES -exec rmdir {} + 2>/dev/null; mkdir .lock" 2>/dev/null || { log "another backup is running"; exit 0; }
trap 'remote "rmdir \"\$HOME/$ROOT/.lock\"" 2>/dev/null' EXIT

VAULT_COUNT="$(count "$VAULT")"
LATEST_COUNT="$(remote "test -d \"\$HOME/$ROOT/latest/\" && find \"\$HOME/$ROOT/latest/\" -type f ! -name .DS_Store | wc -l | tr -d ' ' || echo 0")" || fail "couldn't read the latest backup"
# A vault that suddenly shrank is more likely a sync problem than real deletions.
[ $((VAULT_COUNT * 2)) -ge "${LATEST_COUNT:-0}" ] || fail "vault has $VAULT_COUNT files but the last backup has $LATEST_COUNT"

log "starting backup $SLOT from $(hostname -s)"
remote "rm -rf \"\$HOME/$ROOT/.in-progress\"" || fail "couldn't clear an old partial backup"

LINK_DEST=()
[ "${LATEST_COUNT:-0}" -gt 0 ] && LINK_DEST=(--link-dest=../latest)

# --whole-file: the Mac's rsync (openrsync) and the Pi's GNU rsync disagree on delta
# transfers, so changed files "failed verification". Sending them whole avoids that.
/usr/bin/rsync -a --whole-file --delete --exclude .DS_Store ${LINK_DEST[@]+"${LINK_DEST[@]}"} \
  -e "ssh -o BatchMode=yes -o ConnectTimeout=15" \
  "$VAULT/" "$HOST:$ROOT_RSYNC/.in-progress/" || fail "copy failed"

COPIED="$(remote "find \"\$HOME/$ROOT/.in-progress\" -type f ! -name .DS_Store | wc -l | tr -d ' '")" || fail "couldn't count the copied files"
[ "$COPIED" -gt 0 ] || fail "nothing was copied"
[ "$COPIED" = "$(count "$VAULT")" ] || log "note: file count changed during the copy, as notes may have been edited"

# Only a complete copy gets a dated name.
remote "cd \"\$HOME/$ROOT\" && mv .in-progress '$SLOT' && ln -sfn '$SLOT' latest" || fail "couldn't finish the backup"

mkdir -p "$(dirname "$LAST_SUCCESS")"
date +%s > "$LAST_SUCCESS"
log "finished backup $SLOT: $COPIED files"
