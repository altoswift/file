import Dispatch

/// A serial executor for blocking file I/O
///
/// Each executor owns a dispatch queue, so blocking calls never occupy Swift's
/// cooperative thread pool. Work queued behind a blocked operation waits for it:
/// apps create one executor per kind of work (documents, navigation, search…)
/// so that a slow provider in one does not delay the others.
public final class FileExecutor: SerialExecutor, Sendable {
    private let queue: DispatchQueue

    /// Creates an executor with its own serial queue; `label` names the queue in debuggers
    public init(_ label: String) {
        queue = DispatchQueue(label: "AltoFile." + label, qos: .userInitiated)
    }

    /// Runs `job` on this executor's queue
    public func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        let executor = asUnownedSerialExecutor()
        queue.async { job.runSynchronously(on: executor) }
    }

    /// Traps unless the caller runs on this executor's queue
    public func checkIsolated() {
        dispatchPrecondition(condition: .onQueue(queue))
    }
}
