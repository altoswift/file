# AltoFile

Coordinated file I/O for Swift apps on macOS and iOS.

- Detect conflicting edits before saving or removing a file.
- Preserve the original text encoding, byte order mark and line endings.
- Create, rename, move and duplicate files without overwriting existing names.
- Run blocking I/O on a serial executor you own.

Requires Swift 6.4 or later and macOS 27 or iOS 27. No third-party runtime
dependencies. SwiftPM resolves the DocC plugin for documentation builds.

## When to use it

AltoFile fits folder-based editors, SwiftUI apps and apps sharing file
operations between AppKit and UIKit. If you already use `NSDocument` or
`UIDocument`, keep its document lifecycle and file coordination. You can
use `TextSnapshot` on its own to round-trip text.

## Installation

For a local checkout, use `.package(path: "../file")`. Once the first
release is available, add the following dependency and product in
`Package.swift`. The version range accepts patches in the 0.1 series.
Before 1.0, a minor release may change the API.

```swift
dependencies: [
    .package(url: "https://github.com/altoswift/file.git", .upToNextMinor(from: "0.1.0"))
],
targets: [
    .target(name: "MyApp", dependencies: [
        .product(name: "AltoFile", package: "file")
    ])
]
```

The package includes a privacy manifest for the file timestamp APIs
(`stat`, `lstat` and `fstat`). Check the privacy report in your app archive.

## Examples

### Read and save text

Keep the snapshot you read when opening the document. After each save,
use the returned snapshot for the next edit.

```swift
import AltoFile

let store = FileStore(executor: FileExecutor("documents"))
var snapshot = try await store.readText(at: url, limit: 20 << 20)

let edited = snapshot.text + "\nNew paragraph\n"
do {
    snapshot = try await store.writeText(edited, to: url, replacing: snapshot)
} catch .conflict {
    // Keep the edit and offer to compare versions or save a copy.
}
```

If the bytes differ, the save throws `.conflict`. A deleted target can
produce `.notFound`. Other errors propagate to the caller. For binary files,
pass the original `Data` to `writeData(_:to:replacing:)`. Passing `nil`
requires the destination to be absent.

### Create, rename and remove

```swift
let note = try await store.createText("# Notes\n", in: folder, preferredName: "Untitled.md")
let renamed = try await store.rename(note.url, to: "Notes.md")
try await store.removeItem(at: renamed, ifContentsMatch: note.snapshot.bytes, limit: 20 << 20)
```

Creation by preferred name tries `Untitled 2.md`, `Untitled 3.md` and so on.
An explicit creation or rename to a taken name throws `.alreadyExists`.
To deliberately skip the size and contents checks, use
`removeItemUnconditionally(at:)`. Both removal methods refuse directories.

### Group operations on one store

```swift
try await store.withAccess { files throws(FileError) in
    try files.createDirectory(at: folder)
    try files.writeData(state, to: stateURL, replacing: previousState)
}
```

Capture immutable, Sendable values before calling from `@MainActor`. The block
runs synchronously on the store's executor. Other calls to that store wait.
If the write fails, the newly created directory remains.

## Behaviour and limits

| Area | Behaviour |
| --- | --- |
| Coordination | AltoFile compares and updates contents inside `NSFileCoordinator`. A writer that bypasses coordination can still change the file between the comparison and the update. |
| Saving | AltoFile stages bytes on the destination volume and uses `FileManager.replaceItemAt` to preserve metadata. Metadata support and durability depend on the file system and provider. |
| Text | UTF-8 with or without a BOM and UTF-16 LE/BE with a BOM. Text uses `\n` in memory. An unchanged snapshot encodes to identical bytes. Mixed line endings and NUL are rejected on input. A leading U+FEFF in edited or newly created text requires a BOM-marked encoding. |
| Reads | Supply a byte limit. A larger file throws `.tooLarge(limit:)`. |
| Removal | Conditional removal checks the bytes before requesting deletion and again under coordination. It can read the file twice. |
| Names | A basename must fit in 255 UTF-8 bytes. Empty names, `.`, `..`, slashes, colons, control characters and newlines are invalid. |
| Moves | Rename and move use `renamex_np(RENAME_EXCL)` on the same volume. A case-only rename is allowed. |
| Symbolic links | Reading and saving follow the link. Moving or removing acts on the link itself. Conditional removal compares the target's bytes. Duplication copies the target into a regular file. |
| Cancellation | A task cancelled before an operation starts writes nothing. Cancellation during an operation cannot undo a completed change. |
| Logging | `FileLogger` receives the operation, error and duration. AltoFile does not log file paths or contents. |

The app is responsible for file access permissions. Keep any required
security-scoped access active until the awaited operation finishes.

## Documentation

- [Saving without overwriting](Sources/AltoFile/AltoFile.docc/SavingWithoutOverwriting.md)
- [Byte-exact text](Sources/AltoFile/AltoFile.docc/ByteExactText.md)
- [Symbolic links](Sources/AltoFile/AltoFile.docc/SymbolicLinks.md)
- [Executors and concurrency](Sources/AltoFile/AltoFile.docc/ExecutorsAndConcurrency.md)
- [Documentation index](docs/llms.txt) and [combined Markdown reference](docs/llms-full.txt)

## Development

```sh
swift build
swift test                 # macOS
script/test-ios.sh         # iOS Simulator
swift format lint --strict --recursive Sources Tests
script/doc-coverage.sh     # check public documentation against the symbol graph
script/docs.sh             # build DocC with warnings as errors
script/llms.sh             # regenerate docs/llms*.txt after API or doc changes
script/coverage.sh         # line coverage
```

## License

MIT, see [LICENSE](LICENSE).
