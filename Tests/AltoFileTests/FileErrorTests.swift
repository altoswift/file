import Foundation
import Testing

@testable import AltoFile

@Suite struct FileErrorTests {
    @Test func mapsFileAndCoordinationErrors() {
        #expect(FileError(CancellationError()) == .cancelled)
        #expect(FileError(FileError.conflict) == .conflict)
        #expect(FileError(posix: EEXIST) == .alreadyExists)
        #expect(FileError(posix: ENOTDIR) == .notFound)
        #expect(FileError(posix: EACCES) == .permissionDenied)
        #expect(FileError(posix: ENAMETOOLONG) == .invalidName)
        #expect(FileError(posix: ECANCELED) == .cancelled)
        #expect(FileError(posix: EXDEV) == .io(domain: NSPOSIXErrorDomain, code: Int(EXDEV)))
        let cancelled = NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError)
        #expect(FileError(coordination: cancelled) == .cancelled)
        #expect(FileError(cancelled) == .cancelled)
        let underlying = NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))
        let error = NSError(
            domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError, userInfo: [NSUnderlyingErrorKey: underlying])
        #expect(FileError(error) == .permissionDenied)
        #expect(FileError(coordination: error) == .coordinationFailed(code: NSFileWriteUnknownError))
        #expect(FileError(NSError(domain: "provider", code: 123)) == .io(domain: "provider", code: 123))
    }
}
