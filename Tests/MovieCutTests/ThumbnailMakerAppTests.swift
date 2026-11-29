import XCTest
import MovieCutCore
@testable import MovieCut

/// 出力 ▸ サムネイルを作成…: メニュー項目と、シートの操作(開く→時刻・サイズ・文字→書き出し)でファイルができること。
@MainActor
final class ThumbnailMakerAppTests: XCTestCase {
    struct NoFaces: FaceDetecting { func faces(in image: CGImage) -> [CGRect] { [] } }

    private func model() -> ProjectModel {
        var p = Project.new(); p.width = 160; p.height = 90
        var c = ClipEditing.makeShapeClip(.rect, at: 0, project: p)
        c.duration = 6; c.w = 0.6; c.h = 0.6
        p.tracks[0].clips = [c]
        let m = ProjectModel(project: p)
        m.notices = OneTimeNotices()
        return m
    }

    func testMenuItemHasNoShortcutAndNeedsAnExportableProject() {
        var s = MenuState(); s.hasDocument = true; s.canExport = true
        let item = AppMenuSpec.imageExportItems(s).first { $0.command == .makeThumbnail }
        XCTAssertEqual(item?.title, "サムネイルを作成…")
        XCTAssertNil(item?.shortcut)
        XCTAssertTrue(item?.enabled ?? false)
        s.canExport = false
        XCTAssertFalse(AppMenuSpec.imageExportItems(s).first { $0.command == .makeThumbnail }?.enabled ?? true)
        let used = AppMenuSpec.all(MenuState()).compactMap(\.shortcut)
        XCTAssertEqual(used.count, Set(used).count)
    }

    func testSheetFlowWritesTheChosenSizeAndLeavesTheProjectAlone() throws {
        let m = model()
        let before = m.project
        m.openThumbnailMaker()
        XCTAssertNotNil(m.thumbnailMaker)
        m.setThumbnailMakerTime(2.0)
        m.findThumbnailMakerCandidates(detector: NoFaces())
        XCTAssertFalse(m.thumbnailMaker?.candidates.isEmpty ?? true)
        m.setThumbnailMakerTime(m.thumbnailMaker!.candidates[0].time)
        m.thumbnailMaker?.size = .portrait
        m.thumbnailMaker?.text = "音MAD"
        XCTAssertNotNil(m.thumbnailMakerPreview())
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("thumbmaker-app-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("out.jpg")
        XCTAssertTrue(m.exportMadeThumbnail(to: url))
        XCTAssertNil(m.thumbnailMaker)
        let src = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let img = try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil))
        XCTAssertEqual([img.width, img.height], [1080, 1920])
        XCTAssertEqual(m.project, before)
    }

    func testTimeIsClampedAndExportWithoutSheetDoesNothing() {
        let m = model()
        XCTAssertFalse(m.exportMadeThumbnail(to: FileManager.default.temporaryDirectory.appendingPathComponent("no.png")))
        m.openThumbnailMaker()
        m.setThumbnailMakerTime(9999)
        XCTAssertLessThan(m.thumbnailMaker!.time, m.project.endTime)
        m.setThumbnailMakerTime(-5)
        XCTAssertEqual(m.thumbnailMaker!.time, 0)
    }

    func testStaleTimeIsClampedAtUseWhenTheProjectGotShorter() throws {
        let m = model()
        m.openThumbnailMaker()
        m.thumbnailMaker?.time = 5.5   // 開いた後に尺が縮んだ状態(範囲外の時刻が残っている)
        m.project.tracks[0].clips[0].duration = 2
        XCTAssertGreaterThanOrEqual(m.thumbnailMaker!.time, m.project.endTime)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("thumbmaker-stale-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertNotNil(m.thumbnailMakerPreview())
        XCTAssertTrue(m.exportMadeThumbnail(to: dir.appendingPathComponent("o.png")))
    }
}
