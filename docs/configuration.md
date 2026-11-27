# Configuration reference

All settings are `SQLSAFE_*` variables in a dotenv file (see [`.env.example`](../.env.example)).

**File lookup:** `--env FILE` → `$SQLSAFE_ENV` → `./.env` → `/etc/sqlsafe/sqlsafe.env`.

**Syntax:** `KEY=value`, `KEY="value"` (supports `\"`), `KEY='literal'`, `export KEY=value`, `# comments`,
inline ` # comments` after unquoted values. Nothing is executed or expanded.
Variables already present in the environment win (set `SQLSAFE_ENV_OVERRIDE=1` to let the file win).
Lists accept spaces or commas.

## General

| Variable | Default | Description |
|---|---|---|
| `SQLSAFE_NAME` | short hostname | Name in notifications, `{host}` token, cron file name |
| `SQLSAFE_TZ` | system | Time zone for folder names, slots, cron (`Europe/Ljubljana`) |
| `SQLSAFE_BACKUP_DIR` | `/var/backups/sqlsafe` | Local backup directory (absolute, not `/`) |
| `SQLSAFE_KEEP_DAYS` | `7` | Delete local backups older than N days (`0` = never) |
| `SQLSAFE_LOG_FILE` | `/var/log/sqlsafe.log` | Log file (empty = no log file) |
| `SQLSAFE_LOCK_FILE` | `$XDG_RUNTIME_DIR` or `/tmp` | Lock file to prevent parallel runs |
| `SQLSAFE_MIN_SIZE_BYTES` | `100` | A dump file smaller than this fails the backup |
| `SQLSAFE_PLUGIN_DIR` | - | Directory whose `*.sh` files are sourced (custom drivers, hook functions) |
| `SQLSAFE_QUIET` | `0` | `1` = don't print log lines to stderr (cron sets this) |

## Folder naming

| Variable | Default | Description |
|---|---|---|
| `SQLSAFE_FOLDER_FORMAT` | `{date}_{slot}` | Tokens: `{date}` `{slot}` `{time}` (HH-MM) `{datetime}` (YYYYMMDD-HHMMSS) `{host}`. May contain `/` for sub-folders |
| `SQLSAFE_DATE_FORMAT` | `%d.%m.%Y` | `date` format for `{date}` |
| `SQLSAFE_SLOT_HOURS` | `12` | Hours at which a new slot starts. `12` → before noon = 1, after = 2. Empty = always 1 |
| `SQLSAFE_SLOT_NAMES` | `morning evening` | Names used in notifications (slot 1, 2, ...) |

Two runs in the same slot write to the same folder (the second overwrites the first).
Use `{time}` or `{datetime}` if you want every run kept separately.

## Database

| Variable | Default | Description |
|---|---|---|
| `SQLSAFE_DB_ENGINE` | `mysql` | `mysql` / `mariadb` or `postgres` / `postgresql` |
| `SQLSAFE_DB_HOST` | - | Host (empty = local socket) |
| `SQLSAFE_DB_PORT` | - | Port |
| `SQLSAFE_DB_SOCKET` | - | MySQL socket file / PostgreSQL socket directory |
| `SQLSAFE_DB_USER` | - | User |
| `SQLSAFE_DB_PASSWORD` | - | Password (written to a private temp file, never on argv) |
| `SQLSAFE_DB_DEFAULTS_FILE` | - | MySQL: existing `my.cnf`-style file with `[client]` credentials |
| `SQLSAFE_DB_DATABASES` | `all` | `all` or a list of databases |
| `SQLSAFE_DB_EXCLUDE` | - | Skip these in `per-db` mode. MySQL always skips `information_schema performance_schema sys` |
| `SQLSAFE_DUMP_MODE` | `single` | `single` = one file, `per-db` = one file per database |
| `SQLSAFE_DB_DUMP_OPTS` | MySQL: `--single-transaction --routines --triggers --events` | Options for mysqldump / pg_dump. Set to empty to pass none |
| `SQLSAFE_DB_DUMP_BIN` / `SQLSAFE_DB_CLIENT_BIN` | auto | MySQL: override binary names (e.g. `mariadb-dump`) |
| `SQLSAFE_DB_MAINTENANCE_DB` | `postgres` | PostgreSQL: database used for listing and restores |
| `SQLSAFE_RESTORE_STOP_ON_ERROR` | `0` | PostgreSQL: `1` = stop a restore at the first error |

PostgreSQL with `SQLSAFE_DB_DATABASES=all` and `single` mode uses `pg_dumpall` (includes roles).
Without user/password, the client defaults apply (`~/.my.cnf`, unix-socket auth, `~/.pgpass`, peer auth).

## Compression and encryption

| Variable | Default | Description |
|---|---|---|
| `SQLSAFE_COMPRESS` | `gzip` | `gzip`, `zstd` or `none` |
| `SQLSAFE_COMPRESS_LEVEL` | `6` | Compression level |
| `SQLSAFE_ENCRYPT` | `none` | `none` or `gpg` |
| `SQLSAFE_GPG_PASSPHRASE_FILE` | - | Symmetric AES256 encryption with this passphrase file |
| `SQLSAFE_GPG_RECIPIENT` | - | Public-key encryption for this key (must be in root's keyring) |

## Storage

`SQLSAFE_STORAGE` lists one or more drivers; each backup is uploaded to all of them.
Every driver supports `SQLSAFE_<DRIVER>_RETENTION_DAYS` (empty = keep forever).
Retention only deletes `*.sql*` backup files and then removes empty folders.

### `dropbox`

| Variable | Default | Description |
|---|---|---|
| `SQLSAFE_DROPBOX_APP_KEY` | - | App key (App Console → Settings) |
| `SQLSAFE_DROPBOX_APP_SECRET` | - | App secret |
| `SQLSAFE_DROPBOX_REFRESH_TOKEN` | - | Permanent token from `sqlsafe dropbox-auth` |
| `SQLSAFE_DROPBOX_ACCESS_TOKEN` | - | Short-lived token (testing only, expires after ~4h) |
| `SQLSAFE_DROPBOX_ROOT` | `/backups` | Folder in Dropbox (must not be `/`) |
| `SQLSAFE_DROPBOX_RETENTION_DAYS` | - | Delete backup folders whose newest file is older than N days (needs `python3`; only folders containing only `*.sql*` files) |
| `SQLSAFE_DROPBOX_CHUNK_MB` | `100` | Chunk size for upload sessions (1-150) |
| `SQLSAFE_DROPBOX_SIMPLE_LIMIT_MB` | `150` | Files above this size use a chunked upload session |
| `SQLSAFE_DROPBOX_TIMEOUT` | `900` | Seconds per HTTP request |

### `ssh`

Key-based login to another server. Uses only `ssh` (no rsync/scp), uploads atomically.

| Variable | Default | Description |
|---|---|---|
| `SQLSAFE_SSH_HOST` | - | Server |
| `SQLSAFE_SSH_USER` | current user | Login |
| `SQLSAFE_SSH_PORT` | `22` | Port |
| `SQLSAFE_SSH_PATH` | - | Absolute target directory (not `/`) |
| `SQLSAFE_SSH_KEY` | - | Private key file |
| `SQLSAFE_SSH_OPTS` | `-o StrictHostKeyChecking=accept-new` | Extra ssh options (OpenSSH < 7.6: use `-o StrictHostKeyChecking=no` or pre-seed known_hosts) |
| `SQLSAFE_SSH_RETENTION_DAYS` | - | Remote retention |

### `rclone`

| Variable | Default | Description |
|---|---|---|
| `SQLSAFE_RCLONE_REMOTE` | - | e.g. `s3:bucket/db`, `b2:bucket/db`, `gdrive:backups` |
| `SQLSAFE_RCLONE_CONFIG` | rclone default | Path to `rclone.conf` |
| `SQLSAFE_RCLONE_OPTS` | - | Extra flags |
| `SQLSAFE_RCLONE_RETENTION_DAYS` | - | Remote retention |

### `dir`

| Variable | Default | Description |
|---|---|---|
| `SQLSAFE_DIR_PATH` | - | Absolute directory (NAS mount, second disk) |
| `SQLSAFE_DIR_RETENTION_DAYS` | - | Retention |

## Notifications

| Variable | Default | Description |
|---|---|---|
| `SQLSAFE_NOTIFY` | - | `email`, `webhook` (or both) |
| `SQLSAFE_NOTIFY_ON` | `failure` | `always`, `failure` or `never` |

### `email`

| Variable | Default | Description |
|---|---|---|
| `SQLSAFE_SMTP_URL` | - | `smtps://host:465` (implicit TLS) or `smtp://host:587` (STARTTLS) |
| `SQLSAFE_SMTP_USER` | - | Login (empty for unauthenticated relays) |
| `SQLSAFE_SMTP_PASSWORD` | - | Password; for Gmail an [App Password](https://myaccount.google.com/apppasswords) |
| `SQLSAFE_SMTP_TLS` | `required` | `required`, `try` or `none` |
| `SQLSAFE_MAIL_FROM` | `SQLSAFE_SMTP_USER` | Sender address |
| `SQLSAFE_MAIL_FROM_NAME` | `sqlsafe` | Sender display name |
| `SQLSAFE_MAIL_TO` | - | Recipients, comma separated |

### `webhook`

| Variable | Default | Description |
|---|---|---|
| `SQLSAFE_WEBHOOK_URL` | - | Endpoint |
| `SQLSAFE_WEBHOOK_FORMAT` | `json` | `json`, `slack`, `discord`, `teams` |

`json` payload: `{"status","name","folder","label","size_bytes","subject","body"}`.

## Hooks

Shell commands run with `bash -c`. A non-zero `PRE_RUN` aborts the backup.
Environment: `SQLSAFE_RESULT_STATUS`, `SQLSAFE_RESULT_FOLDER`, `SQLSAFE_BACKUP_DIR`, `SQLSAFE_NAME`,
`SQLSAFE_HOOK_ARG` (dump file for `POST_DUMP`).

| Variable | When |
|---|---|
| `SQLSAFE_HOOK_PRE_RUN` | before dumping |
| `SQLSAFE_HOOK_POST_DUMP` | after each dump file is written |
| `SQLSAFE_HOOK_POST_RUN` | after uploads, before notifications |

## Schedule

| Variable | Default | Description |
|---|---|---|
| `SQLSAFE_SCHEDULE` | `0 4,23 * * *` | Cron expression for `sqlsafe cron install` |
| `SQLSAFE_CRON_USER` | `root` | User in the cron.d entry |

`sqlsafe cron install` writes `/etc/cron.d/sqlsafe-<name>` with `CRON_TZ=$SQLSAFE_TZ`.
`CRON_TZ` is honoured by cronie (RHEL, CentOS, AlmaLinux, Rocky, Fedora, Arch). Debian/Ubuntu cron ignores it and
uses the system time zone - use the systemd timer in [examples/systemd](../examples/systemd) there if you need a
different zone.
