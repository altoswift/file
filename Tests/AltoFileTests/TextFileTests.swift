import AltoFile
import Foundation
import Testing

@Suite struct TextFileTests {
    let directory: TemporaryDirectory
    init() throws { directory = try TemporaryDirectory() }

    @Test func unchangedTextWritesIdenticalBytesForEveryEncodingAndLineEnding() async throws {
        let store = makeStore()
        for (index, encoding) in TextSnapshotTests.encodings.enumerated() {
            for (lineEnding, separator) in TextSnapshotTests.lineEndings {
                let bytes = TextSnapshotTests.bytes(["Café 📝", "second", ""].joined(separator: separator), encoding)
                let url = try directory.write(bytes, to: "note-\(index)-\(lineEnding).txt")
                let snapshot = try await store.readText(at: url, limit: 1 << 20)
                let rewritten = try await store.writeText(snapshot.text, to: url, replacing: snapshot)
                #expect(rewritten == snapshot)
                #expect(try contents(of: url) == bytes)

                let edited = try await store.writeText(snapshot.text + "added\n", to: url, replacing: rewritten)
                let reread = try await store.readText(at: url, limit: 1 << 20)
                #expect(reread == edited)
                #expect(reread.encoding == encoding)
                #expect(reread.lineEnding == lineEnding)
            }
        }
    }

    @Test func lineEndingSurvivesAnEditThatRemovesEveryLineBreak() async throws {
        let store = makeStore()
        let url = try directory.write("one\r\ntwo\r\n", to: "note.md")
        let original = try await store.readText(at: url, limit: 1 << 20)
        let single = try await store.writeText("single", to: url, replacing: original)
        #expect(single.lineEnding == .crlf)
        _ = try await store.writeText("a\nb", to: url, replacing: single)
        #expect(try contents(of: url) == Data("a\r\nb".utf8))
    }

    @Test func writeFailsWithConflictWhenTheDiskChangedSinceTheRead() async throws {
        let store = makeStore()
        let url = try directory.write("original", to: "note.md")
        let snapshot = try await store.readText(at: url, limit: 1 << 20)
        try Data("external".utf8).write(to: url)
        await #expect(throws: FileError.conflict) {
            _ = try await store.writeText("mine", to: url, replacing: snapshot)
        }
        #expect(try contents(of: url) == Data("external".utf8))
    }

    @Test func writeAfterAnExternalDeletionFailsWithoutRecreatingTheFile() async throws {
        let store = makeStore()
        let url = try directory.write("original", to: "note.md")
        let snapshot = try await store.readText(at: url, limit: 1 << 20)
        try FileManager.default.removeItem(at: url)
        await #expect(throws: FileError.notFound) {
            _ = try await store.writeText("mine", to: url, replacing: snapshot)
        }
        #expect(try directory.names().isEmpty)
    }

    @Test func invalidTextDoesNotModifyTheFile() async throws {
        let store = makeStore()
        let url = try directory.write("safe", to: "note.md")
        let snapshot = try await store.readText(at: url, limit: 1 << 20)
        await #expect(throws: FileError.unsupportedEncoding) {
            _ = try await store.writeText("binary\0", to: url, replacing: snapshot)
        }
        #expect(try contents(of: url) == Data("safe".utf8))
    }

    @Test func readOnlyFileIsNotReplacedThroughAWritableDirectory() async throws {
        let store = makeStore()
        let url = try directory.write("read only", to: "note.md")
        let snapshot = try await store.readText(at: url, limit: 1 << 20)
        try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: url.path(percentEncoded: false))
        defer {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o600], ofItemAtPath: url.path(percentEncoded: false))
        }
        await #expect(throws: FileError.permissionDenied) {
            _ = try await store.writeText("edited", to: url, replacing: snapshot)
        }
        #expect(try contents(of: url) == Data("read only".utf8))
    }

    @Test func readRespectsItsByteLimit() async throws {
        let store = makeStore()
        let url = try directory.write("four", to: "note.md")
        await #expect(throws: FileError.tooLarge(limit: 3)) { _ = try await store.readText(at: url, limit: 3) }
        #expect(try await store.readText(at: url, limit: 4).text == "four")
        let empty = try directory.write("", to: "empty.md")
        #expect(try await store.readText(at: empty, limit: 0).text.isEmpty)
    }

    @Test func readingADirectoryOrAMissingFileFails() async throws {
        let store = makeStore()
        await #expect(throws: FileError.unsupportedType) { _ = try await store.readText(at: directory.url, limit: 100) }
        await #expect(throws: FileError.notFound) {
            _ = try await store.readText(at: directory.file("missing"), limit: 100)
        }
    }

    @Test func createTextNeverOverwrites() async throws {
        let store = makeStore()
        let url = try directory.write("existing", to: "note.md")
        await #expect(throws: FileError.alreadyExists) { _ = try await store.createText("new", at: url) }
        #expect(try contents(of: url) == Data("existing".utf8))

        let created = try await store.createText("hello\r\n", at: directory.file("new.md"), encoding: .utf16LE)
        #expect(created.encoding == .utf16LE)
        #expect(created.lineEnding == .crlf)
        #expect(try contents(of: directory.file("new.md")) == created.bytes)
        #expect(try directory.names() == ["new.md", "note.md"])
    }

    @Test func createTextInAMissingDirectoryFails() async throws {
        let store = makeStore()
        await #expect(throws: FileError.notFound) {
            _ = try await store.createText("x", at: directory.url.appendingPathComponent("missing/note.md"))
        }
    }

    @Test func createTextRejectsMixedLineEndings() async throws {
        let store = makeStore()
        await #expect(throws: FileError.mixedLineEndings) {
            _ = try await store.createText("a\r\nb\n", at: directory.file("note.md"))
        }
        #expect(try directory.names().isEmpty)
    }

    @Test func freeNamesSkipFilesDirectoriesAndLinksDuringConcurrentCreation() async throws {
        let original = Data([0xEF, 0xBB, 0xBF, 0xFF, 0x00])
        let existing = try directory.write(original, to: "Untitled.md")
        try FileManager.default.createSymbolicLink(at: directory.file("Untitled 2.md"), withDestinationURL: existing)
        try FileManager.default.createDirectory(at: directory.file("Untitled 3.md"), withIntermediateDirectories: false)
        let root = directory.url
        async let first = makeStore().createText("first", in: root, preferredName: "Untitled.md")
        async let second = makeStore().createText("second", in: root, preferredName: "Untitled.md")
        let results = try await [first, second]
        #expect(Set(results.map(\.url.lastPathComponent)) == ["Untitled 4.md", "Untitled 5.md"])
        #expect(try contents(of: results[0].url) == Data("first".utf8))
        #expect(try contents(of: results[1].url) == Data("second".utf8))
        #expect(try contents(of: existing) == original)
        #expect(symbolicLinkDestination(directory.file("Untitled 2.md")) == existing.path(percentEncoded: false))
        #expect(Set(try directory.names()) == Set((1...5).map { $0 == 1 ? "Untitled.md" : "Untitled \($0).md" }))
    }

    @Test func createTextRejectsAnInvalidPreferredName() async throws {
        let store = makeStore()
        for name in ["", ".", "..", "a/b.md", "../escape.md"] {
            await #expect(throws: FileError.invalidName) {
                _ = try await store.createText("x", in: directory.url, preferredName: name)
            }
        }
        #expect(try directory.names().isEmpty)
    }

    @Test func ambiguousUTF8PrefixNeverChangesTheDisk() async throws {
        let store = makeStore()
        let url = try directory.write("original", to: "note")
        let original = try await store.readText(at: url, limit: 100)
        let text = "\u{FEFF}edit"
        #expect(throws: FileError.unsupportedEncoding) { try original.encoded(text) }
        await #expect(throws: FileError.unsupportedEncoding) {
            _ = try await store.writeText(text, to: url, replacing: original)
        }
        await #expect(throws: FileError.unsupportedEncoding) {
            _ = try await store.createText(text, at: directory.file("new"))
        }
        await #expect(throws: FileError.unsupportedEncoding) {
            _ = try await store.createText(text, in: directory.url, preferredName: "note")
        }
        #expect(try contents(of: url) == original.bytes)
        #expect(try directory.names() == ["note"])
    }

    @Test func markedEncodingsPreserveLeadingTextCharacter() async throws {
        let store = makeStore()
        for encoding in [TextEncoding.utf8BOM, .utf16LE, .utf16BE] {
            let url = directory.file("note-\(encoding)")
            let text = "\u{FEFF}edit"
            let created = try await store.createText(text, at: url, encoding: encoding)
            #expect(created.text == text)
            #expect(created.bytes == TextSnapshotTests.bytes(text, encoding))
            let written = try await store.writeText(text + "ed", to: url, replacing: created)
            let reread = try await store.readText(at: url, limit: 100)
            #expect(reread == written)
            #expect(reread.text == text + "ed")
            #expect(reread.encoding == encoding)
        }
    }
}
