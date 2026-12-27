import Foundation

extension FileStore {
    /// Reads at most `limit` bytes; fails with `.tooLarge` above it. A symbolic link is followed.
    public func readData(at url: URL, limit: Int) async throws(FileError) -> Data {
        try perform(.readData) { () throws(FileError) -> Data in
            try Coordination.coordinate(url, for: .reading) { target throws(FileError) in
                try Disk.readBounded(at: target, limit: limit)
            }
        }
    }

    /// Replaces the file with `data` only if the disk still holds `expected`
    ///
    /// `expected == nil`: the file must not exist, and an existing item fails
    /// with `.conflict`. A mismatch fails with `.conflict` and writes nothing.
    /// Writing through a symbolic link replaces the target and keeps the link.
    public func writeData(_ data: Data, to url: URL, replacing expected: Data?) async throws(FileError) {
        try perform(.writeData) { () throws(FileError) in
            try Creation.replace(url, with: data, expected: expected)
        }
    }

    /// Removes the entry if the file still contains `expected` and fits within `limit`
    ///
    /// Throws `.tooLarge` when either byte count exceeds the limit, `.conflict`
    /// on a mismatch and `.unsupportedType` for directories. For a symbolic link,
    /// the comparison reads the target and the removal unlinks only the link.
    public func removeItem(at url: URL, ifContentsMatch expected: Data, limit: Int) async throws(FileError) {
        try perform(.removeItem) { () throws(FileError) in
            func checkContents(_ target: URL) throws(FileError) {
                guard expected.count <= limit else { throw .tooLarge(limit: limit) }
                guard try Disk.contentsMatch(at: target, expected: expected, limit: limit) else { throw .conflict }
            }

            // A deletion intent asks presenters to prepare before the accessor runs.
            // Reject stale input first, then recheck under the deletion coordination.
            try Coordination.coordinate(url, for: .reading, checkContents)
            try Coordination.coordinate(url, for: .deleting) { target throws(FileError) in
                try checkContents(target)
                try Disk.unlinkEntry(target)
            }
        }
    }

    /// Removes an entry without checking its contents or size
    ///
    /// Directories throw `.unsupportedType`. A symbolic link is removed even
    /// if its target is absent or is a directory. The target stays in place.
    public func removeItemUnconditionally(at url: URL) async throws(FileError) {
        try perform(.removeItem) { () throws(FileError) in
            try Coordination.coordinate(url, for: .deleting) { target throws(FileError) in
                switch try Disk.kind(of: target) {
                case nil: throw .notFound
                case .directory: throw .unsupportedType
                case .regular, .symbolicLink, .other: try Disk.unlinkEntry(target)
                }
            }
        }
    }

    /// Creates a file at `url`; fails with `.alreadyExists` when the name is taken
    public func createData(_ data: Data, at url: URL) async throws(FileError) {
        try perform(.createData) { () throws(FileError) in
            try Creation.create(data, at: url)
        }
    }

    /// Creates a file under the first free name: `photo.png`, `photo 2.png`…
    ///
    /// Taken names are skipped, never replaced. Fails with `.invalidName` when
    /// `preferredName` is not a basename.
    public func createData(_ data: Data, in directory: URL, preferredName: String) async throws(FileError) -> URL {
        try perform(.createData) { () throws(FileError) -> URL in
            try FileName.validate(preferredName)
            return try Creation.create(data, in: directory, attempts: FileName.maximumAttempts) {
                number throws(FileError) -> URL in
                let name = FileName.numbered(preferredName, attempt: number)
                try FileName.validate(name)
                return directory.appendingPathComponent(name, isDirectory: false)
            }
        }
    }
}
