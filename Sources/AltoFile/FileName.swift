import Foundation

/// Basename validation and free-name generation
enum FileName {
    static let maximumUTF8Length = 255
    static let maximumAttempts = 10_000

    /// Accepts a single path component as given: no trimming, no normalization
    static func validate(_ name: String) throws(FileError) {
        guard !name.isEmpty, name != ".", name != "..",
            name.utf8.count <= maximumUTF8Length,
            !name.contains("/"), !name.contains(":"),
            !name.unicodeScalars.contains(where: {
                CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0)
            })
        else { throw .invalidName }
    }

    /// `archive.tar.gz` splits as `archive` + `tar.gz` (a `.tar` before the last
    /// extension belongs to it); a leading dot (`.env`) or a trailing dot (`Notes.`)
    /// is part of the stem
    static func split(_ name: String) -> (stem: String, pathExtension: String?) {
        guard let (stem, last) = splitLast(name) else { return (name, nil) }
        if let (inner, tar) = splitLast(stem), tar.lowercased() == "tar" { return (inner, "\(tar).\(last)") }
        return (stem, last)
    }

    private static func splitLast(_ name: String) -> (stem: String, pathExtension: String)? {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex,
            name.index(after: dot) != name.endIndex
        else { return nil }
        return (String(name[..<dot]), String(name[name.index(after: dot)...]))
    }

    /// `Name.ext`, `Name 2.ext`, `Name 3.ext`…
    static func numbered(_ name: String, attempt: Int) -> String {
        guard attempt > 1 else { return name }
        let (stem, pathExtension) = split(name)
        return join("\(stem) \(attempt)", pathExtension)
    }

    /// `Name copy.ext`, `Name copy 2.ext`…
    static func copy(_ name: String, attempt: Int) -> String {
        let (stem, pathExtension) = split(name)
        return join(attempt == 1 ? "\(stem) copy" : "\(stem) copy \(attempt)", pathExtension)
    }

    private static func join(_ stem: String, _ pathExtension: String?) -> String {
        pathExtension.map { "\(stem).\($0)" } ?? stem
    }
}
