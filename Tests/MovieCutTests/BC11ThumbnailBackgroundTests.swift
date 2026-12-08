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

private final class RenderFlags: @unchecked Sendable {
    private let lock = NSLock(); private var v: [Bool] = []
    func add(_ b: Bool) { lock.lock(); v.append(b); lock.unlock() }
    var values: [Bool] { lock.lock(); defer { lock.unlock() }; return v }
}

/// BC11-07: サムネイルメーカーのプレビュー・書き出しも背景で実行する。
@MainActor
final class BC11ThumbnailMakerBackgroundTests: XCTestCase {
    private func makeModel() -> ProjectModel {
        var p = Project.new()
        var c = Clip(); c.id = "t"; c.type = .text; c.text = "A"; c.start = 0; c.duration = 3
        p.tracks[0].clips = [c]
        let m = ProjectModel(project: p)
        m.notices = OneTimeNotices()
        m.openThumbnailMaker()
        return m
    }

    func testPreviewInputChangesWithSpecAndTime() {
        let m = makeModel()
        let a = m.thumbnailMakerPreviewInput
        XCTAssertNotNil(a)
        m.thumbnailMaker?.text = "hello"
        XCTAssertNotEqual(a, m.thumbnailMakerPreviewInput)
        let b = m.thumbnailMakerPreviewInput
        m.thumbnailMaker?.candidates = []   // 候補は絵に関係しない
        XCTAssertEqual(b, m.thumbnailMakerPreviewInput)
    }

    func testBackgroundPreviewRendersOffMain() async {
        let m = makeModel()
        let box = RenderFlags()
        ProjectModel.renderThreadProbe = { box.add($0) }
        defer { ProjectModel.renderThreadProbe = nil }
        let img = await m.thumbnailMakerPreviewInBackground()
        XCTAssertNotNil(img)
        XCTAssertEqual(box.values.count, 1)
        XCTAssertFalse(box.values.contains(true), "プレビュー描画がメインスレッドで走っている")
    }

    func testPreviewInputChangesWithBackground() {
        let m = makeModel()
        let a = m.thumbnailMakerPreviewInput
        m.project.bg = m.project.bg == "#123456" ? "#654321" : "#123456"
        XCTAssertNotEqual(a, m.thumbnailMakerPreviewInput)
    }

    func testBackgroundExportWritesAndClosesSheet() async throws {
        let m = makeModel()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bc11-07-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        let ok = await m.exportMadeThumbnailInBackground(to: url)
        XCTAssertTrue(ok)
        XCTAssertNil(m.thumbnailMaker)
        XCTAssertNil(m.busyMessage)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    func testBackgroundExportFailureKeepsSheetAndReports() async {
        let m = makeModel()
        let ok = await m.exportMadeThumbnailInBackground(to: URL(fileURLWithPath: "/dev/null/x.png"))
        XCTAssertFalse(ok)
        XCTAssertNotNil(m.thumbnailMaker)
        XCTAssertNil(m.busyMessage)
        XCTAssertNotNil(m.errorMessage)
    }
}
