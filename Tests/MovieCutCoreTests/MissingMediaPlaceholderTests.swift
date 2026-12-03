import XCTest
@testable import MovieCutCore

final class MissingMediaPlaceholderTests: XCTestCase {
    private func project(src: String = "/nonexistent/dir/消えた素材.png") -> Project {
        var p = Project()
        p.width = 640; p.height = 360; p.bg = "#000000"
        var c = Clip(); c.type = .image; c.src = src; c.start = 0; c.duration = 5
        p.tracks = [Track(name: "L1")]
        p.tracks[0].clips = [c]
        return p
    }

    private func pixel(_ img: CGImage, _ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int) {
        let data = img.dataProvider!.data! as Data
        let bpr = img.bytesPerRow, o = y * bpr + x * 4
        return (Int(data[o + 2]), Int(data[o + 1]), Int(data[o]))  // BGRA
    }

    // MARK: B-1(ライン8) 書き出し前の素材欠落の検出

    func testMissingFileNamesFindsOverlappingMissingClip() {
        let p = project()
        XCTAssertEqual(MissingMediaPlaceholder.missingFileNames(in: p, from: 0, to: 5), ["消えた素材.png"])
        XCTAssertEqual(MissingMediaPlaceholder.missingFileNames(in: p, from: 10, to: 12), [], "範囲外のクリップは対象にしない")
        XCTAssertEqual(MissingMediaPlaceholder.missingFileNames(in: p, from: 0, to: 5, exists: { _ in true }), [], "実在すれば欠落ではない")
    }

    func testMissingFileNamesSkipsHiddenTracksAndDisabledClips() {
        var p = project()
        p.tracks[0].hidden = true
        XCTAssertEqual(MissingMediaPlaceholder.missingFileNames(in: p, from: 0, to: 5), [], "隠しトラックは描かれないので対象外")
        var q = project()
        q.tracks[0].clips[0].disabled = true
        XCTAssertEqual(MissingMediaPlaceholder.missingFileNames(in: q, from: 0, to: 5), [], "無効化されたクリップは対象外")
    }

    /// B-1 精査 B1-1: compound の中身の欠落も検出する(子の時刻は親の時間軸へ変換)。
    func testMissingFileNamesRecursesIntoCompound() {
        var inner = Clip(); inner.type = .image; inner.src = "/nonexistent/inner.png"; inner.start = 1; inner.duration = 2
        var innerTrack = Track(name: "in"); innerTrack.clips = [inner]
        var comp = Clip(); comp.type = .compound; comp.start = 2; comp.duration = 5; comp.tracks = [innerTrack]
        var p = Project(); p.width = 640; p.height = 360
        p.tracks = [Track(name: "L1")]; p.tracks[0].clips = [comp]
        XCTAssertEqual(MissingMediaPlaceholder.missingFileNames(in: p, from: 0, to: 10), ["inner.png"], "複合の中の欠落も検出する")
        XCTAssertEqual(MissingMediaPlaceholder.missingFileNames(in: p, from: 20, to: 30), [], "親の範囲外なら子も対象外")
        // scene の中身も検出する
        var scene = SceneDefinition(); scene.id = "s1"; scene.tracks = [innerTrack]
        var sc = Clip(); sc.type = .scene; sc.sceneId = "s1"; sc.start = 0; sc.duration = 5
        var q = Project(); q.width = 640; q.height = 360; q.scenes = [scene]
        q.tracks = [Track(name: "L1")]; q.tracks[0].clips = [sc]
        XCTAssertEqual(MissingMediaPlaceholder.missingFileNames(in: q, from: 0, to: 10), ["inner.png"], "シーンの中の欠落も検出する")
    }

    /// B-1 再精査: 親クリップの区間の外にある子は描かれないので検出しない。
    func testMissingFileNamesClipsChildRangeToParentClip() {
        var inner = Clip(); inner.type = .image; inner.src = "/nonexistent/far.png"; inner.start = 8; inner.duration = 2
        var innerTrack = Track(name: "in"); innerTrack.clips = [inner]
        var comp = Clip(); comp.type = .compound; comp.start = 0; comp.duration = 5; comp.tracks = [innerTrack]
        var p = Project(); p.width = 640; p.height = 360
        p.tracks = [Track(name: "L1")]; p.tracks[0].clips = [comp]
        XCTAssertEqual(MissingMediaPlaceholder.missingFileNames(in: p, from: 0, to: 20), [], "親の尺の外の子は対象外")
        // offset が付いていれば、窓の中に入る子は検出する
        comp.offset = 6
        p.tracks[0].clips = [comp]
        XCTAssertEqual(MissingMediaPlaceholder.missingFileNames(in: p, from: 0, to: 20), ["far.png"], "offset で窓に入る子は検出する")
    }

    /// B-1 精査: 区間の境界(ちょうど端で接するクリップは対象外)。
    func testMissingFileNamesBoundary() {
        var p = project()   // クリップは [0, 5)
        XCTAssertEqual(MissingMediaPlaceholder.missingFileNames(in: p, from: 5, to: 9), [], "範囲の開始で終わるクリップは対象外")
        var c = Clip(); c.type = .image; c.src = "/nonexistent/late.png"; c.start = 5; c.duration = 2
        p.tracks[0].clips = [c]
        XCTAssertEqual(MissingMediaPlaceholder.missingFileNames(in: p, from: 0, to: 5), [], "範囲の終わりから始まるクリップは対象外")
    }

    /// B-1 精査 B1-4: 音声系(audio／voice)の欠落は対象外(映像が黒くなる問題ではないため)。
    func testMissingFileNamesSkipsAudioAndVoice() {
        var p = Project(); p.width = 640; p.height = 360
        var a = Clip(); a.type = .audio; a.src = "/nonexistent/bgm.mp3"; a.start = 0; a.duration = 5
        var v = Clip(); v.type = .voice; v.src = "/nonexistent/voice.wav"; v.start = 0; v.duration = 5
        p.tracks = [Track(name: "L1")]; p.tracks[0].clips = [a, v]
        XCTAssertEqual(MissingMediaPlaceholder.missingFileNames(in: p, from: 0, to: 5), [])
    }

    /// B-1 精査 B1-3: 同じ素材は1回だけ数える。
    func testMissingFileNamesDeduplicates() {
        var p = project()
        var c2 = Clip(); c2.type = .image; c2.src = "/nonexistent/dir/消えた素材.png"; c2.start = 1; c2.duration = 2
        p.tracks[0].clips.append(c2)
        XCTAssertEqual(MissingMediaPlaceholder.missingFileNames(in: p, from: 0, to: 5), ["消えた素材.png"])
    }

    func testPlaceholderDrawnDarkRedWhenEnabled() {
        let p = project()
        let img = Renderer(project: p, assets: RenderAssets(), missingMediaPlaceholder: true).renderImage(t: 1)!
        let l = MissingMediaPlaceholder.layout(canvasWidth: 640, canvasHeight: 360, fileName: "x")
        // 札の左上寄り(文字に当たらない所)が暗い赤
        let px = pixel(img, Int(l.card.minX) + 12, Int(l.card.minY) + 12)
        XCTAssertGreaterThan(px.r, 60); XCTAssertLessThan(px.r, 140)
        XCTAssertLessThan(px.g, 40); XCTAssertLessThan(px.b, 40)
        // 札の外は背景のまま
        let out = pixel(img, 5, 5)
        XCTAssertEqual(out.r + out.g + out.b, 0)
        // 文字がある: 札の中に白っぽい画素が存在する
        var bright = 0
        for y in Int(l.card.minY)..<Int(l.card.maxY) {
            for x in stride(from: Int(l.card.minX), to: Int(l.card.maxX), by: 1) where pixel(img, x, y).g > 200 { bright += 1 }
        }
        XCTAssertGreaterThan(bright, 50)
    }

    func testDefaultKeepsSkippingMissingMedia() {
        let img = Renderer(project: project(), assets: RenderAssets()).renderImage(t: 1)!
        let l = MissingMediaPlaceholder.layout(canvasWidth: 640, canvasHeight: 360, fileName: "x")
        let px = pixel(img, Int(l.card.minX) + 12, Int(l.card.minY) + 12)
        XCTAssertEqual(px.r + px.g + px.b, 0)
    }

    func testLayoutAndShortName() {
        let l = MissingMediaPlaceholder.layout(canvasWidth: 1920, canvasHeight: 1080, fileName: "a.png")
        XCTAssertEqual(l.card.midX, 960, accuracy: 0.01); XCTAssertEqual(l.card.midY, 540, accuracy: 0.01)
        XCTAssertGreaterThan(l.titleSize, l.nameSize)
        XCTAssertLessThan(l.titleY, l.nameY)
        let long = String(repeating: "あ", count: 80) + ".mov"
        XCTAssertEqual(MissingMediaPlaceholder.shortName(long, limit: 32).count, 32)
        XCTAssertEqual(MissingMediaPlaceholder.shortName("a.png", limit: 32), "a.png")
        XCTAssertEqual(MissingMediaPlaceholder.title, "メディアが見つかりません")
    }

    func testTimelineMarkDecision() {
        var c = Clip(); c.type = .video; c.src = "/gone.mov"
        XCTAssertNil(MissingMediaPlaceholder.timelineMark(for: c, width: 100, exists: { _ in true }))
        let m = MissingMediaPlaceholder.timelineMark(for: c, width: 100, exists: { _ in false })
        XCTAssertEqual(m?.hatch, true); XCTAssertEqual(m?.showsBadge, true)
        XCTAssertTrue(m!.help.contains("メディアが見つかりません"))
        XCTAssertEqual(MissingMediaPlaceholder.timelineMark(for: c, width: 10, exists: { _ in false })?.showsBadge, false)
        XCTAssertEqual(MissingMediaPlaceholder.timelineMark(for: c, width: 1, exists: { _ in false })?.hatch, false)
        c.src = ""; XCTAssertNil(MissingMediaPlaceholder.timelineMark(for: c, width: 100, exists: { _ in false }))
        c.src = nil; XCTAssertNil(MissingMediaPlaceholder.timelineMark(for: c, width: 100, exists: { _ in false }))
        var t = Clip(); t.type = .text
        XCTAssertNil(MissingMediaPlaceholder.timelineMark(for: t, width: 100, exists: { _ in false }))
    }
}
