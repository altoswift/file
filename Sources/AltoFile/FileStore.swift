import Foundation

/// Coordinated file operations on a caller-owned serial executor
///
/// The store serializes synchronous work on its `FileExecutor`. File contents
/// are compared under coordination before a save. Writers that bypass file
/// coordination can still change a file between the comparison and the swap.
/// An operation cancelled before it starts writes nothing.
public actor FileStore {
    private nonisolated let executor: FileExecutor
    private let logger: (any FileLogger)?

    /// Runs the actor on `executor`
    public nonisolated var unownedExecutor: UnownedSerialExecutor { executor.asUnownedSerialExecutor() }

    /// Creates a store whose operations run on `executor`; `logger` receives one event per operation
    public init(executor: FileExecutor, logger: (any FileLogger)? = nil) {
        self.executor = executor
        self.logger = logger
    }

    /// Runs several operations as one synchronous block on the store's executor
    ///
    /// Capture Sendable values such as URLs and immutable data before entering the block.
    /// No other operation of this store interleaves with `body`. Each file
    /// operation has its own coordination. If a call fails, earlier changes remain.
    public func withAccess<T: Sendable>(
        _ body: @Sendable (borrowing FileAccess) throws(FileError) -> T
    ) async throws(FileError) -> T {
        try perform(.access) { () throws(FileError) -> T in
            let access = FileAccess(executor: executor)
            return try body(access)
        }
    }

    func perform<T>(
        _ operation: FileEvent.Operation,
        _ body: () throws(FileError) -> T
    ) throws(FileError) -> T {
        let clock = ContinuousClock()
        let start = clock.now
        do {
            try Disk.checkCancellation()
            let value = try body()
            logger?.fileOperation(FileEvent(operation: operation, error: nil, duration: start.duration(to: clock.now)))
            return value
        } catch {
            logger?.fileOperation(
                FileEvent(operation: operation, error: error, duration: start.duration(to: clock.now)))
            throw error
        }
    }
}
