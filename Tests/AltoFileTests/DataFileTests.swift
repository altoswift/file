import AltoFile
import Foundation
import Testing

@Suite struct DataFileTests {
    let directory: TemporaryDirectory
    init() throws { directory = try TemporaryDirectory() }

    let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0xFF])

    @Test func replaceRequiresTheExpectedBytes() async throws {
        let store = makeStore()
        let url = try directory.write(png, to: "image.png")
        await #expect(throws: FileError.conflict) {
            try await store.writeData(Data("new".utf8), to: url, replacing: Data("other".utf8))
        }
        #expect(try contents(of: url) == png)
        try await store.writeData(Data("new".utf8), to: url, replacing: png)
        #expect(try await store.readData(at: url, limit: 100) == Data("new".utf8))
    }

    @Test func writeWithoutExpectedBytesRequiresAnAbsentFile() async throws {
        let store = makeStore()
        let url = try directory.write(png, to: "image.png")
        await #expect(throws: FileError.conflict) { try await store.writeData(Data(), to: url, replacing: nil) }
        #expect(try contents(of: url) == png)
        let fresh = directory.file("fresh.png")
        try await store.writeData(png, to: fresh, replacing: nil)
        #expect(try contents(of: fresh) == png)
    }

    @Test func readRespectsItsByteLimit() async throws {
        let store = makeStore()
        let url = try directory.write(png, to: "image.png")
        await #expect(throws: FileError.tooLarge(limit: 9)) { _ = try await store.readData(at: url, limit: 9) }
        #expect(try await store.readData(at: url, limit: 10) == png)
    }

    @Test func createDataNeverOverwritesAndLeavesNoStagingFile() async throws {
        let store = makeStore()
        let url = try directory.write(png, to: "photo.png")
        await #expect(throws: FileError.alreadyExists) { try await store.createData(Data(), at: url) }
        #expect(try contents(of: url) == png)
        try await store.createData(png, at: directory.file("other.png"))
        #expect(try directory.names() == ["other.png", "photo.png"])
    }

    @Test func createDataPicksAFreeName() async throws {
        let store = makeStore()
        try directory.write(png, to: "photo.png")
        let second = try await store.createData(Data("2".utf8), in: directory.url, preferredName: "photo.png")
        let third = try await store.createData(Data("3".utf8), in: directory.url, preferredName: "photo.png")
        #expect(second.lastPathComponent == "photo 2.png")
        #expect(third.lastPathComponent == "photo 3.png")
        #expect(try contents(of: directory.file("photo.png")) == png)
        #expect(try contents(of: second) == Data("2".utf8))
        #expect(try directory.names() == ["photo 2.png", "photo 3.png", "photo.png"])
    }

    @Test func removalChecksContentsAndBound() async throws {
        let store = makeStore()
        let bytes = Data("safe".utf8)
        let url = try directory.write(bytes, to: "envelope.json")
        await #expect(throws: FileError.conflict) {
            try await store.removeItem(at: url, ifContentsMatch: Data("other".utf8), limit: 100)
        }
        await #expect(throws: FileError.tooLarge(limit: 3)) {
            try await store.removeItem(at: url, ifContentsMatch: bytes, limit: 3)
        }
        #expect(try contents(of: url) == bytes)
        try await store.removeItem(at: url, ifContentsMatch: bytes, limit: 100)
        #expect(try directory.names().isEmpty)
        await #expect(throws: FileError.notFound) {
            try await store.removeItemUnconditionally(at: url)
        }
    }

    @Test func removalWithoutExpectedBytesRemovesAFileButNeverADirectory() async throws {
        let store = makeStore()
        let url = try directory.write("x", to: "a.txt")
        try await store.removeItemUnconditionally(at: url)
        let folder = directory.file("folder")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        try directory.write("keep", to: "folder/inside.txt")
        await #expect(throws: FileError.unsupportedType) {
            try await store.removeItem(at: folder, ifContentsMatch: Data(), limit: 0)
        }
        await #expect(throws: FileError.unsupportedType) {
            try await store.removeItemUnconditionally(at: folder)
        }
        #expect(try directory.names() == ["folder"])
    }

    @Test func freeNamesKeepTarCompoundExtensions() async throws {
        let store = makeStore()
        try directory.write(Data("1".utf8), to: "archive.tar.gz")
        let second = try await store.createData(Data("2".utf8), in: directory.url, preferredName: "archive.tar.gz")
        let copy = try await store.duplicate(directory.file("archive.tar.gz"))
        #expect(second.lastPathComponent == "archive 2.tar.gz")
        #expect(copy.lastPathComponent == "archive copy.tar.gz")
    }

    @Test func sameBaseConcurrentEdits() async throws {
        let first = makeStore()
        let second = makeStore()
        let old = Data("old".utf8)
        let a = Data("abc".utf8)
        let b = Data("xyz".utf8)
        for n in 1...25 {
            let url = try directory.write(old, to: "file-\(n).txt")
            async let left = Result { () async throws(FileError) -> Void in
                try await first.writeData(a, to: url, replacing: old)
            }
            async let right = Result { () async throws(FileError) -> Void in
                try await second.writeData(b, to: url, replacing: old)
            }
            let results = await (left, right)
            switch results {
            case (.success, .failure(.conflict)): #expect(try contents(of: url) == a)
            case (.failure(.conflict), .success): #expect(try contents(of: url) == b)
            default:
                Issue.record("Expected one save and one conflict, got \(results)")
                return
            }
        }
    }

    @Test func savePreservesModeAndHandlesDataSlice() async throws {
        let store = makeStore()
        let bytes = Data(repeating: 63, count: 2_500_001).dropFirst()
        let url = try directory.write(bytes, to: "large")
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path())
        #expect(try await store.readData(at: url, limit: bytes.count) == bytes)
        try await store.writeData(Data("next".utf8), to: url, replacing: bytes)
        let mode = try FileManager.default.attributesOfItem(atPath: url.path())[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    #if os(macOS)
        @Test func replaceKeepsExtendedAttributesAndFinderTags() async throws {
            let store = makeStore()
            let url = try directory.write(Data("old".utf8), to: "tagged.md")
            let value = Array("kept".utf8)
            let path = url.path(percentEncoded: false)
            #expect(setxattr(path, "dev.altoswift.test", value, value.count, 0, 0) == 0)
            var tagged = url
            try tagged.setTagNames(["Red"])
            try await store.writeData(Data("new".utf8), to: url, replacing: Data("old".utf8))
            var buffer = [UInt8](repeating: 0, count: 16)
            let length = getxattr(path, "dev.altoswift.test", &buffer, buffer.count, 0, 0)
            #expect(length == value.count && Array(buffer.prefix(max(length, 0))) == value)
            #expect(try url.tagNames() == ["Red"])
            #expect(try contents(of: url) == Data("new".utf8))
        }
    #endif
}
