import Foundation
import Testing

@testable import AltoFile

@Suite struct TextSnapshotTests {
    static let encodings: [TextEncoding] = [.utf8, .utf8BOM, .utf16LE, .utf16BE]
    static let lineEndings: [(LineEnding, String)] = [(.lf, "\n"), (.crlf, "\r\n"), (.cr, "\r")]

    static func bytes(_ text: String, _ encoding: TextEncoding) -> Data {
        switch encoding {
        case .utf8: Data(text.utf8)
        case .utf8BOM: Data([0xEF, 0xBB, 0xBF]) + Data(text.utf8)
        case .utf16LE: Data([0xFF, 0xFE]) + text.data(using: .utf16LittleEndian)!
        case .utf16BE: Data([0xFE, 0xFF]) + text.data(using: .utf16BigEndian)!
        }
    }

    @Test func everyEncodingAndLineEndingRoundTripsByteForByte() throws {
        for encoding in Self.encodings {
            for (lineEnding, separator) in Self.lineEndings {
                let source = ["Hello café 📝", "e\u{301} combining", "\ttab", ""].joined(separator: separator)
                let bytes = Self.bytes(source, encoding)
                let snapshot = try TextSnapshot(bytes: bytes)
                #expect(snapshot.encoding == encoding)
                #expect(snapshot.lineEnding == lineEnding)
                #expect(snapshot.bytes == bytes)
                #expect(!snapshot.text.contains("\r"))
                #expect(try snapshot.encoded(snapshot.text) == bytes)

                let edited = try TextSnapshot(bytes: snapshot.encoded(snapshot.text + "New\n"))
                #expect(edited.encoding == encoding)
                #expect(edited.lineEnding == lineEnding)
                #expect(edited.text == snapshot.text + "New\n")
            }
        }
    }

    @Test func textWithoutLineBreaksDefaultsToLineFeed() throws {
        let snapshot = try TextSnapshot(bytes: Data("single line".utf8))
        #expect(snapshot.lineEnding == .lf)
        #expect(snapshot.text == "single line")
    }

    @Test func encodingWritesAnyInputLineBreakWithTheSnapshotLineEnding() throws {
        let snapshot = try TextSnapshot(bytes: Data("a\r\nb".utf8))
        #expect(try snapshot.encoded("x\ny\r\nz\rw") == Data("x\r\ny\r\nz\r\nw".utf8))
    }

    @Test func rejectsBinaryInvalidEncodingAndMixedLineEndings() {
        #expect(throws: FileError.unsupportedEncoding) { try TextSnapshot(bytes: Data([0, 1, 2])) }
        #expect(throws: FileError.unsupportedEncoding) { try TextSnapshot(bytes: Data([0xFF])) }
        #expect(throws: FileError.unsupportedEncoding) { try TextSnapshot(bytes: Data("one\0two".utf8)) }
        #expect(throws: FileError.mixedLineEndings) { try TextSnapshot(bytes: Data("one\r\ntwo\n".utf8)) }
        #expect(throws: FileError.mixedLineEndings) { try TextSnapshot(bytes: Data("one\rtwo\n".utf8)) }
    }

    @Test func aSecondByteOrderMarkStaysInTheText() throws {
        let doubleBOM = Data([0xFF, 0xFE, 0xFF, 0xFE]) + "x".data(using: .utf16LittleEndian)!
        let snapshot = try TextSnapshot(bytes: doubleBOM)
        #expect(snapshot.text == "\u{FEFF}x")
        #expect(try snapshot.encoded(snapshot.text) == doubleBOM)
    }

    @Test func encodedRejectsNUL() throws {
        let snapshot = try TextSnapshot(bytes: Data("safe".utf8))
        #expect(throws: FileError.unsupportedEncoding) { try snapshot.encoded("nul\0") }
    }

    @Test func freeNamesSplitOnTheLastExtensionExceptTar() {
        #expect(FileName.numbered("Untitled.md", attempt: 1) == "Untitled.md")
        #expect(FileName.numbered("Untitled.md", attempt: 2) == "Untitled 2.md")
        #expect(FileName.numbered("README", attempt: 3) == "README 3")
        #expect(FileName.numbered(".env", attempt: 2) == ".env 2")
        #expect(FileName.numbered("archive.tar.gz", attempt: 2) == "archive 2.tar.gz")
        #expect(FileName.copy("photo.png", attempt: 1) == "photo copy.png")
        #expect(FileName.copy("photo.png", attempt: 2) == "photo copy 2.png")
    }

    @Test func controlCharactersOtherThanNULRoundTrip() throws {
        let bytes = Data("page\u{0C}break \u{1B}[1mbold\u{1B}[0m bell\u{07}\n".utf8)
        let snapshot = try TextSnapshot(bytes: bytes)
        #expect(try snapshot.encoded(snapshot.text) == bytes)
    }

    @Test func utf8ByteOrderMarkIsConsumedExactlyOnce() throws {
        let bytes = Data([0xEF, 0xBB, 0xBF, 0xEF, 0xBB, 0xBF, 0x61])
        let snapshot = try TextSnapshot(bytes: bytes)
        #expect(snapshot.encoding == .utf8BOM)
        #expect(snapshot.text == "\u{FEFF}a")
        #expect(try snapshot.encoded(snapshot.text) == bytes)

        let plain = try TextSnapshot(bytes: Data())
        #expect(throws: FileError.unsupportedEncoding) { try plain.encoded(snapshot.text) }
        #expect(try plain.encoded("a\u{FEFF}") == Data([0x61, 0xEF, 0xBB, 0xBF]))
    }
}
