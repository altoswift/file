import Foundation

/// Why a file operation failed
///
/// Cases carry values only, never user-facing text: apps map them to their own
/// messages. Before 1.0, a minor release may add cases; handle the cases you
/// need and end with a plain `catch` rather than switching exhaustively.
public enum FileError: Error, Sendable, Equatable {
    /// The item, or a directory on its path, does not exist
    case notFound
    /// The destination name is taken; nothing was overwritten
    case alreadyExists
    /// The item or its directory cannot be read or written with the current permissions
    case permissionDenied
    /// The item cannot be reached now, e.g. a cloud file that is not available or a non-file URL
    case unavailable
    /// The contents or destination differ from what the operation expected
    case conflict
    /// The item is larger than the byte limit the caller passed
    case tooLarge(limit: Int)
    /// Unsupported encoding, NUL in text, or text that cannot round-trip in the chosen encoding
    case unsupportedEncoding
    /// The item's kind is not supported by the operation, e.g. a directory where a file is expected
    case unsupportedType
    /// The text mixes line endings and the snapshot policy rejects them
    case mixedLineEndings
    /// A name is empty, `.` or `..`, contains `/`, `:` or control characters, or exceeds 255 UTF-8 bytes
    case invalidName
    /// Cancellation was observed. Earlier operations in a withAccess block can have succeeded.
    case cancelled
    /// `NSFileCoordinator` refused or failed the coordination with this Cocoa error code
    case coordinationFailed(code: Int)
    /// Any other failure, as the underlying error's domain and code
    case io(domain: String, code: Int)
}

extension FileError {
    /// Reduces any error to a case; only the domain and code of unknown errors survive
    init(_ error: any Error) {
        if let error = error as? FileError {
            self = error
            return
        }
        if error is CancellationError {
            self = .cancelled
            return
        }
        let error = error as NSError
        switch error.domain {
        case NSPOSIXErrorDomain:
            self = FileError(posix: Int32(truncatingIfNeeded: error.code))
        case NSCocoaErrorDomain:
            switch error.code {
            case NSFileNoSuchFileError, NSFileReadNoSuchFileError:
                self = .notFound
            case NSFileWriteFileExistsError:
                self = .alreadyExists
            case NSFileReadNoPermissionError, NSFileWriteNoPermissionError, NSFileWriteVolumeReadOnlyError:
                self = .permissionDenied
            case NSFileReadInvalidFileNameError, NSFileWriteInvalidFileNameError:
                self = .invalidName
            case NSFileReadUnsupportedSchemeError, NSFileWriteUnsupportedSchemeError, NSUbiquitousFileUnavailableError:
                self = .unavailable
            case NSUserCancelledError:
                self = .cancelled
            default:
                if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError,
                    underlying.domain == NSPOSIXErrorDomain
                {
                    self = FileError(posix: Int32(truncatingIfNeeded: underlying.code))
                } else {
                    self = .io(domain: error.domain, code: error.code)
                }
            }
        default:
            self = .io(domain: error.domain, code: error.code)
        }
    }

    init(posix code: Int32) {
        switch code {
        case ENOENT, ENOTDIR: self = .notFound
        case EEXIST: self = .alreadyExists
        case EACCES, EPERM, EROFS: self = .permissionDenied
        case ENAMETOOLONG: self = .invalidName
        case ECANCELED: self = .cancelled
        default: self = .io(domain: NSPOSIXErrorDomain, code: Int(code))
        }
    }

    /// Errors reported by the coordinator itself, as opposed to the accessor
    init(coordination error: NSError) {
        if error.domain == NSCocoaErrorDomain, error.code == NSUserCancelledError {
            self = .cancelled
        } else {
            self = .coordinationFailed(code: error.code)
        }
    }
}

/// Runs a throwing Foundation call and reduces its error to `FileError`
func attempt<T>(_ body: () throws -> T) throws(FileError) -> T {
    do {
        return try body()
    } catch {
        throw FileError(error)
    }
}
