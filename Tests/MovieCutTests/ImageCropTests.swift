import XCTest
import CoreGraphics
import MovieCutCore
@testable import MovieCut

/// X1 画像の切り抜き(App 側): メニュー・無効の理由、シートの初期値、書き出したファイルが素材リストに入ること、1 回の Undo。
@MainActor
final class ImageCropAppTests: XCTestCase {
    private var dir: URL!
    private var src: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("imgcrop-app-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // 40×30 の合成画像(R = x, G = y)
        let w = 40, h = 30
        var data = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h { for x in 0..<w { let o = (y * w + x) * 4; data[o] = UInt8(x); data[o + 1] = UInt8(y); data[o + 2] = 7 } }
        let ctx = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        src = dir.appendingPathComponent("pic.png")
        try StillExporter.writeImage(ctx.makeImage()!, format: .png, to: src)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func makeModel(crop: Crop? = nil) -> ProjectModel {
        var p = Project.new()
        var i = Clip(); i.id = "i"; i.type = .image; i.src = src.path; i.start = 0; i.duration = 2; i.crop = crop
        var a = Clip(); a.id = "a"; a.type = .audio; a.src = "/tmp/a.wav"; a.start = 3; a.duration = 1; a.srcDuration = 3
        p.tracks[0].clips = [i, a]
        let m = ProjectModel(project: p)
        m.notices = OneTimeNotices()
        return m
    }

    func testMenuItemAndReason() {
        let m = makeModel()
        var s = MenuState(model: m)
        XCTAssertFalse(s.canImageCrop, "何も選んでいない")
        let off = AppMenuSpec.imageCropItem(s)
        XCTAssertFalse(off.enabled); XCTAssertNil(off.shortcut)
        XCTAssertNotNil(AppMenuSpec.disabledReason(for: off, state: s))
        m.selectedClipId = "a"; s = MenuState(model: m)
        XCTAssertFalse(s.canImageCrop, "音のクリップは対象外")
        m.selectedClipId = "i"; s = MenuState(model: m)
        let item = AppMenuSpec.imageCropItem(s)
        XCTAssertTrue(s.canImageCrop)
        XCTAssertTrue(item.enabled)
        XCTAssertEqual(item.title, "画像を切り抜いて素材にする…")
        XCTAssertTrue(AppMenuSpec.all(s).contains { $0.command == .imageCrop })
        m.setSelection(ClipSelection(ids: ["i", "a"], primary: "i")); s = MenuState(model: m)
        XCTAssertFalse(s.canImageCrop, "複数選択では開かない")
    }

    func testSheetOpensWithWholeImageOrClipCrop() {
        let m = makeModel()
        m.selectedClipId = "i"
        m.openImageCropSheet()
        XCTAssertTrue(m.showImageCropSheet)
        XCTAssertEqual(m.imageCropSize.width, 40)
        XCTAssertEqual(m.imageCropInitial, .init(x: 0, y: 0, width: 40, height: 30), "crop が無ければ画像全体")
        let n = makeModel(crop: Crop(l: 0.25, t: 0.1, r: 0.25, b: 0))
        n.selectedClipId = "i"
        n.openImageCropSheet()
        XCTAssertEqual(n.imageCropInitial, .init(x: 10, y: 3, width: 20, height: 27), "クリップの crop を初期値にする")
    }

    func testSheetRefusesWhenImageMissingOrLocked() {
        let m = makeModel()
        m.selectedClipId = "i"
        m.project.tracks[0].clips[0].src = dir.appendingPathComponent("none.png").path
        m.openImageCropSheet()
        XCTAssertFalse(m.showImageCropSheet)
        let n = makeModel()
        n.selectedClipId = "i"
        n.busyMessage = "処理中"
        n.openImageCropSheet()
        XCTAssertFalse(n.showImageCropSheet)
    }

    func testApplyImportsIntoMediaPoolWithOneUndo() throws {
        let m = makeModel()
        let out = dir.appendingPathComponent("out", isDirectory: true)
        let before = m.project
        XCTAssertTrue(m.applyImageCrop(source: src, rect: .init(x: 10, y: 5, width: 8, height: 6), format: .png, directory: out))
        let path = try XCTUnwrap(m.project.mediaPool.last)
        XCTAssertEqual(URL(fileURLWithPath: path).lastPathComponent, "pic_crop_10_5_8x6.png")
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))
        XCTAssertEqual(ImageCrop.imageSize(at: URL(fileURLWithPath: path))?.width, 8)
        XCTAssertEqual(m.project.tracks, before.tracks, "クリップは書き換えない(素材リストへ足すだけ)")
        XCTAssertEqual(m.effectiveUndoManager.undoActionName, "画像の切り抜き")
        m.effectiveUndoManager.undo()
        XCTAssertEqual(m.project, before)
        XCTAssertFalse(m.effectiveUndoManager.canUndo)
    }

    func testClampedMessageAndFailuresLeaveProjectUntouched() {
        let m = makeModel()
        let out = dir.appendingPathComponent("out", isDirectory: true)
        XCTAssertTrue(m.applyImageCrop(source: src, rect: .init(x: 30, y: 20, width: 100, height: 100), format: .jpeg, directory: out))
        XCTAssertTrue(m.statusText.contains("はみ出していた"), m.statusText)
        XCTAssertTrue(m.project.mediaPool.last?.hasSuffix("pic_crop_30_20_10x10.jpg") ?? false)
        let before = m.project
        XCTAssertFalse(m.applyImageCrop(source: src, rect: .init(x: 99, y: 0, width: 5, height: 5), format: .png, directory: out), "画像の外")
        XCTAssertFalse(m.applyImageCrop(source: src, rect: .init(x: 0, y: 0, width: 0, height: 5), format: .png, directory: out), "空の範囲")
        XCTAssertEqual(m.project, before)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path).count, 1, "失敗では何も書かない")
    }

    /// 書き出し先のパスが素材リストに登録済み(ファイルだけ消えた)でも、書き直して成功として扱う。
    func testReExportToAlreadyRegisteredPathCountsAsSuccess() throws {
        let m = makeModel()
        let out = dir.appendingPathComponent("out", isDirectory: true)
        let rect = ImageCrop.PixelRect(x: 10, y: 5, width: 8, height: 6)
        XCTAssertTrue(m.applyImageCrop(source: src, rect: rect, format: .png, directory: out))
        let path = try XCTUnwrap(m.project.mediaPool.last)
        try FileManager.default.removeItem(atPath: path)   // Finder で消した状態(素材リストには残る)
        m.statusText = ""
        XCTAssertTrue(m.applyImageCrop(source: src, rect: rect, format: .png, directory: out), "登録済みのパスは成功扱い")
        XCTAssertTrue(FileManager.default.fileExists(atPath: path), "ファイルは書き直される")
        XCTAssertEqual(m.project.mediaPool.filter { $0 == path }.count, 1, "素材リストに二重登録しない")
        XCTAssertTrue(m.statusText.contains("素材に取り込みました"), m.statusText)
    }

    /// ロックされた複合クリップの中では、ファイルを書かずに断る(ファイルだけ残さない)。
    func testLockedCompoundRefusesWithoutWritingFile() throws {
        var p = Project.new()
        var a = Clip(); a.id = "a"; a.type = .image; a.src = src.path; a.start = 0; a.duration = 2
        var b = a; b.id = "b"
        p.tracks[0].clips = [a]; p.tracks[1].clips = [b]
        let m = ProjectModel(project: p); m.notices = OneTimeNotices()
        m.selectedClipIDs = ["a", "b"]; m.selectedClipId = "a"
        XCTAssertTrue(m.groupSelectedCompound())
        let id = try XCTUnwrap(m.selectedClipId)
        XCTAssertTrue(m.edit("ロック") { p in p.tracks[p.tracks.firstIndex { $0.clips.contains { $0.id == id } }!].locked = true })
        XCTAssertTrue(m.enterCompound(id))
        let before = m.project
        let out = dir.appendingPathComponent("out", isDirectory: true)
        XCTAssertFalse(m.applyImageCrop(source: src, rect: .init(x: 1, y: 1, width: 5, height: 5), format: .png, directory: out))
        XCTAssertEqual(m.project, before)
        XCTAssertEqual(m.statusText, ProjectModel.lockedNotice)
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.path) && !((try? FileManager.default.contentsOfDirectory(atPath: out.path))?.isEmpty ?? true),
                       "書き出したファイルが残らない")
    }

    /// 素材リストへ取り込めなかったときは、書いたファイルを残さない(X2 と同じ作法。最終チェック修正B)。
    func testImportFailureRemovesWrittenFile() throws {
        let m = makeModel()
        let out = dir.appendingPathComponent("out", isDirectory: true)
        let before = m.project
        XCTAssertFalse(m.applyImageCrop(source: src, rect: .init(x: 1, y: 1, width: 5, height: 5), format: .png, directory: out,
                                        registerEdit: { _, _ in false }))
        XCTAssertEqual(m.project, before)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path), [], "書いたファイルが残らない")
    }
}
