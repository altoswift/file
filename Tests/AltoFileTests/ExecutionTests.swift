import AltoFile
import Dispatch
import Foundation
import Testing

@Suite struct ExecutionTests {
    let directory: TemporaryDirectory
    init() throws { directory = try TemporaryDirectory() }

    @Test func withAccessRunsOnTheStoreExecutor() async throws {
        let executor = FileExecutor("isolation")
        let store = FileStore(executor: executor)
        let isMainThread = try await store.withAccess { _ throws(FileError) in
            executor.checkIsolated()
            return Thread.isMainThread
        }
        #expect(!isMainThread)
    }

    @MainActor
    @Test func withAccessComposesCoordinatedOperations() async throws {
        let store = makeStore()
        let folder = directory.file("Notes")
        let note = folder.appendingPathComponent("note.md")
        let snapshot = try TextSnapshot(bytes: Data("hello".utf8))
        let result = try await store.withAccess { access throws(FileError) -> Data in
            try access.createDirectory(at: folder)
            try access.createDirectory(at: folder)
            let existedBefore = try access.itemExists(at: note)
            try access.createText(snapshot, at: note)
            let existsAfter = try access.itemExists(at: note)
            #expect(!existedBefore && existsAfter)
            #expect(throws: FileError.alreadyExists) { try access.createText(snapshot, at: note) }
            try access.writeData(Data("world".utf8), to: note, replacing: snapshot.bytes)
            let size = try access.coordinate(note, for: .reading) { url throws(FileError) -> Int in
                (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1
            }
            #expect(size == 5)
            return try access.readData(at: note, limit: 100)
        }
        #expect(result == Data("world".utf8))
    }

    @Test(.timeLimit(.minutes(1)))
    func aHeldExecutorDoesNotDelayAnotherStore() async throws {
        let started = Signal()
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let navigation = makeStore()
        let holding = Task {
            try await navigation.withAccess { _ throws(FileError) in
                started.fulfill()
                #expect(release.wait(timeout: .now() + 10) == .success)
            }
        }
        await started.wait()
        let url = directory.file("note.md")
        let snapshot = try await makeStore().createText("saved", at: url)
        release.signal()
        try await holding.value
        #expect(try contents(of: url) == snapshot.bytes)
    }

    @Test(.timeLimit(.minutes(1)))
    func aCancelledQueuedWriteNeverCreatesItsDestination() async throws {
        let store = makeStore()
        let started = Signal()
        let queued = Signal()
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let holding = Task {
            try await store.withAccess { _ throws(FileError) in
                started.fulfill()
                #expect(release.wait(timeout: .now() + 10) == .success)
            }
        }
        await started.wait()
        let url = directory.file("cancelled.md")
        let writing = Task {
            queued.fulfill()
            return try await store.createText("must not be created", at: url)
        }
        await queued.wait()
        writing.cancel()
        release.signal()
        try await holding.value
        await #expect(throws: FileError.cancelled) { _ = try await writing.value }
        #expect(try directory.names().isEmpty)
    }

    @Test func loggerReceivesOperationsAndErrorsButNoPaths() async throws {
        let logger = RecordingLogger()
        let store = makeStore(logger: logger)
        let url = try directory.write("original", to: "secret-name.md")
        let snapshot = try await store.readText(at: url, limit: 100)
        try Data("external".utf8).write(to: url)
        _ = try? await store.writeText("mine", to: url, replacing: snapshot)
        let events = logger.events
        #expect(events.map(\.operation) == [.readText, .writeText])
        #expect(events.map(\.error) == [nil, .conflict])
        for event in events {
            #expect(!String(describing: event).contains("secret-name"))
            #expect(!String(describing: event).contains(directory.url.lastPathComponent))
        }
    }

    @Test func operationNamesAreStable() {
        // Log consumers store these names; renaming one is a breaking change
        let names: [FileEvent.Operation] = [
            .readText, .writeText, .createText, .readData, .writeData, .createData,
            .removeItem, .rename, .move, .duplicate, .access,
        ]
        #expect(
            names.map(\.rawValue) == [
                "readText", "writeText", "createText", "readData", "writeData", "createData",
                "removeItem", "rename", "move", "duplicate", "access",
            ])
        #expect(FileEvent.Operation(rawValue: "writeText") == .writeText)
    }

    @Test func existenceDistinguishesInvalidURLsFromMissingEntries() async throws {
        let local = try directory.write("local", to: "note")
        let remote = try #require(URL(string: "https://example.com" + local.path()))
        let link = directory.file("link")
        try FileManager.default.createSymbolicLink(atPath: link.path(), withDestinationPath: "absent")
        try await makeStore().withAccess { access throws(FileError) in
            #expect(throws: FileError.unavailable) { try access.itemExists(at: remote) }
            #expect(try access.itemExists(at: link))
        }
    }

    @Test func coordinatedMoveUsesBothURLsAndReturnsTheDestination() async throws {
        let source = try directory.write("text", to: "source")
        let destination = directory.file("destination")
        let moved = try await makeStore().withAccess { access throws(FileError) in
            try access.coordinateMove(source, to: destination) { original, target throws(FileError) in
                do {
                    try FileManager.default.moveItem(at: original, to: target)
                } catch {
                    throw .unavailable
                }
            }
        }
        #expect(moved.standardizedFileURL == destination.standardizedFileURL)
        #expect(try contents(of: moved) == Data("text".utf8))
        #expect(try directory.names() == ["destination"])
    }

    @Test func aFailedBlockKeepsEarlierWrites() async throws {
        let note = directory.file("note")
        let bytes = Data("first".utf8)
        await #expect(throws: FileError.conflict) {
            try await makeStore().withAccess { access throws(FileError) in
                try access.writeData(bytes, to: note, replacing: nil)
                try access.writeData(Data(), to: note, replacing: nil)
            }
        }
        #expect(try contents(of: note) == bytes)
    }
}
