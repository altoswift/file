/// Receives one event per `FileStore` operation
///
/// Events carry an operation kind, an error case and a duration, never a path,
/// a name or file contents. The store calls the logger synchronously on its
/// executor, so implementations must return quickly.
public protocol FileLogger: Sendable {
    /// Called once when an operation finishes, successfully or not
    func fileOperation(_ event: FileEvent)
}

/// A finished `FileStore` operation, without paths or contents
public struct FileEvent: Sendable, Equatable {
    /// The public `FileStore` operation that ran
    ///
    /// A struct rather than an enum so that later versions can add operations
    /// without breaking a client's exhaustive `switch`
    public struct Operation: RawRepresentable, Hashable, Sendable, CustomStringConvertible {
        /// The operation's name, stable across versions, e.g. `"writeText"`
        public let rawValue: String

        /// Creates an operation from its name; the store uses the static values
        public init(rawValue: String) {
            self.rawValue = rawValue
        }

        /// The operation's name
        public var description: String { rawValue }

        /// `FileStore.readText(at:limit:)`
        public static let readText = Operation(rawValue: "readText")
        /// `FileStore.writeText(_:to:replacing:)`
        public static let writeText = Operation(rawValue: "writeText")
        /// `FileStore.createText(_:at:encoding:)` and `FileStore.createText(_:in:preferredName:)`
        public static let createText = Operation(rawValue: "createText")
        /// `FileStore.readData(at:limit:)`
        public static let readData = Operation(rawValue: "readData")
        /// `FileStore.writeData(_:to:replacing:)`
        public static let writeData = Operation(rawValue: "writeData")
        /// `FileStore.createData(_:at:)` and `FileStore.createData(_:in:preferredName:)`
        public static let createData = Operation(rawValue: "createData")
        /// Both conditional and unconditional removals
        public static let removeItem = Operation(rawValue: "removeItem")
        /// `FileStore.rename(_:to:)`
        public static let rename = Operation(rawValue: "rename")
        /// `FileStore.move(_:into:)`
        public static let move = Operation(rawValue: "move")
        /// `FileStore.duplicate(_:)`
        public static let duplicate = Operation(rawValue: "duplicate")
        /// `FileStore.withAccess(_:)`
        public static let access = Operation(rawValue: "access")
    }

    /// The operation that ran
    public let operation: Operation
    /// The failure, or `nil` when the operation succeeded
    public let error: FileError?
    /// Time spent on the store's executor, including coordination waits
    public let duration: Duration

    /// Creates an event; the store creates them, tests may too
    public init(operation: Operation, error: FileError?, duration: Duration) {
        self.operation = operation
        self.error = error
        self.duration = duration
    }
}
