import Foundation

/// Synchronous file operations, valid only inside `FileStore.withAccess`
///
/// The value is borrowed by the `withAccess` body and cannot be copied, stored
/// or sent elsewhere. Every call checks that it runs on the store's executor.
/// Use Foundation directly inside `coordinate(_:for:_:)` and
/// `coordinateMove(_:to:_:)`. Calling another coordinated method from
/// these closures can cause a nested coordination.
public struct FileAccess: ~Copyable {
    private let executor: FileExecutor

    init(executor: FileExecutor) {
        self.executor = executor
    }

    /// Runs `body` inside one coordinated access to `url` with the given intent
    ///
    /// `body` receives the URL to use, which may differ from `url` if the item
    /// moved. Use `coordinateMove(_:to:_:)` for a move involving two URLs.
    public func coordinate<T>(
        _ url: URL, for intent: CoordinationIntent,
        _ body: (URL) throws(FileError) -> T
    ) throws(FileError) -> T {
        executor.checkIsolated()
        return try Coordination.coordinate(url, for: intent, body)
    }

    /// Coordinates both ends of a move and returns the coordinated destination
    ///
    /// Move the item using the two URLs supplied to `body`. Throw on failure.
    /// Returning normally tells file presenters that the move succeeded.
    public func coordinateMove(
        _ source: URL, to destination: URL,
        _ body: (URL, URL) throws(FileError) -> Void
    ) throws(FileError) -> URL {
        executor.checkIsolated()
        return try Coordination.move(source, to: destination, body)
    }

    /// Reads at most `limit` bytes, coordinated
    public func readData(at url: URL, limit: Int) throws(FileError) -> Data {
        executor.checkIsolated()
        return try Coordination.coordinate(url, for: .reading) { target throws(FileError) in
            try Disk.readBounded(at: target, limit: limit)
        }
    }

    /// Same contract as `FileStore.writeData(_:to:replacing:)`
    public func writeData(_ data: Data, to url: URL, replacing expected: Data?) throws(FileError) {
        executor.checkIsolated()
        try Disk.checkCancellation()
        try Creation.replace(url, with: data, expected: expected)
    }

    /// Creates `url` with `snapshot.bytes`; fails with `.alreadyExists` when the name is taken
    public func createText(_ snapshot: TextSnapshot, at url: URL) throws(FileError) {
        executor.checkIsolated()
        try Disk.checkCancellation()
        try Creation.create(snapshot.bytes, at: url)
    }

    /// Creates the directory and any missing parents; an existing directory is not an error
    public func createDirectory(at url: URL) throws(FileError) {
        executor.checkIsolated()
        try Coordination.coordinate(url, for: .writing) { target throws(FileError) in
            try attempt { try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true) }
        }
    }

    /// Whether a directory entry exists at `url`; a dangling symbolic link counts
    ///
    /// This is a point-in-time metadata lookup. A non-file URL throws `.unavailable`.
    /// Use exclusive creation when the absence of an entry matters.
    public func itemExists(at url: URL) throws(FileError) -> Bool {
        executor.checkIsolated()
        try Disk.requireFileURL(url)
        try Disk.checkCancellation()
        return try Disk.kind(of: url) != nil
    }
}

@available(*, unavailable)
extension FileAccess: Sendable {}
