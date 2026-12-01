# Obsidian Sync Server

The sync server for my Obsidian vault: [Self-hosted LiveSync](https://github.com/vrtmrz/obsidian-livesync) talking to CouchDB in Docker on the same Raspberry Pi 5 as the [Anki server](../Custom%20Anki%20Server/), reached only over [Tailscale](https://tailscale.com). It moved here from the Mac mini on 27 Nov 2026, because the Pi never sleeps and needs no login after a restart.

```
MacBook (Obsidian + LiveSync, E2EE) ──Tailscale HTTPS──▶ Raspberry Pi 5
                                                        └─ tailscale serve :6984 (tailnet only)
                                                           └─ Docker "obsidian-couchdb" 127.0.0.1:5984
                                                              └─ ~/obsidian-livesync/data
```

Notes are encrypted on the device (end-to-end, with scrambled file names), so the server only ever holds unreadable data.

## What's in this folder

| Path | What it is |
|---|---|
| `couchdb/livesync.ini`, `couchdb/cluster.ini` | CouchDB settings, mounted at `/opt/couchdb/etc/local.d` |
| `couchdb/*.env.example` | Templates for the admin and the everyday sync login. The real files are mode 600 on the Pi |
| `scripts/backup-to-mini.sh` | Runs on the Macs (via my Daily Note Filer plugin): copies the vault to the Pi as plain files at 8am and 8pm (the plugin calls it every 10 minutes; a slot already done is skipped). The old name is kept because the plugin looks it up |
| `scripts/backup-offsite.sh` | Runs hourly on the Pi: a daily database snapshot (14 kept), then mirrors all backups to the Mac mini |
| `systemd/backup-offsite.*` | The timer and service for that script |

No real passwords, keys or passphrases are in this repo.

## Setup on the Pi

Docker comes from Debian's own packages and starts at boot:

```bash
sudo apt install docker.io
```

Lay out `~/obsidian-livesync/` (mode 700) with `data/`, `etc/` (the two `.ini` files) and the two `.env` files (mode 600), then start CouchDB, listening on localhost only:

```bash
D=~/obsidian-livesync; sudo docker run -d --name obsidian-couchdb --restart unless-stopped -p 127.0.0.1:5984:5984 --env-file $D/couchdb.env -v $D/data:/opt/couchdb/data -v $D/etc:/opt/couchdb/etc/local.d couchdb:3.4.3
```

Share it on the tailnet over HTTPS (Tailscale provides the certificate):

```bash
sudo tailscale serve --bg --https=6984 http://127.0.0.1:5984
```

The everyday `obsidian-sync` account is an ordinary CouchDB user that is the only member of the `obsidian` database (`_security`), so it can't change server settings. The admin login is for maintenance only.

Backups:

```bash
sudo install -m 755 scripts/backup-offsite.sh /usr/local/bin/
```

```bash
sudo cp systemd/backup-offsite.* /etc/systemd/system/ && sudo systemctl daemon-reload && sudo systemctl enable --now backup-offsite.timer
```

The mirror logs in to the Mac mini as `macmini` with the Pi's own key (`~/.ssh/id_ed25519_macmini`), so that key must be in the mini's `~/.ssh/authorized_keys`.

## In Obsidian

**Settings → Self-hosted LiveSync → Remote Configuration** → wrench icon on the connection: URL `https://rpi.<tailnet>.ts.net:6984`, username `obsidian-sync`, database `obsidian`. New devices are easiest with a Setup URI (**Cmd+P → "Copy settings as a new Setup URI"**); a new device must always **fetch** from the server, never overwrite it.

The full how-to (adding devices, restoring, troubleshooting) is the "LiveSync Setup Guide" note in the vault itself.

## Day-to-day

```bash
sudo docker logs --since 1h obsidian-couchdb
```

```bash
sudo docker restart obsidian-couchdb
```

```bash
systemctl list-timers backup-offsite.timer
```

## Where the backups live

| What | Where |
|---|---|
| Vault copies, 8am and 8pm (plain files, hard-linked) | Pi: `~/Obsidian Backups/<date>_0800` and `_2000`, `latest` → newest |
| Daily database snapshots | Pi: `~/obsidian-livesync-backups/couchdb-data-<date>` |
| Old Mac mini server data and archives | Pi: `~/obsidian-livesync-backups/mac-mini-archive/` |
| Second copy of all of the above | Mac mini: `~/pi-backups/` |

## Resource use

On the Pi 5 (4 cores, 8 GB) CouchDB uses about 80 MB of memory and well under 1% CPU while syncing; the database is about 60 MB. Load average stays under 0.1.

## Gotchas

- **The Pi's Wi-Fi has client isolation,** so Tailscale relays through its London DERP server (about 1 MB/s). Fine for syncing notes; Ethernet would make it direct.
- **rsync from a Mac to a path with a space** ("Obsidian Backups") is awkward with macOS's openrsync. `backup-to-mini.sh` escapes the space; for one-off copies, a `tar` stream over SSH is easier.
- **macOS openrsync → GNU rsync delta transfers fail** with "failed verification" on every changed file. `backup-to-mini.sh` uses `--whole-file` to avoid it.
- **LiveSync stores its settings encrypted** in `data.json`, so the server URL can only be changed in the app, not by editing the file.
