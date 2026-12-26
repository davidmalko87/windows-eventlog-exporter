# Changelog

All notable changes to this project will be documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.0.0/) and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

---

## [1.1.0] - 2026-12-26

### Fixed
- **The exported files cut every message to about 50 characters and left the year out.** Each entry now has
  its complete message, the full date, the level, the source and the event ID, as a list.
- Critical entries, such as a sudden loss of power, were missing. They are exported with the errors and warnings.
- `-After 12.01.2024` was read as 1 December, whatever date format Windows uses. Dates are now read the way
  Windows writes them on your computer, `yyyy-MM-dd` works everywhere, and the start date is shown.
- Errors no longer end in `Script completed.` and exit code 0. The script says which log could not be exported,
  goes on with the other one and exits with 1.
- The CI workflow never ran, because GitHub rejected the file.

### Changed
- The script works in PowerShell 7 as well: it uses `Get-WinEvent`, because `Get-EventLog` no longer exists there.
- The files are written as UTF-8.

### Added
- Pester tests, which CI runs on Windows PowerShell 5.1 and PowerShell 7

## [1.0.1] - 2026-03-20

### Changed
- Refactored script with improved formatting and consistent style
- Added full comment-based help (synopsis, description, parameters, examples)
- Added MIT License

## [1.0.0] - 2022-12-22

### Added
- Initial release
- Export System and Application Windows Event Log errors and warnings to `.txt` files
- Configurable `-After` date filter (default `2022-01-12`)
- Configurable `-OutputPath` output directory (default `%USERPROFILE%\Downloads`)
- Auto-creates output directory if it does not exist
- Automatically opens exported files after writing
