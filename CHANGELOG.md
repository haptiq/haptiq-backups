# Changelog

## [0.3.0] - 2026-12-14

### Added
- **Log levels** — new `LOG_LEVEL` setting (`error`, `info`, `debug`, default `info`). Routine messages like "Loading configuration…", "Backup is up to date. Skipping." and "All backups completed!" (when no backup ran) are now only logged at `debug`, so runs where nothing happens no longer produce any output.
- **Built-in log rotation** — when the log file exceeds `LOG_MAX_SIZE` (default `5M`), it gets rotated to `.log.1` … `.log.N` and the oldest is deleted, keeping `LOG_KEEP` (default `5`) rotated files. Works without root or `logrotate`.

### Changed
- Messages about a site being overdue, up to date or having empty timestamps now include the site domain, as the "Loading configuration…" line that used to provide this context is now debug-only.
- Leftover `DEBUG:` output from the schedule calculation now goes through the logger at `debug` level instead of always being printed.

## [0.2.0] - 2026-03-04

### Added
- **Added centralised log function** — all output now goes through a dedicated `log()` function that prepends timestamps to every message, replacing `echo` calls throughout the script.
- **Log file output** — logs are written to a dedicated log file by default now. Existing cronjobs should be updated to remove any output redirection (e.g. `>> /path/to/log`), as the script handles this itself going forward.
- **LICENSE file** — added an explicit license file.
- **CHANGELOG file** — added changelog file.

### Changed
- Script file is now **executable by default** (`chmod +x`), so no manual permission change should be needed after cloning or downloading.
- README expanded with additional licensing and usage information.

### Fixed
- **Stale lock file handling** — a stale lock file could previously block execution for subsequent sites in the queue. This has been fixed and stale locks are now detected and cleaned up properly.

## [0.1.0] - Initial release

- Initial release of Haptiq Backups
- Per-site configuration via `.env` files.
- Scheduled backup intervals configurable per site with cron-like syntax