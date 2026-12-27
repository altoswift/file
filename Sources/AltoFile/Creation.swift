import Foundation

/// Exclusive, all-or-nothing creation and compare-before-replace
///
/// New items are written to a staging file on the destination's volume, then
/// linked into place with `renamex_np(RENAME_EXCL)`: the name appears with its
/// full contents or not at all, and an existing entry (file, directory or
/// symbolic link, even dangling) is never replaced. Foundation cannot combine
/// `.atomic` with `.withoutOverwriting`; this is that combination.
enum Creation {
    /// Creates `url` from `data`; `.alreadyExists` when the name is taken
    static func create(_ data: Data, at url: URL) throws(FileError) {
        _ = try create(data, in: url.deletingLastPathComponent(), attempts: 1) { _ in url }
    }

    /// Creates the first free candidate from `data`
    static func create(
        _ data: Data, in directory: URL, attempts: Int,
        candidate: (Int) throws(FileError) -> URL
    ) throws(FileError) -> URL {
        try Disk.requireFileURL(directory)
        return try withStagingFile(near: directory) { staged throws(FileError) -> URL in
            try attempt { try data.write(to: staged, options: .withoutOverwriting) }
            return try link(staged, attempts: attempts, candidate: candidate)
        }
    }

    /// Copies the regular file `source` (cloned on APFS) to the first free candidate
    static func createCopy(
        of source: URL, in directory: URL, attempts: Int,
        candidate: (Int) throws(FileError) -> URL
    ) throws(FileError) -> URL {
        try Disk.requireFileURL(directory)
        return try withStagingFile(near: directory) { staged throws(FileError) -> URL in
            try Coordination.coordinate(source, for: .reading) { source throws(FileError) in
                guard try Disk.kind(of: source) == .regular else { throw .unsupportedType }
                try Disk.copyFile(source, to: staged)
            }
            return try link(staged, attempts: attempts, candidate: candidate)
        }
    }

    /// Each candidate is coordinated separately; a taken name moves on to the next
    private static func link(
        _ staged: URL, attempts: Int,
        candidate: (Int) throws(FileError) -> URL
    ) throws(FileError) -> URL {
        for number in 1...max(1, attempts) {
            try Disk.checkCancellation()
            let destination = try candidate(number)
            do {
                return try Coordination.coordinate(destination, for: .writing) { target throws(FileError) in
                    // A creation names a specific entry. Do not follow a concurrent move.
                    guard target.standardizedFileURL.path() == destination.standardizedFileURL.path() else {
                        throw .conflict
                    }
                    try Disk.renameExclusively(staged, to: target)
                    return target
                }
            } catch .alreadyExists {
                continue
            }
        }
        throw .alreadyExists
    }

    /// The system's item-replacement directory sits on the destination's volume;
    /// when it cannot be created (e.g. a volume root the sandbox cannot write),
    /// stage as a hidden file next to the destination instead
    private static func withStagingFile<T>(
        near directory: URL,
        _ body: (URL) throws(FileError) -> T
    ) throws(FileError) -> T {
        let manager = FileManager.default
        let stagingDirectory = try? manager.url(
            for: .itemReplacementDirectory, in: .userDomainMask,
            appropriateFor: directory, create: true)
        let staged =
            stagingDirectory.map { $0.appendingPathComponent("staged", isDirectory: false) }
            ?? directory.appendingPathComponent(".altofile-\(UUID().uuidString).tmp", isDirectory: false)
        defer {
            // After a successful link the staged path no longer exists
            try? Disk.unlinkEntry(staged)
            if let stagingDirectory { try? manager.removeItem(at: stagingDirectory) }
        }
        return try body(staged)
    }

    /// Replaces the bytes at `url` only if they still equal `expected`
    ///
    /// `expected == nil` means the item must not exist (`.conflict` otherwise).
    /// A symbolic link is resolved first, so the target is replaced and the link kept.
    static func replace(_ url: URL, with data: Data, expected: Data?) throws(FileError) {
        try Disk.requireFileURL(url)
        guard let expected else {
            do {
                try create(data, at: url)
            } catch .alreadyExists {
                throw .conflict
            }
            return
        }
        let target = try Disk.resolvingFinalLink(url)
        try Coordination.coordinate(target, for: .writing) { target throws(FileError) in
            guard try Disk.contentsMatch(at: target, expected: expected) else { throw .conflict }
            // A writable parent would let the atomic swap replace a read-only file
            guard FileManager.default.isWritableFile(atPath: target.path(percentEncoded: false)) else {
                throw .permissionDenied
            }
            // `Data.write(.atomic)` drops extended attributes and Finder tags;
            // `replaceItemAt` swaps in the staged bytes and keeps the original's metadata
            try withStagingFile(near: target.deletingLastPathComponent()) { staged throws(FileError) in
                try attempt { try data.write(to: staged, options: .withoutOverwriting) }
                try attempt { _ = try FileManager.default.replaceItemAt(target, withItemAt: staged) }
            }
        }
    }
}
