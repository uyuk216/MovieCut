import XCTest
import MovieCutCore
@testable import MovieCut

/// BC11 バッチB: 失敗なのに成功表示になる群の回帰テスト。
@MainActor
final class BC11BatchBFailureDisplayTests: XCTestCase {
    private func tmp(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("bc11b-\(UUID().uuidString)-\(name)")
    }

    fileprivate static func be16(_ v: Int) -> [UInt8] { [UInt8((v >> 8) & 0xff), UInt8(v & 0xff)] }
    fileprivate static func be32(_ v: Int) -> [UInt8] { let u = UInt32(truncatingIfNeeded: v); return (0..<4).map { UInt8((u >> UInt32(24 - 8 * $0)) & 0xff) } }

    fileprivate static func psd(width: Int, height: Int, layers: [(name: String, rect: (Int, Int, Int, Int), color: [UInt8], opacity: UInt8, visible: Bool)]) -> Data {
        var d: [UInt8] = Array("8BPS".utf8) + Self.be16(1) + [UInt8](repeating: 0, count: 6) + Self.be16(4) + Self.be32(height) + Self.be32(width) + Self.be16(8) + Self.be16(3)
        d += Self.be32(0) + Self.be32(0)
        var recs: [UInt8] = [], ch: [UInt8] = []
        for l in layers {
            let w = l.rect.3 - l.rect.1, h = l.rect.2 - l.rect.0
            recs += Self.be32(l.rect.0) + Self.be32(l.rect.1) + Self.be32(l.rect.2) + Self.be32(l.rect.3) + Self.be16(4)
            let ids = [0, 1, 2, 0xffff]
            for id in ids { recs += Self.be16(id) + Self.be32(2 + w * h) }
            recs += Array("8BIM".utf8) + Array("norm".utf8) + [l.opacity, 0, l.visible ? 0 : 2, 0]
            let nm = Array(l.name.utf8)
            var extra = Self.be32(0) + Self.be32(0) + [UInt8(nm.count)] + nm
            extra += [UInt8](repeating: 0, count: (4 - (1 + nm.count) % 4) % 4)
            recs += Self.be32(extra.count) + extra
            for k in 0..<4 { ch += Self.be16(0) + [UInt8](repeating: l.color[k], count: w * h) }
        }
        var info = Self.be16(layers.count) + recs + ch
        if info.count % 2 == 1 { info.append(0) }
        let misc = Self.be32(info.count) + info
        d += Self.be32(misc.count) + misc + Self.be16(0)
        for _ in 0..<4 { d += [UInt8](repeating: 255, count: width * height) }
        return Data(d)
    }

    // MARK: BC11-24

    func testReviewCommentExportJSONFailureIsNotReportedAsSuccess() {
        let m = ProjectModel(project: Project.new())
        let url = tmp("rc.json")
        defer { try? FileManager.default.removeItem(at: url) }
        let ok = m.writeReviewComments(to: url, jsonData: { nil })
        XCTAssertFalse(ok)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertNotNil(m.errorMessage)
        XCTAssertFalse((m.statusText ?? "").contains("書き出しました"))
    }

    func testReviewCommentExportSuccessStillReportsSuccess() {
        let m = ProjectModel(project: Project.new())
        let url = tmp("rc.json")
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertTrue(m.writeReviewComments(to: url))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertTrue((m.statusText ?? "").contains("書き出しました"))
    }

    // MARK: BC11-25

    func testPSDImportRefusedByLockDoesNotReportSuccess() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bc11b-psd-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("a.psd")
        try Self.psd(width: 64, height: 36, layers: [("一", (0, 0, 36, 64), [1, 2, 3, 255], 255, true)]).write(to: file)
        // ロックされた複合クリップの中: edit は本文を実行してから断る
        var p = Project.new()
        var a = Clip(); a.id = "a"; a.type = .image; a.src = "/x/a.png"; a.start = 0; a.duration = 2
        var b = a; b.id = "b"; b.start = 1
        p.tracks[0].clips = [a]; p.tracks[1].clips = [b]
        let m = ProjectModel(project: p)
        m.notices = OneTimeNotices()
        m.selectedClipIDs = ["a", "b"]; m.selectedClipId = "a"
        XCTAssertTrue(m.groupSelectedCompound())
        let cid = try XCTUnwrap(m.selectedClipId)
        XCTAssertTrue(m.edit("ロック") { p in
            let t = p.tracks.firstIndex { $0.clips.contains { $0.id == cid } }!
            p.tracks[t].locked = true
        })
        XCTAssertTrue(m.enterCompound(cid))
        m.selectedClipId = nil
        m.statusText = ""
        let before = m.project
        let ids = await m.importPSD(url: file, mode: .flattened, cacheRoot: dir.appendingPathComponent("c"))
        XCTAssertTrue(ids.isEmpty)
        XCTAssertEqual(m.project, before)
        XCTAssertEqual(m.statusText, ProjectModel.lockedNotice)
        XCTAssertNil(m.selectedClipId)
    }

    // MARK: BC11-26

    private func trackingModel(locked: Bool) -> ProjectModel {
        var p = Project.new()
        var c = Clip(); c.id = "f"; c.type = .image; c.src = "/x/f.png"; c.start = 0; c.duration = 2
        c.locked = locked ? true : nil
        p.tracks[0].clips = [c]
        let m = ProjectModel(project: p)
        m.notices = OneTimeNotices()
        return m
    }

    private func sampleTrack() -> ObjectTrack {
        let r = TrackRect(x: 0.4, y: 0.4, w: 0.2, h: 0.2)
        let r2 = TrackRect(x: 0.5, y: 0.5, w: 0.2, h: 0.2)
        return ObjectTrack(sourceClipId: "s", startRect: r, samples: [TrackSample(t: 0, rect: r), TrackSample(t: 1, rect: r2), TrackSample(t: 2, rect: r2)])
    }

    func testObjectTrackRefusedByClipLockDoesNotReportSuccess() {
        let m = trackingModel(locked: true)
        m.statusText = ""
        let before = m.project
        XCTAssertFalse(m.applyObjectTrack(sampleTrack(), toClip: "f"))
        XCTAssertEqual(m.project, before)
        XCTAssertEqual(m.statusText, ProjectModel.lockedNotice)
    }

    func testObjectTrackAppliesAndReportsSuccess() {
        let m = trackingModel(locked: false)
        XCTAssertTrue(m.applyObjectTrack(sampleTrack(), toClip: "f"))
        XCTAssertEqual(m.statusText, "対象への追従を付けました")
        XCTAssertNotNil(m.clip("f")?.tracking)
    }

    // MARK: BC11-32

    func testRoughCutApplyFailureGivesReasonAndKeepsProject() {
        let plan = RoughCutPlan(segments: [], summary: nil, droppedCount: 0)
        let m = ProjectModel(project: Project.new())
        m.compoundPath = ["x"]
        XCTAssertNotNil(m.roughCutApplyBlockReason)
        XCTAssertNil(m.applyAIRoughCut(plan))
        XCTAssertTrue(m.roughCutApplyFailureReason.contains("複合クリップ"))
        m.compoundPath = []
        m.isExporting = true
        XCTAssertNil(m.applyAIRoughCut(plan))
        XCTAssertNotNil(m.roughCutApplyBlockReason)
        m.isExporting = false
        XCTAssertNil(m.roughCutApplyBlockReason)
        XCTAssertEqual(m.roughCutApplyFailureReason, "ラフカットを作成できませんでした")
    }

    // MARK: BC11-34

    func testSubclipBatchZeroResultRecordsReason() async {
        let m = ProjectModel(project: Project.new())
        let n = await m.createSubclips(from: "nosuch.mov 0:05-0:12")
        XCTAssertEqual(n, 0)
        XCTAssertFalse((m.lastSubclipFailure ?? "").isEmpty)
        let n2 = await m.createSubclips(from: "")
        XCTAssertEqual(n2, 0)
        XCTAssertEqual(m.lastSubclipFailure, "範囲の指定がありません")
    }

    func testSubclipEditRefusedUsesFixedReasonNotStaleStatus() async throws {
        var p = Project.new()
        p.mediaPool = ["/x/a.mov"]
        var a = Clip(); a.id = "a"; a.type = .image; a.src = "/x/a.png"; a.start = 0; a.duration = 2
        var b = a; b.id = "b"; b.start = 1
        p.tracks[0].clips = [a]; p.tracks[1].clips = [b]
        let m = ProjectModel(project: p)
        m.notices = OneTimeNotices()
        m.candidateProbe = { _, _ in 30 }
        m.selectedClipIDs = ["a", "b"]; m.selectedClipId = "a"
        XCTAssertTrue(m.groupSelectedCompound())
        let cid = try XCTUnwrap(m.selectedClipId)
        XCTAssertTrue(m.edit("ロック") { p in p.tracks[p.tracks.firstIndex { $0.clips.contains { $0.id == cid } }!].locked = true })
        XCTAssertTrue(m.enterCompound(cid))
        m.statusText = "3 個のサブクリップを作りました"   // 古い成功文言
        let n = await m.createSubclips(from: "a.mov 0:05-0:12")
        XCTAssertEqual(n, 0)
        XCTAssertEqual(m.lastSubclipFailure, "サブクリップを作成できませんでした")
        XCTAssertNotEqual(m.lastSubclipFailure, "3 個のサブクリップを作りました")
    }

    // MARK: BC11-38

    func testDialogueImportCountsOnlyNewLines() {
        let m = ProjectModel(project: Project.new())
        m.scriptText = "こんにちは\nさようなら"
        XCTAssertEqual(m.appendScriptLinesWithUndo(["こんにちは", " さようなら "], name: "t"), 0, "重複だけなら 0")
        XCTAssertEqual(m.scriptText, "こんにちは\nさようなら")
        XCTAssertEqual(m.appendScriptLinesWithUndo(["こんにちは", "新しい行", "もう一行"], name: "t"), 2)
        XCTAssertTrue(m.scriptText.hasSuffix("新しい行\nもう一行"))
    }

    func testDialogueImportOfNothingReturnsZeroAndHasNotice() {
        let m = ProjectModel(project: Project.new())
        XCTAssertEqual(m.importDialogueSuggestions([]), 0)
        XCTAssertFalse(ProjectModel.dialogueImportNothingNotice.isEmpty)
    }

    // MARK: BC11-16

    func testRecordedMediaThatCannotBeAddedReturnsReason() async {
        let m = ProjectModel(project: Project.new())
        let url = tmp("rec.mov")
        m.isExporting = true
        let r1 = await m.addRecordedMedia(url)
        XCTAssertNotNil(r1)
        XCTAssertTrue(r1?.contains(url.path) == true)
        m.isExporting = false
        // 対応しない拡張子 = 0 件
        let r2 = await m.addRecordedMedia(tmp("rec.unsupportedext"))
        XCTAssertNotNil(r2)
        XCTAssertTrue(m.project.allClips.isEmpty)
    }

    func testRecordedMediaNonLockFailureDoesNotCarryStaleLockNotice() async {
        let m = ProjectModel(project: Project.new())
        m.statusText = ProjectModel.lockedNotice   // 前の操作の残り
        let r = await m.addRecordedMedia(tmp("rec.unsupportedext"))
        XCTAssertNotNil(r)
        XCTAssertFalse(r!.contains(ProjectModel.lockedNotice), "非ロックの失敗にロック文言を付けない")
    }

    func testAddMediaRefusedByLockedCompoundReturnsNothing() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bc11b-img-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let img = dir.appendingPathComponent("a.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: img)
        var p = Project.new()
        var a = Clip(); a.id = "a"; a.type = .image; a.src = "/x/a.png"; a.start = 0; a.duration = 2
        var b = a; b.id = "b"; b.start = 1
        p.tracks[0].clips = [a]; p.tracks[1].clips = [b]
        let m = ProjectModel(project: p)
        m.notices = OneTimeNotices()
        m.selectedClipIDs = ["a", "b"]; m.selectedClipId = "a"
        XCTAssertTrue(m.groupSelectedCompound())
        let cid = try XCTUnwrap(m.selectedClipId)
        XCTAssertTrue(m.edit("ロック") { p in p.tracks[p.tracks.firstIndex { $0.clips.contains { $0.id == cid } }!].locked = true })
        XCTAssertTrue(m.enterCompound(cid))
        let before = m.project
        let reason = await m.addRecordedMedia(img)
        XCTAssertNotNil(reason)
        XCTAssertEqual(m.project, before)
        XCTAssertEqual(m.statusText, ProjectModel.lockedNotice)
    }

    // MARK: BC11-18 / BC11-46

    func testVideoCropReentryIsIgnoredAndKeepsState() async {
        let m = ProjectModel(project: Project.new())
        m.videoCropInFlight = true   // 1 回目の実行中
        m.videoCropFailure = nil
        let ok = await m.applyVideoCrop(source: tmp("a.mov"), start: 0, end: 1, directory: tmp("out"))
        XCTAssertFalse(ok)
        XCTAssertNil(m.busyMessage, "2 回目は何も始めない")
        XCTAssertEqual(m.videoCropFailure, "切り出し中です。終わるまでお待ちください", "再入では実行中である理由を出す")
        XCTAssertTrue(m.videoCropInFlight, "1 回目のフラグを 2 回目が落とさない")
    }

    func testVideoCropFailureShowsReasonAndReleasesFlag() async {
        let m = ProjectModel(project: Project.new())
        let ok = await m.applyVideoCrop(source: tmp("missing.mov"), start: 0, end: 1, directory: tmp("out"))
        XCTAssertFalse(ok)
        XCTAssertFalse((m.videoCropFailure ?? "").isEmpty)
        XCTAssertFalse(m.videoCropInFlight)
        XCTAssertNil(m.busyMessage)
        // 次の実行の開始で理由は消える(ロック中なら別の理由)
        m.isExporting = true
        let ok2 = await m.applyVideoCrop(source: tmp("missing.mov"), start: 0, end: 1, directory: tmp("out"))
        XCTAssertFalse(ok2)
        XCTAssertTrue(m.videoCropFailure?.contains("切り出せません") == true)
    }
}
