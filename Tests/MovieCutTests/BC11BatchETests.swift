import XCTest
import AppKit
import MovieCutCore
@testable import MovieCut

/// BC11 バッチE の回帰テスト。
@MainActor
final class BC11BatchETests: XCTestCase {
    // MARK: BC11-31 / 41: 「最近使った…」には実際に反映された値だけを残す

    private func withCleanRecents(_ body: () -> Void) {
        let res = RecentCustoms.resolutions(), fps = RecentCustoms.frameRates()
        let savedRes = res.defaults.object(forKey: res.key), savedFps = fps.defaults.object(forKey: fps.key)
        defer {
            if let savedRes { res.defaults.set(savedRes, forKey: res.key) } else { res.clear() }
            if let savedFps { fps.defaults.set(savedFps, forKey: fps.key) } else { fps.clear() }
        }
        res.clear(); fps.clear()
        body()
    }

    func testBC11_31_SettingsDoNotRememberRejectedSize() {
        withCleanRecents {
            let m = ProjectModel(project: .new())
            let original = VideoSettingsDraft(m.project)
            var d = original
            d.width = 8192; d.height = 8192   // 面積が HEVC の上限を超えるので反映されない
            m.applySettings(d, original: original)
            XCTAssertEqual(m.project.width, original.width, "反映されない")
            XCTAssertTrue(RecentCustoms.resolutions().items.isEmpty, "反映されなかった大きさは履歴に残さない")
        }
    }

    func testBC11_31_SettingsRememberAppliedSizeOnly() {
        withCleanRecents {
            let m = ProjectModel(project: .new())
            let original = VideoSettingsDraft(m.project)
            var d = original
            d.width = 1234; d.height = 777
            m.applySettings(d, original: original)
            XCTAssertEqual(RecentCustoms.resolutions().items, ["1234x777"])
            // 何も変えない適用は記録を増やさない
            RecentCustoms.resolutions().clear()
            let again = VideoSettingsDraft(m.project)
            m.applySettings(again, original: again)
            XCTAssertTrue(RecentCustoms.resolutions().items.isEmpty)
        }
    }

    func testBC11_41_InvalidCustomFpsIsNotRemembered() {
        withCleanRecents {
            let m = ProjectModel(project: .new())
            m.applyCustomFps(500)
            XCTAssertTrue(RecentCustoms.frameRates().items.isEmpty, "検証で弾かれた値は履歴に残さない")
            XCTAssertNotNil(m.errorMessage)
            m.applyCustomFps(29.97)
            XCTAssertEqual(RecentCustoms.frameRates().rates.count, 1)
        }
    }

    // MARK: BC11-37: 待つ秒数に数字でない文字 → 既存の値を保つ

    func testBC11_37_NonNumericTimeoutKeepsCurrent() {
        let r = AISettings.timeoutRange
        XCTAssertEqual(TimeoutFieldValue.resolve("abc", current: 45, range: r), 45)
        XCTAssertEqual(TimeoutFieldValue.resolve("", current: 300, range: r), 300)
        XCTAssertEqual(TimeoutFieldValue.resolve(" 60 ", current: 45, range: r), 60)
        XCTAssertEqual(TimeoutFieldValue.resolve("99999", current: 45, range: r), r.upperBound, "範囲外は従来どおり範囲内へ")
        XCTAssertEqual(TimeoutFieldValue.resolve("1", current: 45, range: r), r.lowerBound)
    }

    // MARK: BC11-40: PSD と通常素材の同時ドロップで PSD 分の id が落ちない

    private func be16(_ v: Int) -> [UInt8] { [UInt8((v >> 8) & 0xff), UInt8(v & 0xff)] }
    private func be32(_ v: Int) -> [UInt8] { let u = UInt32(truncatingIfNeeded: v); return (0..<4).map { UInt8((u >> UInt32(24 - 8 * $0)) & 0xff) } }
    /// レイヤーなし(統合画像だけ)の小さな PSD。
    private func tinyPSD(width: Int, height: Int) -> Data {
        var d: [UInt8] = Array("8BPS".utf8) + be16(1) + [UInt8](repeating: 0, count: 6) + be16(4) + be32(height) + be32(width) + be16(8) + be16(3)
        d += be32(0) + be32(0) + be32(0) + be16(0)
        for _ in 0..<4 { d += [UInt8](repeating: 255, count: width * height) }
        return Data(d)
    }

    func testBC11_40_DropWithPSDAndPlainFileReturnsBothIds() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bc11-40-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let psd = dir.appendingPathComponent("a.psd")
        try tinyPSD(width: 8, height: 8).write(to: psd)
        let m = ProjectModel(project: .new())
        m.psdModeOverride = { _, _ in .flattened }
        m.psdCacheRootOverride = dir.appendingPathComponent("cache")
        let ids = await m.dropMedia(urls: [psd, URL(fileURLWithPath: "/nonexistent/still.png")], dropTime: 1, rowIndex: nil)
        XCTAssertEqual(ids.count, 2, "PSD 分と通常素材分の両方が返る")
        XCTAssertEqual(Set(ids).count, 2)
        XCTAssertTrue(ids.allSatisfy { id in m.project.allClips.contains { $0.id == id } })
    }

    // MARK: BC11-42: 文字スタイルの保存失敗を画面側に知らせる

    private func brokenLook() -> TextLook {
        var style = TextStyle()
        var sh = TextStyle.Shadow(); sh.dx = .nan   // JSON にできない数値
        style.shadow = sh
        return TextLook(style: style)
    }

    func testBC11_42_SaveUserReportsFailure() {
        let d = UserDefaults(suiteName: "bc11-42-\(UUID().uuidString)")!
        let bad = SavedTextStyle(id: "user.x", name: "壊れ", look: brokenLook())
        XCTAssertFalse(TextStyleLibrary.saveUser([bad], to: d), "JSON にできないときは false")
        XCTAssertNil(d.data(forKey: TextStyleLibrary.defaultsKey), "何も書かない")
        XCTAssertTrue(TextStyleLibrary.saveUser([SavedTextStyle(id: "user.y", name: "正常", look: TextLook(color: "#ffffff"))], to: d))
    }

    func testBC11_42_ModelShowsErrorWhenSaveFails() {
        let d = UserDefaults(suiteName: "bc11-42m-\(UUID().uuidString)")!
        let m = ProjectModel(project: .new())
        m.textStyles = TextStyleStore(defaults: d)
        var c = Clip(); c.id = "t"; c.type = .text; c.start = 0; c.duration = 3
        c.textStyle = brokenLook().style
        m.project.tracks = [Track(name: "T")]
        m.project.tracks[0].clips = [c]
        let sid = m.saveCurrentTextStyle(named: "壊れたスタイル", clipId: "t")
        XCTAssertNotNil(sid)
        XCTAssertEqual(m.errorTitle, "文字スタイルを保存できませんでした")
        XCTAssertFalse(m.statusText.hasPrefix("スタイルを保存しました"), "成功の文言を出さない")
    }

    func testBC11_42_ModelNoErrorOnNormalSave() {
        let d = UserDefaults(suiteName: "bc11-42n-\(UUID().uuidString)")!
        let m = ProjectModel(project: .new())
        m.textStyles = TextStyleStore(defaults: d)
        var c = Clip(); c.id = "t"; c.type = .text; c.start = 0; c.duration = 3; c.color = "#ff0000"
        m.project.tracks = [Track(name: "T")]
        m.project.tracks[0].clips = [c]
        XCTAssertNotNil(m.saveCurrentTextStyle(named: "正常", clipId: "t"))
        XCTAssertNil(m.errorMessage)
        XCTAssertTrue(m.statusText.hasPrefix("スタイルを保存しました"))
    }

    // MARK: BC11-39: 初期範囲が無い画像は画像全体から始める

    func testBC11_39_InitialRectFallsBackToWholeImage() {
        let r = ImageCropSheet.initialRect(initial: nil, size: (width: 640, height: 480))
        XCTAssertEqual([r.x, r.y, r.width, r.height], [0, 0, 640, 480])
        let given = ImageCrop.PixelRect(x: 10, y: 20, width: 30, height: 40)
        XCTAssertEqual(ImageCropSheet.initialRect(initial: given, size: (width: 640, height: 480)), given)
    }

    // MARK: BC11-36: 動きへの追従の二重起動

    func testBC11_36_MotionTrackingRefusesReentry() async throws {
        let m = ProjectModel(project: .new())
        var video = Clip(); video.id = "v"; video.type = .video; video.src = "/nonexistent/v.mp4"; video.start = 0; video.duration = 5
        var text = Clip(); text.id = "t"; text.type = .text; text.start = 0; text.duration = 3
        m.project.tracks = [Track(name: "映像"), Track(name: "文字")]
        m.project.tracks[0].clips = [video]
        m.project.tracks[1].clips = [text]
        m.selectedClipId = "t"
        m.trackMotionSelected()
        XCTAssertTrue(m.isMotionTracking, "起動したら進行中")
        // 進行中の再入は何もしない(2 本目の裏処理を走らせない)
        m.project.tracks[0].clips = []   // 元映像が無い状態にすると、ガードが無ければ「追従できません」が出る
        m.errorMessage = nil
        m.trackMotionSelected()
        XCTAssertNil(m.errorMessage, "進行中は再入を断る")
        for _ in 0..<100 where m.isMotionTracking { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertFalse(m.isMotionTracking, "終わったら再び実行できる")
    }

    // MARK: BC11-22 / 23: 書き出しはメインを塞がず、結果は状態へ反映する

    private func textModel() -> ProjectModel {
        var p = Project.new()
        var c = Clip(); c.id = "t"; c.type = .text; c.text = "A"; c.start = 0; c.duration = 3
        p.tracks[0].clips = [c]
        let m = ProjectModel(project: p)
        m.notices = OneTimeNotices()
        return m
    }

    /// 背景処理が始まって busy 表示が出るのを待つ(同期実行なら、出る前に終わって出ない)。
    private func waitUntilBusy(_ m: ProjectModel) async {
        for _ in 0..<2000 where m.busyMessage == nil { await Task.yield() }
    }

    private func tmpDir() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("bc11e-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    func testBC11_23_ThumbnailExportRunsInBackgroundAndWrites() async throws {
        let dir = try tmpDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let m = textModel()
        let url = dir.appendingPathComponent("t.png")
        async let ok = m.exportThumbnail(to: url)
        await waitUntilBusy(m)
        XCTAssertNotNil(m.busyMessage, "背景で実行中は、メインが空いていて busy 表示が見える(同期実行なら完了済みで nil)")
        let result = await ok
        XCTAssertTrue(result)
        XCTAssertNil(m.busyMessage)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertTrue(m.statusText.contains("書き出しました"))
    }

    func testBC11_23_ThumbnailExportReportsFailure() async {
        let m = textModel()
        let ok = await m.exportThumbnail(to: URL(fileURLWithPath: "/dev/null/x.png"))
        XCTAssertFalse(ok)
        XCTAssertNil(m.busyMessage)
        XCTAssertEqual(m.errorTitle, "書き出せませんでした")
    }

    func testBC11_22_StoryboardExportRunsInBackgroundAndWrites() async throws {
        let dir = try tmpDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let m = textModel()
        let url = dir.appendingPathComponent("sb.png")
        async let ok = m.exportStoryboard(to: url)
        await waitUntilBusy(m)
        XCTAssertNotNil(m.busyMessage, "背景で実行中はメインが空いている")
        let result = await ok
        XCTAssertTrue(result)
        XCTAssertNil(m.busyMessage)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertTrue(m.statusText.contains("絵コンテを"))
    }

    func testBC11_22_StoryboardExportReportsFailure() async {
        let m = textModel()
        let ok = await m.exportStoryboard(to: URL(fileURLWithPath: "/dev/null/x.png"))
        XCTAssertFalse(ok)
        XCTAssertNil(m.busyMessage)
        XCTAssertEqual(m.statusText, "絵コンテの書き出しに失敗しました")
        XCTAssertNotNil(m.errorMessage)
    }

    // MARK: BC11-29: 画像サムネイルのデコードは背景で、縮めて返す

    func testBC11_29_DecodeImageDownsamplesOffMain() async throws {
        let dir = try tmpDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("big.png")
        let ctx = CGContext(data: nil, width: 800, height: 400, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 800, height: 400))
        try StillExporter.writeImage(ctx.makeImage()!, format: .png, to: url)
        // nonisolated なので、メインアクターの外(detached)からそのまま呼べる
        let img = await Task.detached { MediaThumbnail.decodeImage(at: url, maxSide: 50) }.value
        let cg = try XCTUnwrap(img)
        XCTAssertEqual(cg.width, 100, "長辺は maxSide×2 に縮む")
        XCTAssertEqual(cg.height, 50)
        let none = await Task.detached { MediaThumbnail.decodeImage(at: dir.appendingPathComponent("nope.png"), maxSide: 50) }.value
        XCTAssertNil(none)
        // load 経由でも画像が返る
        let item = MediaBrowser.Item(url: url, name: "big.png", kind: .image)
        let loaded = await MediaThumbnail.load(item, maxSide: 50)
        XCTAssertNotNil(loaded)
    }

    // MARK: BC11-17: 音声ライブラリの走査は背景、古い結果は捨てる

    func testBC11_17_ScanLibraryRunsOffMainAndMatchesSyncScan() async throws {
        let dir = try tmpDir(); defer { try? FileManager.default.removeItem(at: dir) }
        try Data([0]).write(to: dir.appendingPathComponent("a.wav"))
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try Data([0]).write(to: dir.appendingPathComponent("sub/b.wav"))
        let bg = await Task.detached { AudioLibrarySheet.scanLibrary(root: dir, subpath: "") }.value   // nonisolated: メインの外から呼べる
        XCTAssertEqual(bg.items.map(\.name), MediaBrowser.scan(folder: dir).map(\.name))
        XCTAssertEqual(bg.subfolders.map(\.relativePath), ["sub"])
        let sub = await Task.detached { AudioLibrarySheet.scanLibrary(root: dir, subpath: "sub") }.value
        XCTAssertEqual(sub.items.map(\.name), ["b.wav"])
    }

    func testBC11_17_ReloadGateDropsStaleGenerations() {
        var gate = LibraryReloadGate()
        let first = gate.next()
        XCTAssertTrue(gate.isCurrent(first))
        let second = gate.next()
        XCTAssertFalse(gate.isCurrent(first), "後から始まった読み直しがあれば、古い結果は反映しない")
        XCTAssertTrue(gate.isCurrent(second))
    }

    // MARK: BC11-21: 画面分割の縦横比は解決済みパスで、背景で取る

    private func writePNG(_ url: URL, width: Int, height: Int) throws {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        try StillExporter.writeImage(ctx.makeImage()!, format: .png, to: url)
    }

    func testBC11_21_SourceAspectReadsImageOffMain() async throws {
        let dir = try tmpDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("wide.png")
        try writePNG(url, width: 200, height: 100)
        let assets = RenderAssets()
        let a = await Task.detached { await ProjectModel.sourceAspect(path: url.path, type: .image, assets: assets) }.value
        XCTAssertEqual(try XCTUnwrap(a), 2.0, accuracy: 1e-9)
        let none = await Task.detached { await ProjectModel.sourceAspect(path: dir.appendingPathComponent("nope.mov").path, type: .video, assets: assets) }.value
        XCTAssertNil(none)
    }

    func testBC11_21_ProjectRelativeSourceUsesItsRealAspect() async throws {
        let dir = try tmpDir(); defer { try? FileManager.default.removeItem(at: dir) }
        try writePNG(dir.appendingPathComponent("tall.png"), width: 100, height: 200)   // 縦長(比 0.5)
        var p = Project.new()
        var c = Clip(); c.id = "r"; c.type = .image; c.src = "tall.png"; c.start = 0; c.duration = 3   // プロジェクト相対
        p.tracks[0].clips = [c]
        let m = ProjectModel(project: p)
        m.notices = OneTimeNotices()
        m.mirror.setFolder(dir.path)
        m.setSelection(ClipSelection(ids: ["r"], primary: "r"))
        let ok = await m.applySplitLayout(.twoSide, gap: false)
        XCTAssertTrue(ok)
        XCTAssertNil(m.busyMessage)
        // 縦長素材は、キャンバスと同じ比として扱われたときと違う配置(切り抜き/拡大)になる
        var q = p
        let canvasOnly = try XCTUnwrap(SplitLayout.apply(.twoSide, to: q, clipIds: ["r"], sourceAspects: [:]))
        q = canvasOnly.project
        XCTAssertNotEqual(m.clip("r")?.scaleOrDefault, q.allClips.first { $0.id == "r" }?.scaleOrDefault, "実寸の縦横比が使われている")
    }

    func testBC11_21_ApplyWaitsForAspectsAndIsOneUndo() async throws {
        let dir = try tmpDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let img = dir.appendingPathComponent("a.png")
        try writePNG(img, width: 300, height: 100)
        var p = Project.new()
        var c = Clip(); c.id = "i"; c.type = .image; c.src = img.path; c.start = 0; c.duration = 3
        p.tracks[0].clips = [c]
        let m = ProjectModel(project: p)
        m.notices = OneTimeNotices()
        m.setSelection(ClipSelection(ids: ["i"], primary: "i"))
        let before = m.project
        m.applySplitLayoutSelected(.twoSide)
        await waitUntilBusy(m)
        XCTAssertNotNil(m.busyMessage, "調べている間はメインが空いていて、編集は止まっている")
        XCTAssertEqual(m.project, before, "取得が終わるまで適用しない")
        await m.splitLayoutTask?.value
        XCTAssertNotEqual(m.project, before)
        XCTAssertNil(m.splitLayoutTask)
        m.effectiveUndoManager.undo()
        XCTAssertEqual(m.project, before)
    }

    // MARK: BC11-30: 設定画面の外部ツール探索は一度だけ・背景で

    func testBC11_30_ToolLookupMatchesLocatorsAndRunsOffMain() async {
        let direct = ExternalToolLookup(aques: AquesTalkLocator.resolve(), whisperExe: WhisperLocator.resolve(),
                                        whisperModel: WhisperLocator.resolveModel(), vad: WhisperLocator.resolveVADModel())
        let bg = await Task.detached { ExternalToolLookup.scan() }.value   // nonisolated: メインの外から呼べる
        XCTAssertEqual(bg, direct)
    }

    // MARK: BC11-35: プリセット一覧はキャッシュし、変更時だけ読み直す

    func testBC11_35_PresetListIsCachedUntilInvalidated() {
        let saved = CustomExportPresetCache.loader
        defer { CustomExportPresetCache.loader = saved; CustomExportPresetCache.invalidate() }
        var reads = 0
        CustomExportPresetCache.loader = { reads += 1; return [CustomExportPreset(name: "縦", width: 1080, height: 1920, codec: "h264", fps: nil)] }
        CustomExportPresetCache.invalidate()
        for _ in 0..<5 { XCTAssertEqual(CustomExportPresetCache.presets.map(\.name), ["縦"]) }
        XCTAssertEqual(reads, 1, "body やメニュー構築のたびには読まない")
        // メニューの組み立ても、キャッシュだけを見る
        var s = MenuState(); s.hasDocument = true
        for _ in 0..<3 { _ = AppMenuSpec.all(s) }
        XCTAssertEqual(reads, 1)
        CustomExportPresetCache.invalidate()
        XCTAssertEqual(CustomExportPresetCache.presets.count, 1)
        XCTAssertEqual(reads, 2, "保存・取り込みのあとは読み直す")
    }

    // MARK: BC11-35: 取り込み後の選択は残す

    func testBC11_35_SelectionKeptWhenStillInList() {
        XCTAssertEqual(SharedPresetSection.keepingSelection("B", in: ["A", "B", "C"]), "B")
        XCTAssertEqual(SharedPresetSection.keepingSelection("X", in: ["A", "B"]), "A", "消えたときだけ先頭")
        XCTAssertEqual(SharedPresetSection.keepingSelection("X", in: []), "X")
    }

    // MARK: BC11-30: 探索の世代管理

    func testBC11_30_ToolScanGateDropsStaleResults() {
        var gate = LibraryReloadGate()
        let first = gate.next(), second = gate.next()
        XCTAssertFalse(gate.isCurrent(first))
        XCTAssertTrue(gate.isCurrent(second))
    }
}
