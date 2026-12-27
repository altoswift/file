# ``AltoFile``

Coordinated file I/O for Swift apps on macOS and iOS.

## Overview

Use ``FileStore`` to read, save and organize files in apps that manage
their own document lifecycle. The store compares the original bytes with
the current file under coordination before saving. Keep the snapshot
returned by each successful save for the next edit.

```swift
import AltoFile

let store = FileStore(executor: FileExecutor("documents"))
var snapshot = try await store.readText(at: url, limit: 20 << 20)
let edited = snapshot.text + "\nNew paragraph\n"
do {
    snapshot = try await store.writeText(edited, to: url, replacing: snapshot)
} catch .conflict {
    // Preserve the edit and offer to compare versions or save a copy.
}
```

Writers that bypass coordination can change the file during a save.
See <doc:SavingWithoutOverwriting> for conflict handling and access requirements.

AltoFile requires Swift 6.4 or later and macOS 27 or iOS 27.
It has no third-party runtime dependencies.

## Topics

### Essentials

- <doc:SavingWithoutOverwriting>
- <doc:ByteExactText>
- <doc:SymbolicLinks>
- <doc:ExecutorsAndConcurrency>

### Store

- ``FileStore``
- ``FileExecutor``
- ``FileAccess``
- ``CoordinationIntent``

### Text

- ``TextSnapshot``
- ``TextEncoding``
- ``LineEnding``
- ``MixedLineEndings``
- ``CreatedText``

### Errors and Logging

- ``FileError``
- ``FileLogger``
- ``FileEvent``
