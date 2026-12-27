import AltoFile
import Foundation
import os

/// A fresh directory per test, removed when the last reference goes away
final class TemporaryDirectory: Sendable {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("AltoFileTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    func file(_ name: String) -> URL {
        url.appendingPathComponent(name, isDirectory: false)
    }

    @discardableResult
    func write(_ data: Data, to name: String) throws -> URL {
        let file = file(name)
        try data.write(to: file)
        return file
    }

    @discardableResult
    func write(_ text: String, to name: String) throws -> URL {
        try write(Data(text.utf8), to: name)
    }

    func names() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: url.path(percentEncoded: false)).sorted()
    }
}

func makeStore(logger: (any FileLogger)? = nil) -> FileStore {
    FileStore(executor: FileExecutor("tests-\(UUID().uuidString)"), logger: logger)
}

func contents(of url: URL) throws -> Data {
    try Data(contentsOf: url)
}

func symbolicLinkDestination(_ url: URL) -> String? {
    try? FileManager.default.destinationOfSymbolicLink(atPath: url.path(percentEncoded: false))
}

final class RecordingLogger: FileLogger {
    private let storage = OSAllocatedUnfairLock<[FileEvent]>(initialState: [])

    var events: [FileEvent] { storage.withLock { $0 } }

    func fileOperation(_ event: FileEvent) {
        storage.withLock { $0.append(event) }
    }
}

/// One-shot signal that can be fulfilled from any queue
struct Signal: Sendable {
    private let stream: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation

    init() {
        (stream, continuation) = AsyncStream.makeStream()
    }

    func fulfill() {
        continuation.yield()
        continuation.finish()
    }

    func wait() async {
        for await _ in stream { return }
    }
}

#if os(macOS)
    extension URL {
        func tagNames() throws -> [String] {
            var url = self
            url.removeAllCachedResourceValues()
            return try url.resourceValues(forKeys: [.tagNamesKey]).tagNames ?? []
        }

        mutating func setTagNames(_ names: [String]) throws {
            try (self as NSURL).setResourceValue(names, forKey: .tagNamesKey)
        }
    }
#endif
