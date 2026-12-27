import AltoFile
import Foundation
import Testing

@Suite struct RelocationTests {
    let directory: TemporaryDirectory
    init() throws { directory = try TemporaryDirectory() }

    @Test func renamePreservesBytesAndAllowsACaseOnlyChange() async throws {
        let store = makeStore()
        let bytes = Data([0xFF, 0xFE]) + "Café 📝\r\n".data(using: .utf16LittleEndian)!
        let source = try directory.write(bytes, to: "Original.md")
        let renamed = try await store.rename(source, to: "original.md")
        #expect(renamed.lastPathComponent == "original.md")
        #expect(try contents(of: renamed) == bytes)
        #expect(try directory.names() == ["original.md"])
    }

    @Test func renameOntoAnExistingNameFailsAndChangesNeitherFile() async throws {
        let store = makeStore()
        let source = try directory.write("source", to: "source.md")
        let existing = try directory.write("existing", to: "existing.md")
        await #expect(throws: FileError.alreadyExists) { _ = try await store.rename(source, to: "existing.md") }
        #expect(try contents(of: source) == Data("source".utf8))
        #expect(try contents(of: existing) == Data("existing".utf8))
    }

    @Test func concurrentRenamesToOneNameLetExactlyOneWin() async throws {
        let first = try directory.write("first", to: "first.md")
        let second = try directory.write("second", to: "second.md")
        async let a = Result { () async throws(FileError) -> URL in try await makeStore().rename(first, to: "final.md")
        }
        async let b = Result { () async throws(FileError) -> URL in try await makeStore().rename(second, to: "final.md")
        }
        let results = await [a, b]
        #expect(results.filter { (try? $0.get()) != nil }.count == 1)
        #expect(results.contains { if case .failure(.alreadyExists) = $0 { true } else { false } })
        #expect(try directory.names().count == 2)
        let survivor = try contents(of: directory.file("final.md"))
        #expect(survivor == Data("first".utf8) || survivor == Data("second".utf8))
    }

    @Test func renameOntoAnExistingDirectoryOrLinkFails() async throws {
        let store = makeStore()
        let source = try directory.write("source", to: "source.md")
        try FileManager.default.createDirectory(at: directory.file("folder"), withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(
            atPath: directory.file("dangling").path(percentEncoded: false),
            withDestinationPath: "nowhere")
        await #expect(throws: FileError.alreadyExists) { _ = try await store.rename(source, to: "folder") }
        await #expect(throws: FileError.alreadyExists) { _ = try await store.rename(source, to: "dangling") }
        #expect(try directory.names() == ["dangling", "folder", "source.md"])
    }

    @Test func renameRejectsNamesThatAreNotABasename() async throws {
        let store = makeStore()
        let source = try directory.write("source", to: "source.md")
        let tooLong = String(repeating: "é", count: 128)
        for name in [
            "", ".", "..", "../escaped.md", "new/name.md", "name:part.md", "line\nbreak.md", "null\0.md", tooLong,
        ] {
            await #expect(throws: FileError.invalidName, "Accepted \(name.debugDescription)") {
                _ = try await store.rename(source, to: name)
            }
        }
        #expect(try directory.names() == ["source.md"])
        let longest = String(repeating: "a", count: 252) + ".md"
        let renamed = try await store.rename(source, to: longest)
        #expect(renamed.lastPathComponent == longest)
    }

    @Test func renameMovesADirectoryAndFailsForAMissingItem() async throws {
        let store = makeStore()
        let folder = directory.file("Drafts")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        try directory.write("x", to: "Drafts/note.md")
        let renamed = try await store.rename(folder, to: "Archive")
        #expect(try contents(of: renamed.appendingPathComponent("note.md")) == Data("x".utf8))
        await #expect(throws: FileError.notFound) { _ = try await store.rename(folder, to: "Other") }
    }

    @Test func moveNeverOverwrites() async throws {
        let store = makeStore()
        let target = directory.file("target")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        let source = try directory.write("source", to: "note.md")
        let occupant = try directory.write("occupant", to: "target/note.md")
        await #expect(throws: FileError.alreadyExists) { _ = try await store.move(source, into: target) }
        #expect(try contents(of: source) == Data("source".utf8))
        #expect(try contents(of: occupant) == Data("occupant".utf8))

        try FileManager.default.removeItem(at: occupant)
        let moved = try await store.move(source, into: target)
        #expect(moved.lastPathComponent == "note.md")
        #expect(try contents(of: moved) == Data("source".utf8))
        #expect(try directory.names() == ["target"])
    }

    @Test func moveIntoTheSameDirectoryIsANoOpAndInvalidDestinationsFail() async throws {
        let store = makeStore()
        let source = try directory.write("source", to: "note.md")
        #expect(try await store.move(source, into: directory.url) == source)
        await #expect(throws: FileError.notFound) { _ = try await store.move(source, into: directory.file("missing")) }
        let file = try directory.write("file", to: "file.txt")
        await #expect(throws: FileError.unsupportedType) { _ = try await store.move(source, into: file) }
        #expect(try contents(of: source) == Data("source".utf8))
    }

    @Test func duplicatePicksCopyNames() async throws {
        let store = makeStore()
        let bytes = Data([0x00, 0xFF, 0x10])
        let source = try directory.write(bytes, to: "photo.png")
        let first = try await store.duplicate(source)
        let second = try await store.duplicate(source)
        #expect(first.lastPathComponent == "photo copy.png")
        #expect(second.lastPathComponent == "photo copy 2.png")
        #expect(try contents(of: first) == bytes)
        #expect(try contents(of: second) == bytes)
        let readme = try directory.write("r", to: "README")
        #expect(try await store.duplicate(readme).lastPathComponent == "README copy")
        #expect(try directory.names() == ["README", "README copy", "photo copy 2.png", "photo copy.png", "photo.png"])
    }

    @Test func duplicateRefusesDirectoriesAndMissingFiles() async throws {
        let store = makeStore()
        let folder = directory.file("folder")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        await #expect(throws: FileError.unsupportedType) { _ = try await store.duplicate(folder) }
        await #expect(throws: FileError.notFound) { _ = try await store.duplicate(directory.file("missing")) }
        #expect(try directory.names() == ["folder"])
    }
}
