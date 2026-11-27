# Changelog

## 0.1.0 - 2026-11-27

First release, extracted from a production VPS backup script.

- MySQL/MariaDB and PostgreSQL drivers, single or per-database dumps
- Storage drivers: Dropbox (refresh tokens, chunked upload sessions, retention), SSH, rclone, local directory
- gzip / zstd compression, optional GPG encryption
- Email (SMTP via curl) and webhook (JSON, Slack, Discord, Teams) notifications with 🟢/🔴 subjects
- `DD.MM.YYYY_<slot>` folder naming, configurable tokens and slots
- CLI: run, check, config, list, restore, notify-test, dropbox-auth, cron
- Library/SDK usage, plugin directory, hooks
- Unit + integration test suite (Docker), GitHub Actions CI
