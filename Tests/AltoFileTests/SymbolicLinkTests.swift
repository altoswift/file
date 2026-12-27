import AltoFile
import Foundation
import Testing

@Suite struct SymbolicLinkTests {
    let directory: TemporaryDirectory
    let target: URL
    let link: URL

    init() throws {
        directory = try TemporaryDirectory()
        target = try directory.write("target", to: "target.md")
        link = directory.file("link.md")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
    }

    @Test func savingThroughALinkReplacesTheTargetAndKeepsTheLink() async throws {
        let store = makeStore()
        let snapshot = try await store.readText(at: link, limit: 100)
        _ = try await store.writeText("edited", to: link, replacing: snapshot)
        #expect(symbolicLinkDestination(link) == target.path(percentEncoded: false))
        #expect(try contents(of: target) == Data("edited".utf8))

        try await store.writeData(Data("bytes".utf8), to: link, replacing: Data("edited".utf8))
        #expect(symbolicLinkDestination(link) == target.path(percentEncoded: false))
        #expect(try contents(of: target) == Data("bytes".utf8))
    }

    @Test func savingThroughALinkStillDetectsConflicts() async throws {
        let store = makeStore()
        let snapshot = try await store.readText(at: link, limit: 100)
        try Data("external".utf8).write(to: target)
        await #expect(throws: FileError.conflict) {
            _ = try await store.writeText("mine", to: link, replacing: snapshot)
        }
        #expect(try contents(of: target) == Data("external".utf8))
        #expect(symbolicLinkDestination(link) != nil)
    }

    @Test func renamingALinkRenamesTheLink() async throws {
        let store = makeStore()
        let renamed = try await store.rename(link, to: "alias.md")
        #expect(symbolicLinkDestination(renamed) == target.path(percentEncoded: false))
        #expect(try contents(of: target) == Data("target".utf8))
        #expect(try directory.names() == ["alias.md", "target.md"])
    }

    @Test func movingALinkMovesTheLink() async throws {
        let store = makeStore()
        let folder = directory.file("folder")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let moved = try await store.move(link, into: folder)
        #expect(symbolicLinkDestination(moved) == target.path(percentEncoded: false))
        #expect(try directory.names() == ["folder", "target.md"])
    }

    @Test func removingALinkNeverRemovesItsTarget() async throws {
        let store = makeStore()
        await #expect(throws: FileError.conflict) {
            try await store.removeItem(at: link, ifContentsMatch: Data("other".utf8), limit: 100)
        }
        #expect(symbolicLinkDestination(link) != nil)
        try await store.removeItem(at: link, ifContentsMatch: Data("target".utf8), limit: 100)
        #expect(try directory.names() == ["target.md"])
        #expect(try contents(of: target) == Data("target".utf8))
    }

    @Test func removingALinkToADirectoryRemovesOnlyTheLink() async throws {
        let store = makeStore()
        let folder = directory.file("folder")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        try directory.write("keep", to: "folder/inside.md")
        let folderLink = directory.file("folder-link")
        try FileManager.default.createSymbolicLink(at: folderLink, withDestinationURL: folder)
        try await store.removeItemUnconditionally(at: folderLink)
        #expect(try contents(of: folder.appendingPathComponent("inside.md")) == Data("keep".utf8))
        #expect(try directory.names() == ["folder", "link.md", "target.md"])
    }

    @Test func creationNeverReplacesALinkEvenADanglingOne() async throws {
        let store = makeStore()
        let dangling = directory.file("dangling.md")
        try FileManager.default.createSymbolicLink(
            atPath: dangling.path(percentEncoded: false), withDestinationPath: "missing.md")
        await #expect(throws: FileError.alreadyExists) { _ = try await store.createText("x", at: link) }
        await #expect(throws: FileError.alreadyExists) { try await store.createData(Data(), at: dangling) }
        await #expect(throws: FileError.conflict) { try await store.writeData(Data(), to: dangling, replacing: nil) }
        #expect(try contents(of: target) == Data("target".utf8))
        #expect(symbolicLinkDestination(dangling) == "missing.md")
        #expect(try directory.names() == ["dangling.md", "link.md", "target.md"])
    }

    @Test func duplicatingALinkCopiesItsTargetContents() async throws {
        let store = makeStore()
        let copy = try await store.duplicate(link)
        #expect(copy.lastPathComponent == "link copy.md")
        #expect(symbolicLinkDestination(copy) == nil)
        #expect(try contents(of: copy) == Data("target".utf8))
    }
}
