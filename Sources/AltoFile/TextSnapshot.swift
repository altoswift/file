import Foundation

/// A text file encoding; the BOM is part of the encoding
public enum TextEncoding: Sendable, Hashable {
    /// UTF-8 without a byte order mark
    case utf8
    /// UTF-8 starting with `EF BB BF`
    case utf8BOM
    /// UTF-16 little endian starting with `FF FE`
    case utf16LE
    /// UTF-16 big endian starting with `FE FF`
    case utf16BE

    var byteOrderMark: Data {
        switch self {
        case .utf8: Data()
        case .utf8BOM: Data([0xEF, 0xBB, 0xBF])
        case .utf16LE: Data([0xFF, 0xFE])
        case .utf16BE: Data([0xFE, 0xFF])
        }
    }

    var stringEncoding: String.Encoding {
        switch self {
        case .utf8, .utf8BOM: .utf8
        case .utf16LE: .utf16LittleEndian
        case .utf16BE: .utf16BigEndian
        }
    }

    /// Without a BOM the only candidate is UTF-8
    static func detect(_ bytes: Data) -> TextEncoding {
        if bytes.starts(with: [0xFF, 0xFE]) { return .utf16LE }
        if bytes.starts(with: [0xFE, 0xFF]) { return .utf16BE }
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { return .utf8BOM }
        return .utf8
    }

    /// The BOM followed by `string`'s scalars, unchanged
    func encode(_ string: String) throws(FileError) -> Data {
        switch self {
        case .utf8, .utf8BOM:
            // A leading U+FEFF would be consumed as a BOM on the next read.
            if self == .utf8 && string.unicodeScalars.first == "\u{FEFF}" { throw .unsupportedEncoding }
            return byteOrderMark + Data(string.utf8)
        case .utf16LE, .utf16BE:
            guard let body = string.data(using: stringEncoding) else { throw .unsupportedEncoding }
            return byteOrderMark + body
        }
    }
}

/// The line ending a text file uses
public enum LineEnding: Sendable, Hashable {
    /// `\n`; also the default for text without any line break
    case lf
    /// `\r\n`
    case crlf
    /// `\r`
    case cr

    var utf8: [UInt8] {
        switch self {
        case .lf: [0x0A]
        case .crlf: [0x0D, 0x0A]
        case .cr: [0x0D]
        }
    }
}

/// What `TextSnapshot` does with text that mixes line endings
public enum MixedLineEndings: Sendable, Hashable {
    /// Fail with `.mixedLineEndings`, so a save can never rewrite line endings the user did not touch
    case reject
}

/// Text read from a file together with the exact bytes it came from
///
/// `bytes` doubles as the optimistic concurrency token: a write states the
/// snapshot it replaces and fails with `.conflict` when the disk holds anything
/// else. `text` always uses `\n`; `encoded(_:)` restores the file's encoding,
/// BOM and line ending, so unchanged text produces identical bytes.
public struct TextSnapshot: Sendable, Equatable {
    /// The bytes on disk, BOM included
    public let bytes: Data
    /// The decoded text, with every line ending as `\n`
    public let text: String
    /// The detected encoding
    public let encoding: TextEncoding
    /// The detected line ending
    public let lineEnding: LineEnding

    /// Decodes `bytes`
    ///
    /// Fails with `.unsupportedEncoding` when the bytes are not UTF-8 or BOM-marked
    /// UTF-16, contain a NUL character (binary content), or would not encode back
    /// to the same bytes; with `.mixedLineEndings` when line endings differ.
    public init(bytes: Data, mixedLineEndings: MixedLineEndings = .reject) throws(FileError) {
        let encoding = TextEncoding.detect(bytes)
        let body = bytes.dropFirst(encoding.byteOrderMark.count)
        // The BOM has already been consumed. Preserve a second one as text.
        let decoded: String?
        switch encoding {
        case .utf8, .utf8BOM: decoded = String(validating: body, as: UTF8.self)
        case .utf16LE, .utf16BE: decoded = String(data: body, encoding: encoding.stringEncoding)
        }
        guard let decoded else { throw .unsupportedEncoding }
        try Self.validateCharacters(decoded)
        let normalized = Self.normalizeLineEndings(decoded)
        if normalized.isMixed {
            switch mixedLineEndings {
            case .reject: throw .mixedLineEndings
            }
        }
        self.bytes = bytes
        self.text = normalized.text
        self.encoding = encoding
        self.lineEnding = normalized.lineEnding
        // Byte-exact round trip is the contract: refuse any decoding that would
        // not encode back to the same bytes rather than rewrite them on save.
        guard try encoded(text) == bytes else { throw .unsupportedEncoding }
    }

    init(validatedBytes bytes: Data, text: String, encoding: TextEncoding, lineEnding: LineEnding) {
        self.bytes = bytes
        self.text = text
        self.encoding = encoding
        self.lineEnding = lineEnding
    }

    /// Bytes for `text` in this snapshot's encoding, BOM and line ending
    ///
    /// Any `\r\n` or `\r` in `text` is written with this snapshot's line ending.
    /// Throws `.unsupportedEncoding` for NUL or a leading U+FEFF in BOM-less UTF-8.
    public func encoded(_ text: String) throws(FileError) -> Data {
        try encodedSnapshot(text).bytes
    }

    /// Keep the previous line ending even if this edit removes every line break.
    func encodedSnapshot(_ text: String) throws(FileError) -> TextSnapshot {
        try Self.validateCharacters(text)
        let normalized = Self.normalizeLineEndings(text).text
        var output = normalized
        if lineEnding != .lf {
            var utf8: [UInt8] = []
            utf8.reserveCapacity(normalized.utf8.count)
            for byte in normalized.utf8 {
                if byte == 0x0A { utf8.append(contentsOf: lineEnding.utf8) } else { utf8.append(byte) }
            }
            output = String(decoding: utf8, as: UTF8.self)
        }
        return TextSnapshot(
            validatedBytes: try encoding.encode(output), text: normalized,
            encoding: encoding, lineEnding: lineEnding)
    }

    /// NUL marks binary content; other control characters (form feed, escape…) are
    /// valid text and round-trip unchanged. A 0x00 byte in UTF-8 is always U+0000
    static func validateCharacters(_ string: String) throws(FileError) {
        if string.utf8.contains(0x00) { throw .unsupportedEncoding }
    }

    /// Works on UTF-8 bytes: `\r` and `\n` never occur inside a multi-byte sequence
    static func normalizeLineEndings(_ string: String) -> (text: String, lineEnding: LineEnding, isMixed: Bool) {
        let source = string.utf8
        guard source.contains(0x0D) else { return (string, .lf, false) }
        var crlf = 0
        var lf = 0
        var cr = 0
        var output: [UInt8] = []
        output.reserveCapacity(source.count)
        var index = source.startIndex
        while index != source.endIndex {
            let byte = source[index]
            source.formIndex(after: &index)
            switch byte {
            case 0x0D:
                if index != source.endIndex, source[index] == 0x0A {
                    source.formIndex(after: &index)
                    crlf += 1
                } else {
                    cr += 1
                }
                output.append(0x0A)
            case 0x0A:
                lf += 1
                output.append(0x0A)
            default:
                output.append(byte)
            }
        }
        let kinds = (crlf > 0 ? 1 : 0) + (lf > 0 ? 1 : 0) + (cr > 0 ? 1 : 0)
        let lineEnding: LineEnding = crlf > 0 ? .crlf : cr > 0 ? .cr : .lf
        return (String(decoding: output, as: UTF8.self), lineEnding, kinds > 1)
    }
}
