# Executors and Concurrency

Run blocking file operations on a dedicated serial executor.

## Overview

`NSFileCoordinator` blocks while another process holds the file, and a cloud
file can take seconds to download. A blocked call on the cooperative pool
starves unrelated tasks, so AltoFile runs I/O on executors you create.

### One executor per kind of work

``FileStore`` is an actor whose executor is a ``FileExecutor``, a serial
queue of its own. The store executes one synchronous block at a time.
Concurrent callers can arrive in any order. Await each operation in turn
when order matters. Use separate executors if a slow provider should not
hold up unrelated work.

```swift
let documents = FileStore(executor: FileExecutor("documents"))
let search = FileStore(executor: FileExecutor("search"))
```

### Several operations as one block

``FileStore/withAccess(_:)`` runs a synchronous body on the store's
executor. No other operation of that store interleaves with it. The body
borrows a ``FileAccess`` that cannot escape the block. Each write coordinates
independently. Earlier changes remain if a later call fails.

The closure is `@Sendable`. When calling from `@MainActor`, capture immutable
URLs and data before entering the closure. Return a Sendable value to update
your interface after the call.

```swift
try await store.withAccess { files throws(FileError) in
    try files.createDirectory(at: folder)
    try files.writeData(state, to: stateURL, replacing: previousState)
}
```

### Custom coordination

Use ``FileAccess/coordinate(_:for:_:)`` for a single item. For a move, use
``FileAccess/coordinateMove(_:to:_:)`` and perform the move with the two
URLs supplied to the closure. They can differ from the original URLs.
Throw if the move fails so that presenters only receive a move notification
on success. Prefer ``FileStore/move(_:into:)`` for an exclusive same-volume move.

### Cancellation

An operation whose task is cancelled before it starts fails with
``FileError/cancelled`` and writes nothing. During an operation, the store checks
for cancellation at specific points, including between read chunks.
Cancellation can arrive too late to prevent a change. It cannot undo a
completed operation or earlier writes in a block.

### Logging

A ``FileLogger`` receives one ``FileEvent`` per operation: its
``FileEvent/Operation``, its error and its duration. Events never carry a
path, a name or file contents.
