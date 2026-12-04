import XCTest
import MovieCutCore
@testable import MovieCut

/// BC11-06: サムネイル候補の探索と書き出しを、メインスレッドの外で実行する。
@MainActor
final class BC11ThumbnailBackgroundTests: XCTestCase {
    private struct NoFaces: FaceDetecting { func faces(in image: CGImage) -> [CGRect] { [] } }
    private final class MainProbe: FaceDetecting, @unchecked Sendable {
        private let lock = NSLock(); private var flags: [Bool] = []
        func faces(in image: CGImage) -> [CGRect] { lock.lock(); flags.append(Thread.isMainThread); lock.unlock(); return [] }
        var mainFlags: [Bool] { lock.lock(); defer { lock.unlock() }; return flags }
    }

    private func makeModel() -> ProjectModel {
        var p = Project.new()
        var c = Clip(); c.id = "t"; c.type = .text; c.text = "A"; c.start = 0; c.duration = 3
        p.tracks[0].clips = [c]
        let m = ProjectModel(project: p)
        m.notices = OneTimeNotices()
        return m
    }

    func testBackgroundExportRunsDetectorOffMainAndWrites() async throws {
        let m = makeModel()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bc11-06-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let probe = MainProbe()
        let ok = await m.exportThumbnailCandidatesInBackground(to: dir, detector: probe)
        XCTAssertTrue(ok)
        XCTAssertFalse(probe.mainFlags.isEmpty)
        XCTAssertFalse(probe.mainFlags.contains(true), "顔検出がメインスレッドで走っている")
        XCTAssertNil(m.busyMessage, "完了後は busy 表示を外す")
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
    }

    func testBackgroundExportReportsFailure() async {
        let m = makeModel()
        let ok = await m.exportThumbnailCandidatesInBackground(to: URL(fileURLWithPath: "/dev/null/x"), detector: NoFaces())
        XCTAssertFalse(ok)
        XCTAssertNil(m.busyMessage)
        XCTAssertNotNil(m.errorMessage)
    }
}
