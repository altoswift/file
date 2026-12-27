import Foundation

/// What a coordinated access will do to an item, after `NSFileAccessIntent`
public enum CoordinationIntent: Sendable, Hashable {
    /// Read the item's contents or metadata
    case reading
    /// Update contents or create an item without announcing a deletion
    case writing
    /// Remove the item
    case deleting
}

/// `NSFileCoordinator` wrappers. A coordinator is created, used and released
/// inside one synchronous call, so it never crosses isolation.
enum Coordination {
    static func coordinate<T>(
        _ url: URL, for intent: CoordinationIntent,
        _ body: (URL) throws(FileError) -> T
    ) throws(FileError) -> T {
        try Disk.requireFileURL(url)
        try Disk.checkCancellation()
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        var result: Result<T, FileError>?
        switch intent {
        case .reading:
            coordinator.coordinate(readingItemAt: url, options: [], error: &coordinationError) { target in
                result = Result { () throws(FileError) -> T in try body(Disk.uncached(target)) }
            }
        case .writing:
            coordinator.coordinate(writingItemAt: url, options: [], error: &coordinationError) { target in
                result = Result { () throws(FileError) -> T in try body(Disk.uncached(target)) }
            }
        case .deleting:
            coordinator.coordinate(writingItemAt: url, options: .forDeleting, error: &coordinationError) { target in
                result = Result { () throws(FileError) -> T in try body(Disk.uncached(target)) }
            }
        }
        return try unwrap(result, coordinationError)
    }

    /// Moves `source` to `destination` and tells presenters only after `body` succeeded
    static func move(
        _ source: URL, to destination: URL,
        _ body: (URL, URL) throws(FileError) -> Void
    ) throws(FileError) -> URL {
        try Disk.requireFileURL(source)
        try Disk.requireFileURL(destination)
        try Disk.checkCancellation()
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        var result: Result<URL, FileError>?
        coordinator.coordinate(
            writingItemAt: source, options: .forMoving, writingItemAt: destination,
            options: [], error: &coordinationError
        ) { original, target in
            result = Result { () throws(FileError) -> URL in
                let original = Disk.uncached(original)
                let target = Disk.uncached(target)
                coordinator.item(at: original, willMoveTo: target)
                try body(original, target)
                coordinator.item(at: original, didMoveTo: target)
                return target
            }
        }
        return try unwrap(result, coordinationError)
    }

    private static func unwrap<T>(_ result: Result<T, FileError>?, _ error: NSError?) throws(FileError) -> T {
        if let error { throw FileError(coordination: error) }
        guard let result else { throw .coordinationFailed(code: 0) }
        return try result.get()
    }
}
