import AltoFile
import Foundation
import Testing
import os

private final class DeletionObserver: NSObject, NSFilePresenter, Sendable {
    let presentedItemURL: URL?
    let presentedItemOperationQueue = OperationQueue()
    let deletions = OSAllocatedUnfairLock(initialState: 0)
    private let prepare: @Sendable () throws -> Void

    init(_ url: URL, prepare: @escaping @Sendable () throws -> Void = {}) {
        presentedItemURL = url
        self.prepare = prepare
    }

    func accommodatePresentedItemDeletion(completionHandler: @escaping @Sendable ((any Error)?) -> Void) {
        deletions.withLock { $0 += 1 }
        do {
            try prepare()
            completionHandler(nil)
        } catch {
            completionHandler(error)
        }
    }
}

@Suite struct PresenterTests {
    @Test func savingDoesNotAnnounceDeletion() async throws {
        let temp = try TemporaryDirectory()
        let url = try temp.write("old", to: "original.txt")
        let observer = DeletionObserver(url)
        NSFileCoordinator.addFilePresenter(observer)
        defer { NSFileCoordinator.removeFilePresenter(observer) }
        try await makeStore().writeData(Data("new".utf8), to: url, replacing: Data("old".utf8))
        let count = observer.deletions.withLock { $0 }
        #expect(count == 0)
    }

    @Test func failedCreateShouldNotAskPresenterToDelete() async throws {
        let temp = try TemporaryDirectory()
        let url = try temp.write("old", to: "existing.txt")
        let observer = DeletionObserver(url)
        NSFileCoordinator.addFilePresenter(observer)
        defer { NSFileCoordinator.removeFilePresenter(observer) }
        await #expect(throws: FileError.alreadyExists) {
            try await makeStore().createData(Data("new".utf8), at: url)
        }
        #expect(try contents(of: url) == Data("old".utf8))
        let count = observer.deletions.withLock { $0 }
        #expect(count == 0)
    }

    @Test func onlyMatchingRemovalAsksPresenterToPrepareForDeletion() async throws {
        let temp = try TemporaryDirectory()
        let url = try temp.write("old", to: "original.txt")
        let observer = DeletionObserver(url)
        NSFileCoordinator.addFilePresenter(observer)
        defer { NSFileCoordinator.removeFilePresenter(observer) }
        let store = makeStore()
        await #expect(throws: FileError.conflict) {
            try await store.removeItem(at: url, ifContentsMatch: Data("new".utf8), limit: 3)
        }
        #expect(observer.deletions.withLock { $0 } == 0)
        try await store.removeItem(at: url, ifContentsMatch: Data("old".utf8), limit: 3)
        #expect(observer.deletions.withLock { $0 } == 1)
    }

    @Test func removalRechecksChangesMadeWhilePresentersPrepare() async throws {
        let temp = try TemporaryDirectory()
        let url = try temp.write("old", to: "changed.txt")
        let updated = Data("new".utf8)
        let observer = DeletionObserver(url) { try updated.write(to: url) }
        NSFileCoordinator.addFilePresenter(observer)
        defer { NSFileCoordinator.removeFilePresenter(observer) }

        await #expect(throws: FileError.conflict) {
            try await makeStore().removeItem(at: url, ifContentsMatch: Data("old".utf8), limit: 3)
        }
        #expect(try contents(of: url) == updated)
    }
}
