# Changelog

This project follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/)
and [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.1.1] - 2026-12-30

### Changed

- Build the documentation with Xcode’s DocC and SwiftPM’s public symbol
  graph. AltoFile no longer declares a package dependency on the DocC plugin.
- Run all six CI checks on a single Mac with the shared AltoSwift workflow.
  Collect coverage during the macOS tests and remove the package-local scripts.

## [0.1.0] - 2026-12-27

### Added

- Coordinated file operations for macOS 27 and iOS 27 with Swift 6.4.
- A `FileStore` actor on a caller-owned serial `FileExecutor`, typed `FileError`
  values and optional `FileLogger` events.
- Bounded reads, comparison against the original bytes before replacement,
  and same-volume staging for file creation and saves.
- `TextSnapshot` for byte-exact round trips of UTF-8 and BOM-marked UTF-16
  with LF, CRLF or CR line endings.
- Exclusive creation, automatic free names, rename, same-volume move and
  duplicate. Saving through a symbolic link preserves the link.
- Conditional removal with a byte limit and a separate
  `removeItemUnconditionally(at:)` operation. Both refuse directories.
- `withAccess` for synchronous groups of operations, including coordinated
  access to both endpoints of a move.
- A privacy manifest for file timestamp APIs, four DocC guides and a
  generated Markdown reference.

[0.1.1]: https://github.com/altoswift/file/compare/0.1.0...0.1.1
[0.1.0]: https://github.com/altoswift/file/releases/tag/0.1.0
