# Using sqlsafe as a library (SDK)

sqlsafe is a set of bash functions with a thin CLI on top. Source `lib/sqlsafe.sh` and call the
same functions the CLI uses - from deploy scripts, maintenance jobs, CI pipelines or your own tools.

## Getting it

```bash
git submodule add <repo-url> vendor/sqlsafe     # pin a tag: cd vendor/sqlsafe && git checkout v0.1.0
# or: download a release tarball / copy lib/ + VERSION into your project
```

Requires bash ≥ 4. Sourcing the library only defines functions and a few `SQLSAFE_*` variables;
it doesn't run anything or change shell options.

## Minimal example

```bash
#!/usr/bin/env bash
source vendor/sqlsafe/lib/sqlsafe.sh

sqlsafe_init /etc/myapp/backup.env    # load .env, apply defaults, load plugins
SQLSAFE_DB_DATABASES="shop crm"       # anything can be overridden in code
SQLSAFE_DUMP_MODE=per-db

if sqlsafe_run; then
  printf 'ok: %s (%s bytes)\n' "$SQLSAFE_RESULT_FOLDER" "$SQLSAFE_RESULT_SIZE"
  printf '  %s\n' "${SQLSAFE_RESULT_FILES[@]}"
else
  printf 'failed: %s\n' "${SQLSAFE_RESULT_ERRORS[@]}" >&2
  exit 1
fi
```

Configuring purely from code (no file) works too: set the variables, then call `sqlsafe_apply_defaults`
instead of `sqlsafe_init`.

## Public API

| Function | Description |
|---|---|
| `sqlsafe_init [FILE]` | Find + load the env file, apply defaults, load plugins |
| `sqlsafe_load_env FILE` | Load a dotenv file (no defaults) |
| `sqlsafe_apply_defaults` | Fill unset variables with defaults, normalise lists |
| `sqlsafe_validate` | Validate config; logs each problem, returns 1 if any |
| `sqlsafe_run` | One complete backup (dump, upload, retention, notify). Returns 0/1 |
| `sqlsafe_db_prepare` | Prepare DB credentials (needed before calling DB driver functions directly) |
| `sqlsafe_targets` | Print `target<TAB>filename` lines that a run would dump |
| `sqlsafe_dump_artifact TARGET FILE` | Dump one target (db name or `__ALL__`) through compress/encrypt into FILE |
| `sqlsafe_decode_stream FILE` | Decrypt + decompress a backup file to stdout |
| `sqlsafe_notify STATUS` | Send a notification (`ok`, `failed`, `test`) to all notifiers |
| `sqlsafe_folder_name`, `sqlsafe_run_label`, `sqlsafe_slot [HOUR]` | Naming helpers |
| `sqlsafe_cron_render BIN ENV` / `sqlsafe_cron_install BIN ENV` | Scheduling |
| `sqlsafe_dropbox_authorize_url`, `sqlsafe_dropbox_exchange_code CODE` | Dropbox OAuth |
| `sqlsafe_info/warn/error MSG` | Logging (stderr + log file + in-memory run log) |
| `sqlsafe_cleanup` | Remove temp files (credential files). `sqlsafe_run` does this itself |

Result variables after `sqlsafe_run`: `SQLSAFE_RESULT_STATUS` (`ok`/`failed`), `SQLSAFE_RESULT_FOLDER`,
`SQLSAFE_RESULT_LABEL`, `SQLSAFE_RESULT_FILES[]`, `SQLSAFE_RESULT_SIZE`, `SQLSAFE_RESULT_ERRORS[]`,
`SQLSAFE_RUN_LOG`.

Functions and variables starting with `sqlsafe__` / `SQLSAFE__` (double underscore) are internal.

## Writing drivers

A driver is a set of functions following a naming convention. Put them in a file in
`SQLSAFE_PLUGIN_DIR` (or define them in your script after sourcing the library) and reference the
driver name in the config.

### Storage driver `<name>`

```bash
sqlsafe_storage_<name>_upload LOCAL_FILE RELATIVE_PATH   # required; RELATIVE_PATH = "<folder>/<file>"
sqlsafe_storage_<name>_validate                          # optional: check config, log errors, return 1
sqlsafe_storage_<name>_check                             # optional: connectivity test for `sqlsafe check`
sqlsafe_storage_<name>_prune DAYS                        # optional: called if SQLSAFE_<NAME>_RETENTION_DAYS is set
```

On failure call `sqlsafe_error "reason"` and return non-zero - the reason ends up in the 🔴 subject.
See [examples/plugins/s3cmd.sh](../examples/plugins/s3cmd.sh).

### Notifier `<name>`

```bash
sqlsafe_notify_<name>_send STATUS SUBJECT BODY   # required; STATUS = ok | failed | test
sqlsafe_notify_<name>_validate                   # optional
```

### Database driver `<engine>`

```bash
sqlsafe_db_<engine>_dump TARGET        # required; write SQL to stdout. TARGET = db name or __ALL__
sqlsafe_db_<engine>_list               # required for per-db mode with SQLSAFE_DB_DATABASES=all
sqlsafe_db_<engine>_restore            # for `sqlsafe restore`; read SQL from stdin
sqlsafe_db_<engine>_prepare            # optional; set up credentials (use sqlsafe__mktemp for temp files)
sqlsafe_db_<engine>_check              # optional; print server version, for `sqlsafe check`
sqlsafe_db_<engine>_validate           # optional
sqlsafe_db_<engine>_default_excludes   # optional; space separated list skipped in per-db mode
```

### Hook functions

Defined functions are called automatically (in addition to the `SQLSAFE_HOOK_*` commands):

```bash
sqlsafe_hook_pre_run() { systemctl stop queue-worker; }      # non-zero aborts the run
sqlsafe_hook_post_dump() { sha256sum "$1" >"$1.sha256"; }    # $1 = dump file
sqlsafe_hook_post_run() { systemctl start queue-worker; }
```
