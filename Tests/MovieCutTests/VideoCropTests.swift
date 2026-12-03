import XCTest
import AVFoundation
import MovieCutCore
@testable import MovieCut

/// X2 動画の区間切り出し(App 側): メニューの有効判定とモデルの対象判定の一致、シートの初期値、素材リストへの取り込み、1 回の Undo。
@MainActor
final class VideoCropAppTests: XCTestCase {
    private var dir: URL!
    private var src: URL!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("videocrop-app-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // 4 秒・10fps・160x90(秒ごとに色が変わる)
        src = dir.appendingPathComponent("src.mov")
        let w = 160, h = 90, fps = 10
        let writer = try AVAssetWriter(outputURL: src, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
        writer.add(input); writer.startWriting(); writer.startSession(atSourceTime: .zero)
        for f in 0..<(fps * 4) {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            var pb: CVPixelBuffer?
            CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, nil, &pb)
            let buf = try XCTUnwrap(pb)
            CVPixelBufferLockBaseAddress(buf, [])
            memset(CVPixelBufferGetBaseAddress(buf)!, Int32(40 + (f / fps) * 60), CVPixelBufferGetBytesPerRow(buf) * h)
            CVPixelBufferUnlockBaseAddress(buf, [])
            adaptor.append(buf, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func makeModel(configure: (inout Clip) -> Void = { _ in }) -> ProjectModel {
        var p = Project.new()
        var v = Clip(); v.id = "v"; v.type = .video; v.src = src.path; v.start = 0; v.duration = 2; v.offset = 1; v.srcDuration = 4
        configure(&v)
        var i = Clip(); i.id = "i"; i.type = .image; i.src = "/tmp/x.png"; i.start = 3; i.duration = 1
        var a = Clip(); a.id = "a"; a.type = .audio; a.src = "/tmp/a.wav"; a.start = 5; a.duration = 1; a.srcDuration = 3
        p.tracks[0].clips = [v, i, a]
        let m = ProjectModel(project: p)
        m.notices = OneTimeNotices()
        return m
    }

    func testMenuItemMatchesModelTarget() {
        let m = makeModel()
        var s = MenuState(model: m)
        XCTAssertFalse(s.canVideoCrop); XCTAssertNil(m.videoCropTarget, "未選択")
        XCTAssertFalse(AppMenuSpec.videoCropItem(s).enabled)
        XCTAssertNotNil(AppMenuSpec.disabledReason(for: AppMenuSpec.videoCropItem(s), state: s))
        for id in ["i", "a"] {
            m.selectedClipId = id; s = MenuState(model: m)
            XCTAssertFalse(s.canVideoCrop, "動画以外(\(id))は対象外"); XCTAssertNil(m.videoCropTarget)
        }
        m.selectedClipId = "v"; s = MenuState(model: m)
        let item = AppMenuSpec.videoCropItem(s)
        XCTAssertTrue(s.canVideoCrop); XCTAssertNotNil(m.videoCropTarget); XCTAssertTrue(item.enabled)
        XCTAssertNil(item.shortcut)
        XCTAssertTrue(AppMenuSpec.all(s).contains { $0.command == .videoCrop })
        m.setSelection(ClipSelection(ids: ["v", "i"], primary: "v")); s = MenuState(model: m)
        XCTAssertFalse(s.canVideoCrop, "複数選択では開かない"); XCTAssertNil(m.videoCropTarget)
        let f = makeModel { $0.freeze = true }
        f.selectedClipId = "v"
        XCTAssertNil(f.videoCropTarget, "フリーズフレームは対象外"); XCTAssertFalse(MenuState(model: f).canVideoCrop)
    }

    func testInitialRangeIsCurrentTrim() {
        // offset 1・duration 2・等速 → 素材 1〜3 秒
        XCTAssertEqual(ProjectModel.videoCropInitialRange(for: makeModel().project.tracks[0].clips[0], sourceDuration: 4).start, 1)
        let r = ProjectModel.videoCropInitialRange(for: makeModel().project.tracks[0].clips[0], sourceDuration: 4)
        XCTAssertEqual(r.end, 3)
        // 2 倍速: 使う素材は 4 秒ぶん(1〜5)→ 素材の長さ 4 で切り詰め
        var fast = makeModel().project.tracks[0].clips[0]; fast.speed = 2
        let f = ProjectModel.videoCropInitialRange(for: fast, sourceDuration: 4)
        XCTAssertEqual(f.start, 1); XCTAssertEqual(f.end, 4)
        // 逆再生でも開始 < 終了
        var rev = makeModel().project.tracks[0].clips[0]; rev.reverse = true
        let rv = ProjectModel.videoCropInitialRange(for: rev, sourceDuration: 4)
        XCTAssertEqual(rv.start, 1); XCTAssertEqual(rv.end, 3)
    }

    func testSheetOpensWithTrimRange() async throws {
        let m = makeModel()
        m.selectedClipId = "v"
        m.openVideoCropSheet()
        for _ in 0..<200 where !m.showVideoCropSheet { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertTrue(m.showVideoCropSheet)
        XCTAssertEqual(m.videoCropSourceDuration, 4, accuracy: 0.11)
        XCTAssertEqual(m.videoCropInitial?.start ?? -1, 1, accuracy: 1e-9)
        XCTAssertEqual(m.videoCropInitial?.end ?? -1, 3, accuracy: 1e-9)
    }

    func testSheetRefusesWhenSourceMissingOrLocked() async throws {
        let m = makeModel { $0.src = self.dir.appendingPathComponent("none.mov").path }
        m.selectedClipId = "v"
        m.openVideoCropSheet()
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertFalse(m.showVideoCropSheet)
        XCTAssertNil(m.busyMessage, "読み込み中の表示は戻す")
        let n = makeModel()
        n.selectedClipId = "v"; n.busyMessage = "処理中"
        n.openVideoCropSheet()
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertFalse(n.showVideoCropSheet)
    }

    func testApplyImportsIntoMediaPoolWithOneUndo() async throws {
        let m = makeModel()
        let out = dir.appendingPathComponent("out", isDirectory: true)
        let clipsBefore = m.project.tracks[0].clips
        let before = m.project.mediaPool
        let ok = await m.applyVideoCrop(source: src, start: 1, end: 3, directory: out)
        XCTAssertTrue(ok)
        let added = m.project.mediaPool.filter { !before.contains($0) }
        XCTAssertEqual(added.count, 1)
        let path = try XCTUnwrap(added.first)
        XCTAssertTrue(path.hasPrefix(out.path)); XCTAssertTrue(FileManager.default.fileExists(atPath: path))
        let d = try await AVURLAsset(url: URL(fileURLWithPath: path)).load(.duration).seconds
        XCTAssertEqual(d, 2, accuracy: 0.11)
        XCTAssertEqual(m.project.tracks[0].clips, clipsBefore, "クリップは変わらない")
        XCTAssertNil(m.busyMessage)
        XCTAssertEqual(m.effectiveUndoManager.undoActionName, "動画の区間切り出し")
        m.effectiveUndoManager.undo()
        XCTAssertEqual(m.project.mediaPool, before, "Undo 1 回で素材リストから外れる")
        XCTAssertTrue(FileManager.default.fileExists(atPath: path), "ファイルは残る")
    }

    func testApplyErrorsChangeNothing() async throws {
        let m = makeModel()
        let out = dir.appendingPathComponent("out", isDirectory: true)
        let before = m.project
        for (s, e) in [(2.0, 1.0), (2.0, 2.0), (9.0, 10.0)] {
            let ok = await m.applyVideoCrop(source: src, start: s, end: e, directory: out)
            XCTAssertFalse(ok, "\(s)〜\(e)")
        }
        XCTAssertEqual(m.project, before)
        XCTAssertFalse(m.statusText.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.path) && !((try? FileManager.default.contentsOfDirectory(atPath: out.path)) ?? []).isEmpty, "ファイルを残さない")
    }

    func testApplyClampsAndReports() async throws {
        let m = makeModel()
        let out = dir.appendingPathComponent("out", isDirectory: true)
        let ok = await m.applyVideoCrop(source: src, start: 3, end: 99, directory: out)
        XCTAssertTrue(ok)
        XCTAssertTrue(m.statusText.contains("収めました"), m.statusText)
    }

    func testApplyRefusedWhenLocked() async {
        let m = makeModel()
        m.isExporting = true
        let ok = await m.applyVideoCrop(source: src, start: 1, end: 2, directory: dir.appendingPathComponent("out"))
        XCTAssertFalse(ok)
    }
}
