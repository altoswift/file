import Darwin
import Foundation

/// Synchronous filesystem primitives; callers run them on a `FileExecutor`
/// inside the matching coordination
enum Disk {
    enum Kind: Equatable { case regular, directory, symbolicLink, other }

    static func checkCancellation() throws(FileError) {
        if Task.isCancelled { throw .cancelled }
    }

    static func requireFileURL(_ url: URL) throws(FileError) {
        guard url.isFileURL else { throw .unavailable }
    }

    /// Calls `body` with the file system representation of `url` and returns its errno, 0 on success
    private static func call(_ url: URL, _ body: (UnsafePointer<CChar>) -> Int32) -> Int32 {
        url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return EINVAL }
            return body(path) == 0 ? 0 : errno
        }
    }

    /// The item's own kind, without following a final symbolic link; `nil` when absent
    static func kind(of url: URL) throws(FileError) -> Kind? {
        var info = stat()
        let code = call(url) { lstat($0, &info) }
        if code == ENOENT { return nil }
        guard code == 0 else { throw FileError(posix: code) }
        return kind(info.st_mode)
    }

    /// The kind of what `url` points to, following symbolic links; `nil` when absent or dangling
    static func resolvedKind(of url: URL) throws(FileError) -> Kind? {
        var info = stat()
        let code = call(url) { stat($0, &info) }
        if code == ENOENT { return nil }
        guard code == 0 else { throw FileError(posix: code) }
        return kind(info.st_mode)
    }

    private static func kind(_ mode: mode_t) -> Kind {
        switch mode & S_IFMT {
        case S_IFREG: .regular
        case S_IFDIR: .directory
        case S_IFLNK: .symbolicLink
        default: .other
        }
    }

    /// The file a symbolic link designates, every link on the way resolved; `url` itself otherwise.
    /// Saving through a link must replace the target: an atomic write to the link's
    /// own path would swap the link for a regular file and leave the target stale.
    static func resolvingFinalLink(_ url: URL) throws(FileError) -> URL {
        guard try kind(of: url) == .symbolicLink else { return url }
        var resolved = [CChar](repeating: 0, count: Int(PATH_MAX))
        let code = url.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return EINVAL }
            return realpath(path, &resolved) == nil ? errno : 0
        }
        guard code == 0 else { throw FileError(posix: code) }
        let path = String(decoding: resolved.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return URL(fileURLWithPath: path, isDirectory: false)
    }

    /// Opens a regular file for reading; `O_NONBLOCK` keeps a FIFO from blocking the executor
    static func openRegularFile(_ url: URL) throws(FileError) -> (handle: FileHandle, size: Int) {
        var descriptor: Int32 = -1
        let code = call(url) { path in
            descriptor = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
            return descriptor >= 0 ? 0 : -1
        }
        guard code == 0 else { throw FileError(posix: code) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0 else {
            let code = errno
            try? handle.close()
            throw FileError(posix: code)
        }
        guard kind(info.st_mode) == .regular else {
            try? handle.close()
            throw .unsupportedType
        }
        return (handle, Int(info.st_size))
    }

    /// The reported size is only a hint: reads are bounded too, so a file growing
    /// under an uncoordinated writer cannot allocate past the limit
    static func readBounded(at url: URL, limit: Int) throws(FileError) -> Data {
        try checkCancellation()
        let (handle, size) = try openRegularFile(url)
        defer { try? handle.close() }
        guard size <= limit else { throw .tooLarge(limit: limit) }
        let cap = limit == Int.max ? Int.max : limit + 1
        var bytes = Data()
        bytes.reserveCapacity(size)
        while bytes.count < cap {
            try checkCancellation()
            let count = min(1 << 20, cap - bytes.count)
            guard let chunk = try attempt({ try handle.read(upToCount: count) }), !chunk.isEmpty else { return bytes }
            bytes.append(chunk)
        }
        throw .tooLarge(limit: limit)
    }

    /// Compares with a rolling buffer instead of loading a second full copy.
    /// Reads the authoritative bytes: cached metadata may still describe the
    /// file that an atomic replacement swapped out.
    static func contentsMatch(at url: URL, expected: Data, limit: Int = .max) throws(FileError) -> Bool {
        let (handle, size) = try openRegularFile(url)
        defer { try? handle.close() }
        guard size <= limit else { throw .tooLarge(limit: limit) }
        guard size == expected.count else { return false }
        var offset = 0
        while true {
            try checkCancellation()
            let remaining = expected.count - offset
            guard let chunk = try attempt({ try handle.read(upToCount: min(64 * 1_024, remaining + 1)) }),
                !chunk.isEmpty
            else { return offset == expected.count }
            guard chunk.count <= remaining else { return false }
            let start = expected.startIndex + offset
            guard expected[start..<(start + chunk.count)].elementsEqual(chunk) else { return false }
            offset += chunk.count
        }
    }

    /// `rename(2)` that fails with `.alreadyExists` instead of replacing an existing entry,
    /// atomically in the filesystem. Never follows a final symbolic link: a link is renamed as a link.
    static func renameExclusively(_ source: URL, to destination: URL) throws(FileError) {
        let code = source.withUnsafeFileSystemRepresentation { from -> Int32 in
            destination.withUnsafeFileSystemRepresentation { to -> Int32 in
                guard let from, let to else { return EINVAL }
                return renamex_np(from, to, UInt32(RENAME_EXCL)) == 0 ? 0 : errno
            }
        }
        guard code == 0 else { throw FileError(posix: code) }
    }

    /// Removes one directory entry; a symbolic link is removed, never its target
    static func unlinkEntry(_ url: URL) throws(FileError) {
        let code = call(url) { unlink($0) }
        guard code == 0 else { throw FileError(posix: code) }
    }

    /// Clone (APFS) or copy of a regular file to a path that must not exist
    static func copyFile(_ source: URL, to destination: URL) throws(FileError) {
        let code = source.withUnsafeFileSystemRepresentation { from -> Int32 in
            destination.withUnsafeFileSystemRepresentation { to -> Int32 in
                guard let from, let to else { return EINVAL }
                return copyfile(from, to, nil, copyfile_flags_t(COPYFILE_CLONE)) == 0 ? 0 : errno
            }
        }
        guard code == 0 else { throw FileError(posix: code) }
    }

    /// Fresh URL: resource values cached on a URL survive an atomic replacement
    static func uncached(_ url: URL) -> URL {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        return fresh
    }
}
