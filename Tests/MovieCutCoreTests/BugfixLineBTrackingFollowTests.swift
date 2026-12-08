import XCTest
@testable import MovieCutCore

/// バグチェック期間 修正ラインB の回帰テスト。
/// 平面トラッキング(BC4-01)と画面内文字(BC4-02)が、オブジェクトマスク・追跡と
/// 同じく分割・頭トリムに追従すること。どちらも時刻はクリップの頭基準。
final class BugfixLineBTrackingFollowTests: XCTestCase {
    private func quad(_ x: Double) -> PlanarQuad {
        PlanarQuad(topLeft: PlanePoint(x: x, y: 0.1), topRight: PlanePoint(x: x + 0.2, y: 0.1),
                   bottomRight: PlanePoint(x: x + 0.2, y: 0.3), bottomLeft: PlanePoint(x: x, y: 0.3))
    }

    private func planarTrack(times: [Double], lostAt: Double? = nil) -> PlanarTrack {
        PlanarTrack(sourceClipId: "c1", startQuad: quad(0),
                    samples: times.map { PlanarTrackSample(t: $0, quad: quad($0 / 10)) }, lostAt: lostAt)
    }

    private func screenText(times: [Double]) -> ScreenTextResult {
        ScreenTextResult(lines: times.map {
            ScreenTextLine(text: "行\($0)", confidence: 0.9, rect: TrackRect(x: 0.1, y: 0.1, w: 0.3, h: 0.05), t: $0)
        }, language: "ja")
    }

    // MARK: BC4-01 平面トラッキング

    // 分割: サンプルは切れ目で振り分けられ、右は -cut される。境界のサンプルは両側に入る。
    func testPlanarTrackSplitDividesSamples() {
        let parts = planarTrack(times: [0, 2, 4, 6]).split(at: 4)
        XCTAssertEqual(parts.left?.samples.map(\.t), [0, 2, 4])
        XCTAssertEqual(parts.right?.samples.map(\.t), [0, 2])
        XCTAssertEqual(parts.right?.samples.first?.quad, quad(0.4))   // 元の t=4 の四角形が右の頭に来る
        // 片側にサンプルが無ければ、その側は無しになる
        let after = planarTrack(times: [5, 6]).split(at: 4)
        XCTAssertNil(after.left)
        XCTAssertEqual(after.right?.samples.map(\.t), [1, 2])
    }

    // 分割: 見失い時刻も振り分けられる(オブジェクト追跡と同じ規則)。
    func testPlanarTrackSplitWithLostAt() {
        let parts = planarTrack(times: [1, 3, 5], lostAt: 4).split(at: 2)
        XCTAssertEqual(parts.left?.samples.map(\.t), [1])
        XCTAssertNil(parts.left?.lostAt)
        XCTAssertEqual(parts.right?.samples.map(\.t), [1, 3])
        XCTAssertEqual(parts.right?.lostAt, 2)
        let lost = planarTrack(times: [1, 3, 5], lostAt: 1).split(at: 2)
        XCTAssertEqual(lost.left?.lostAt, 1)
        XCTAssertNil(lost.right)
    }

    // 頭トリム: 頭より前になるサンプルは落ち、見失い時刻もずれる。
    func testPlanarTrackShiftedByHead() {
        let cut = planarTrack(times: [0.5, 2, 4]).shiftedByHead(2)
        XCTAssertEqual(cut.samples.map(\.t), [0, 2])
        let withLost = planarTrack(times: [1, 3], lostAt: 4).shiftedByHead(1.5)
        XCTAssertEqual(withLost.samples.map(\.t), [1.5])
        XCTAssertEqual(withLost.lostAt, 2.5)
    }

    // MARK: BC4-02 画面内文字

    func testScreenTextSplitDividesLines() {
        let parts = screenText(times: [0.5, 1.5, 2.5]).split(at: 1.5)
        XCTAssertEqual(parts.left?.lines.map(\.t), [0.5, 1.5])   // 境界の行は両側に残る
        XCTAssertEqual(parts.right?.lines.map(\.t), [0, 1.0])
        XCTAssertEqual(parts.right?.language, "ja")
        let after = screenText(times: [2, 3]).split(at: 1.5)
        XCTAssertNil(after.left)
        XCTAssertEqual(after.right?.lines.map(\.t), [0.5, 1.5])
    }

    func testScreenTextShiftedByHead() {
        let cut = screenText(times: [0.5, 1.5, 2.5]).shiftedByHead(1)
        XCTAssertEqual(cut.lines.map(\.t), [0.5, 1.5])
        XCTAssertEqual(cut.language, "ja")
    }

    // MARK: 統合(ClipEditing)

    // クリップ分割で、平面トラッキングと画面内文字が両断片へ正しく付く。
    func testClipSplitFollowsPlanarTrackAndScreenText() throws {
        var c = Clip()
        c.id = "c1"; c.type = .video; c.start = 10; c.duration = 8; c.src = "/x/a.mp4"
        c.planarTrack = planarTrack(times: [0, 2, 4, 6])
        c.screenText = screenText(times: [1, 4, 7])
        let pair = try XCTUnwrap(ClipEditing.split(c, at: 14))   // cut = 4
        XCTAssertEqual(pair.left.planarTrack?.samples.map(\.t), [0, 2, 4])
        XCTAssertEqual(pair.right.planarTrack?.samples.map(\.t), [0, 2])
        XCTAssertEqual(pair.left.screenText?.lines.map(\.t), [1, 4])
        XCTAssertEqual(pair.right.screenText?.lines.map(\.t), [0, 3])
    }

    // 頭トリムで、平面トラッキングと画面内文字が頭の移動に追従する。
    func testTrimLeftShiftsPlanarTrackAndScreenText() throws {
        var c = Clip()
        c.id = "c1"; c.type = .video; c.start = 0; c.duration = 10; c.src = "/x/a.mp4"
        c.planarTrack = planarTrack(times: [1, 3, 5])
        c.screenText = screenText(times: [1, 3])
        var tr = Track(); tr.id = "t1"; tr.clips = [c]
        var p = Project.new(); p.tracks = [tr]
        let r = ClipEditing.trimLeft(in: p, clipId: "c1", deltaT: 2, playhead: 0, pps: 100, snapEnabled: false)
        let after = try XCTUnwrap(r.project.tracks.first?.clips.first)
        XCTAssertEqual(after.start, 2)
        XCTAssertEqual(after.planarTrack?.samples.map(\.t), [1, 3])
        XCTAssertEqual(after.screenText?.lines.map(\.t), [1])
    }

    // メニュー「再生位置より前を切り落とす」(trimBefore)でも追従する(精査 B1 の回帰)。
    func testTrimBeforeShiftsPlanarTrackAndScreenText() throws {
        var c = Clip()
        c.id = "c1"; c.type = .video; c.start = 0; c.duration = 10; c.src = "/x/a.mp4"
        c.planarTrack = planarTrack(times: [1, 3, 5])
        c.screenText = screenText(times: [1, 3])
        var tr = Track(); tr.id = "t1"; tr.clips = [c]
        var p = Project.new(); p.tracks = [tr]
        let r = try XCTUnwrap(ClipEditing.trimBefore(in: p, clipId: "c1", at: 3))
        let after = try XCTUnwrap(r.tracks.first?.clips.first)
        XCTAssertEqual(after.start, 3)
        XCTAssertEqual(after.planarTrack?.samples.map(\.t), [0, 2])
        XCTAssertEqual(after.screenText?.lines.map(\.t), [0])
    }
}
