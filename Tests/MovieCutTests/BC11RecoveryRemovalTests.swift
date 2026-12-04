import XCTest
import MovieCutCore
@testable import MovieCut

/// BC11-09: 写しの削除は書き込みと同じ直列キューに積み、メインスレッドは書き込み完了を待たない。
@MainActor
final class BC11RecoveryRemovalTests: XCTestCase {
    private func tempDir() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("bc11-09-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    func testRemovalDoesNotBlockMainWhileQueueIsBusyAndStillDeletesAfter() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let m = ProjectModel(project: .new()); m.notices = OneTimeNotices()
        let file = dir.appendingPathComponent(AutosaveRecovery.fileName(sessionID: m.recoverySessionID))
        try Data("x".utf8).write(to: file)
        // キューを塞いで「書き込み中」を再現する
        let release = DispatchSemaphore(value: 0)
        m.recoveryQueue.async { release.wait() }
        m.autosaveTick(directory: dir, edited: false)   // 削除を積む。キューが塞がっていても戻ってこられる
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "キューが空くまで消えない = 主スレッドは待っていない")
        release.signal()
        m.recoveryQueue.sync {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "書き込み側の後に消える")
    }

    func testPendingRemovalsCanBeWaitedOnForTermination() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let m = ProjectModel(project: .new()); m.notices = OneTimeNotices()
        let file = dir.appendingPathComponent(AutosaveRecovery.fileName(sessionID: m.recoverySessionID))
        try Data("x".utf8).write(to: file)
        m.autosaveTick(directory: dir, edited: false)
        ProjectModel.waitForPendingRecoveryRemovals()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }
}
