import Darwin
import Foundation

extension FileStore {
    /// Renames the item within its directory, atomically and without overwriting
    ///
    /// `name` is a basename: not empty, `.` or `..`, without `/`, `:` or control
    /// characters, at most 255 UTF-8 bytes (`.invalidName` otherwise). A taken
    /// name fails with `.alreadyExists`; a case-only change is allowed. A symbolic
    /// link is renamed as a link. Returns the new URL.
    public func rename(_ url: URL, to name: String) async throws(FileError) -> URL {
        try perform(.rename) { () throws(FileError) -> URL in
            try FileName.validate(name)
            try Disk.requireFileURL(url)
            guard let kind = try Disk.kind(of: url) else { throw .notFound }
            let destination = url.deletingLastPathComponent()
                .appendingPathComponent(name, isDirectory: kind == .directory)
            guard destination.lastPathComponent != url.lastPathComponent else { return url }
            return try Coordination.move(url, to: destination) { source, target throws(FileError) in
                try Disk.renameExclusively(source, to: target)
            }
        }
    }

    /// Moves the item into `directory` under the same name, atomically and without overwriting
    ///
    /// A taken name fails with `.alreadyExists`. Moving into the item's own
    /// directory returns `url` unchanged. A symbolic link is moved as a link.
    /// Moves within one volume only for now: across volumes the underlying
    /// rename fails and the error is `.io(domain: NSPOSIXErrorDomain, code: EXDEV)`.
    public func move(_ url: URL, into directory: URL) async throws(FileError) -> URL {
        try perform(.move) { () throws(FileError) -> URL in
            try Disk.requireFileURL(url)
            try Disk.requireFileURL(directory)
            guard let kind = try Disk.kind(of: url) else { throw .notFound }
            switch try Disk.resolvedKind(of: directory) {
            case nil: throw .notFound
            case .directory: break
            default: throw .unsupportedType
            }
            let parent = url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
            guard parent.path != directory.resolvingSymlinksInPath().standardizedFileURL.path else { return url }
            let destination = directory.appendingPathComponent(url.lastPathComponent, isDirectory: kind == .directory)
            return try Coordination.move(url, to: destination) { source, target throws(FileError) in
                try Disk.renameExclusively(source, to: target)
            }
        }
    }

    /// Copies a file next to itself as `Name copy.ext`, `Name copy 2.ext`…
    ///
    /// The copy is a clone on APFS and appears complete or not at all; taken
    /// names are skipped, never replaced. Duplicating a symbolic link copies its
    /// target's contents under the link's name. Directories fail with `.unsupportedType`.
    public func duplicate(_ url: URL) async throws(FileError) -> URL {
        try perform(.duplicate) { () throws(FileError) -> URL in
            try Disk.requireFileURL(url)
            let source = try Disk.resolvingFinalLink(url)
            switch try Disk.kind(of: source) {
            case nil: throw .notFound
            case .regular: break
            default: throw .unsupportedType
            }
            let directory = url.deletingLastPathComponent()
            let name = url.lastPathComponent
            return try Creation.createCopy(of: source, in: directory, attempts: FileName.maximumAttempts) {
                number throws(FileError) -> URL in
                let copyName = FileName.copy(name, attempt: number)
                try FileName.validate(copyName)
                return directory.appendingPathComponent(copyName, isDirectory: false)
            }
        }
    }
}
