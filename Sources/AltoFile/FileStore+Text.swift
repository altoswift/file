import Foundation

extension FileStore {
    /// Reads and decodes a text file of at most `limit` bytes
    ///
    /// Fails with `.tooLarge`, `.unsupportedEncoding` or `.mixedLineEndings`.
    /// A symbolic link is followed.
    public func readText(at url: URL, limit: Int) async throws(FileError) -> TextSnapshot {
        try perform(.readText) { () throws(FileError) -> TextSnapshot in
            let bytes = try Coordination.coordinate(url, for: .reading) { target throws(FileError) in
                try Disk.readBounded(at: target, limit: limit)
            }
            return try TextSnapshot(bytes: bytes)
        }
    }

    /// Replaces the file with `text` in `expected`'s encoding and line ending
    ///
    /// A mismatch throws `.conflict`. A missing target throws `.notFound`.
    /// Writing through a symbolic link replaces the target and keeps the link.
    /// A leading U+FEFF in BOM-less UTF-8 throws `.unsupportedEncoding`.
    /// Use the returned snapshot for the next write. It retains the previous
    /// line ending even when the edit removes every line break.
    public func writeText(
        _ text: String, to url: URL,
        replacing expected: TextSnapshot
    ) async throws(FileError) -> TextSnapshot {
        try perform(.writeText) { () throws(FileError) -> TextSnapshot in
            let snapshot = try expected.encodedSnapshot(text)
            try Creation.replace(url, with: snapshot.bytes, expected: expected.bytes)
            return snapshot
        }
    }

    /// Creates a text file at `url`; fails with `.alreadyExists` when the name is taken
    ///
    /// `text` is written as given, line endings included; text with mixed line
    /// endings fails with `.mixedLineEndings`. To store a leading U+FEFF
    /// as text, choose an encoding with a BOM. Plain UTF-8 rejects it.
    public func createText(
        _ text: String, at url: URL,
        encoding: TextEncoding = .utf8
    ) async throws(FileError) -> TextSnapshot {
        try perform(.createText) { () throws(FileError) -> TextSnapshot in
            let snapshot = try TextSnapshot(bytes: encoding.encode(text))
            try Creation.create(snapshot.bytes, at: url)
            return snapshot
        }
    }

    /// Creates a UTF-8 text file under the first free name: `Untitled.md`, `Untitled 2.md`…
    ///
    /// A leading U+FEFF throws `.unsupportedEncoding` in this BOM-less format.
    /// Taken names (files, directories, symbolic links) are skipped, never
    /// replaced. Fails with `.invalidName` when `preferredName` is not a basename.
    public func createText(
        _ text: String, in directory: URL,
        preferredName: String
    ) async throws(FileError) -> CreatedText {
        try perform(.createText) { () throws(FileError) -> CreatedText in
            try FileName.validate(preferredName)
            let snapshot = try TextSnapshot(bytes: TextEncoding.utf8.encode(text))
            let url = try Creation.create(snapshot.bytes, in: directory, attempts: FileName.maximumAttempts) {
                number throws(FileError) -> URL in
                let name = FileName.numbered(preferredName, attempt: number)
                try FileName.validate(name)
                return directory.appendingPathComponent(name, isDirectory: false)
            }
            return CreatedText(url: url, snapshot: snapshot)
        }
    }
}

/// A text file created under a free name: where it landed and what it holds
public struct CreatedText: Sendable, Equatable {
    /// The new file's location, with the name that was free
    public let url: URL
    /// The file's contents, ready to pass to `FileStore.writeText(_:to:replacing:)`
    public let snapshot: TextSnapshot
}
