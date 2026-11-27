# sqlsafe

**Scheduled, verified, off-site SQL database backups for Linux servers - configured with one `.env` file.**

sqlsafe dumps your MySQL/MariaDB or PostgreSQL databases, compresses (and optionally encrypts) them,
uploads them to one or more storages, cleans up old backups and tells you how it went:

```
🟢 Backup OK – web-01 – 27.11.2026 morning (7.9M)
🔴 Backup FAILED – web-01 – 27.11.2026 evening: [dropbox] upload failed: dropbox: upload of /backups/... failed (HTTP 401)
```

It is plain bash + standard tools (`curl`, `gzip`, the database clients). No daemon, no runtime to install.
Use it as a **CLI** (`sqlsafe run`) or **source it as a library** in your own scripts (see [docs/sdk.md](docs/sdk.md)).

## Features

| | |
|---|---|
| **Databases** | MySQL, MariaDB, PostgreSQL - all databases in one file, or one file per database |
| **Storage** | Dropbox (API, chunked uploads for big dumps), SSH/SFTP server, any [rclone](https://rclone.org) remote (S3, B2, Google Drive, OneDrive, ...), local directory / NAS mount - several at once |
| **Safety** | consistent dumps (`--single-transaction`), atomic writes (`.part` + rename), size sanity check, lock against parallel runs, secrets never on the command line |
| **Compression / encryption** | gzip, zstd or none · optional GPG (passphrase or public key) |
| **Retention** | local and per storage (`*_RETENTION_DAYS`) |
| **Notifications** | email via SMTP (Gmail works, no mail server needed), webhooks (Slack, Discord, Teams, JSON) - 🟢 / 🔴 subjects with the failure reason |
| **Naming** | `DD.MM.YYYY_1` (morning) / `DD.MM.YYYY_2` (evening) by default, fully configurable |
| **Scheduling** | `sqlsafe cron install` with time-zone support |
| **Extensible** | hooks, plugin directory for custom storage / notifier / database drivers |

## Quick start

```bash
git clone <repo-url> sqlsafe && cd sqlsafe
sudo ./install.sh                       # -> /opt/sqlsafe, /usr/local/bin/sqlsafe, /etc/sqlsafe/sqlsafe.env
sudo $EDITOR /etc/sqlsafe/sqlsafe.env   # database, storage, notifications
sudo sqlsafe check                      # validates config, tests DB + storage connections
sudo sqlsafe notify-test                # sends a 🧪 test notification
sudo sqlsafe run                        # first backup
sudo sqlsafe cron install               # schedule (default 04:00 and 23:00)
```

Requirements: Linux, bash ≥ 4, `curl`, `gzip`, and the client tools of your database
(`mysqldump`/`mariadb-dump` + `mysql`, or `pg_dump`/`pg_dumpall` + `psql`).
Optional: `zstd`, `gpg`, `rclone`, `ssh`, `python3` (Dropbox retention).

## Configuration

Everything is set in a dotenv file. sqlsafe looks for it in this order:
`--env FILE` → `$SQLSAFE_ENV` → `./.env` → `/etc/sqlsafe/sqlsafe.env`.
The file is parsed, never executed. Variables already set in the environment take precedence.

[`.env.example`](.env.example) documents every option; the full reference is in
[docs/configuration.md](docs/configuration.md). A minimal Dropbox + Gmail setup:

```dotenv
SQLSAFE_TZ=Europe/Ljubljana
SQLSAFE_DB_ENGINE=mysql
SQLSAFE_DB_USER=root
SQLSAFE_DB_PASSWORD="secret"

SQLSAFE_STORAGE=dropbox
SQLSAFE_DROPBOX_APP_KEY=xxxxxxxx
SQLSAFE_DROPBOX_APP_SECRET=xxxxxxxx
SQLSAFE_DROPBOX_REFRESH_TOKEN=xxxxxxxx      # sqlsafe dropbox-auth --write
SQLSAFE_DROPBOX_RETENTION_DAYS=30

SQLSAFE_NOTIFY=email
SQLSAFE_NOTIFY_ON=always
SQLSAFE_SMTP_URL=smtps://smtp.gmail.com:465
SQLSAFE_SMTP_USER=you@gmail.com
SQLSAFE_SMTP_PASSWORD="gmail app password"
SQLSAFE_MAIL_TO=you@gmail.com

SQLSAFE_SCHEDULE="0 4,23 * * *"
```

### Dropbox setup

1. Create an app at <https://www.dropbox.com/developers/apps> (Scoped access, App folder or Full Dropbox),
   enable the `files.content.write` and `files.content.read` permissions.
2. Put the **App key** and **App secret** into the env file.
3. Run `sudo sqlsafe dropbox-auth --write`, open the printed URL, click *Allow*, paste the code.
   The permanent refresh token is saved to the env file. (Access tokens from the App Console expire after 4 hours -
   do not use them for scheduled backups.)

## Commands

```
sqlsafe run                     run one backup now
sqlsafe check                   validate config, test DB / storage connections
sqlsafe config                  print the effective configuration (secrets masked)
sqlsafe list                    list local backups
sqlsafe restore FILE [--yes]    restore a backup file (.sql, .gz, .zst, .gpg) into the database
sqlsafe notify-test             send a test notification
sqlsafe dropbox-auth [--write]  obtain a permanent Dropbox refresh token
sqlsafe cron install|remove|show
```

Global options: `--env FILE`, `-q/--quiet`. Exit code is `0` on success, `1` on failure.

## How a run works

1. Validate config, take a lock (`flock`), compute the folder name (e.g. `27.11.2026_1`).
2. Dump → compress → encrypt into `SQLSAFE_BACKUP_DIR/<folder>/<name>.sql.gz.part`, check size, rename.
3. Upload every file to every storage in `SQLSAFE_STORAGE` (`<root>/<folder>/<name>.sql.gz`).
   A failing storage does not stop the others - but the run is reported as failed.
4. Apply retention per storage and locally.
5. Notify (`SQLSAFE_NOTIFY_ON=always|failure|never`), including the run log.

Re-running in the same slot overwrites that slot's backup instead of creating duplicates.

## Restore

```bash
sqlsafe list
sqlsafe restore /var/backups/sqlsafe/27.11.2026_1/all_databases.sql.gz
```

For files in Dropbox / S3 / SSH: download the file first, then `sqlsafe restore FILE`.
Encrypted files need the same `SQLSAFE_GPG_PASSPHRASE_FILE` (or the private key).
**Test a restore regularly** - e.g. into a throw-away Docker container.

## Use as a dependency / SDK

```bash
# vendored as a git submodule
git submodule add <repo-url> vendor/sqlsafe
```

```bash
#!/usr/bin/env bash
source vendor/sqlsafe/lib/sqlsafe.sh
sqlsafe_init ./backup.env
SQLSAFE_DUMP_MODE=per-db            # override anything in code
if sqlsafe_run; then
  echo "uploaded ${#SQLSAFE_RESULT_FILES[@]} file(s) to $SQLSAFE_RESULT_FOLDER"
fi
```

Write your own storage, notifier or database driver by defining a few functions - see
[docs/sdk.md](docs/sdk.md) and [examples/plugins](examples/plugins).

## Security notes

- `chmod 600` the env file (sqlsafe warns otherwise). It contains database and API credentials.
- Passwords and tokens are passed through private temp files / file descriptors, never as command arguments
  (invisible in `ps`). Temp files are removed after each run.
- Use a dedicated read-only database user where possible:
  `GRANT SELECT, SHOW VIEW, TRIGGER, LOCK TABLES, EVENT, PROCESS ON *.* TO 'backup'@'localhost'`.
- Consider `SQLSAFE_ENCRYPT=gpg` when backups leave the server.

## Development

```bash
make test-docker   # shellcheck + unit + integration tests (MariaDB, PostgreSQL, sshd, rclone, gpg) in Docker
make test-unit     # unit tests only (Linux)
make lint          # shellcheck
```

Project layout:

```
bin/sqlsafe              CLI
lib/sqlsafe.sh           library entry point (source this)
lib/sqlsafe/*.sh         core, config, naming, pipeline, run, notify, cron
lib/sqlsafe/db/          mysql, postgres drivers
lib/sqlsafe/storage/     dropbox, ssh, rclone, dir drivers
lib/sqlsafe/notify/      email, webhook drivers
tests/                   unit tests, integration tests, docker-compose test environment
examples/                systemd units, plugin example
```

## License

MIT - see [LICENSE](LICENSE).
