import XCTest
@testable import MovieCut
import MovieCutCore

/// 擬似カメラロール（仕様 07）の App 側: モデル経由の適用・解除・パラメータとキーフレームの編集・Undo。
/// 追従の生成そのもの（Vision の実走）は実写での実機確認の範囲（未確認事項）で、ここでは扱わない。
@MainActor
final class PseudoCameraAppTests: XCTestCase {

    private func makeModel() -> ProjectModel {
        var p = Project.new()
        var c = Clip(); c.id = "v1"; c.type = .video; c.src = "a.mp4"; c.start = 2; c.duration = 10
        p.tracks[0].clips = [c]
        let m = ProjectModel(project: p)
        m.selectedClipId = "v1"
        m.currentTime = 5
        return m
    }

    private func camera(_ m: ProjectModel) -> PseudoCamera? { m.project.tracks[0].clips[0].pseudoCamera }

    func testApplyAndRemoveThroughModel() throws {
        let m = makeModel()
        XCTAssertNil(camera(m))
        XCTAssertTrue(m.canApplyPseudoCamera(m.project.tracks[0].clips[0]))
        m.applyPseudoCamera(clipId: "v1")
        let pc = try XCTUnwrap(camera(m))
        XCTAssertTrue(pc.enabled)
        XCTAssertEqual(pc.targetHeight, 0.7)
        XCTAssertTrue(pc.keyframes.isEmpty)
        XCTAssertTrue(pc.state(at: 3).isIdentity, "付けた直後は全体表示（C-01）")
        // 保存して読み直しても残る（S-01）
        let back = try Project.decode(from: m.project.encoded())
        XCTAssertEqual(back.tracks[0].clips[0].pseudoCamera, pc)
        m.removePseudoCamera(clipId: "v1")
        XCTAssertNil(camera(m))
        // Undo で戻る
        m.effectiveUndoManager.undo()
        XCTAssertNotNil(camera(m))
    }

    func testImageClipCannotApply() {
        let m = makeModel()
        var img = Clip(); img.type = .image; img.src = "a.png"
        XCTAssertFalse(m.canApplyPseudoCamera(img), "静止画は対象外（仕様 §8）")
    }

    func testParamsAndKeyframeOpsThroughModel() throws {
        let m = makeModel()
        m.applyPseudoCamera(clipId: "v1")
        m.updatePseudoCamera(clipId: "v1", "テスト") { pc in
            pc.targetHeight = 0.85; pc.smoothness = 0.2; pc.lag = 0.3; pc.handheld = 0.5
            pc.subjectRect = TrackRect(x: 0.3, y: 0.2, w: 0.25, h: 0.5)
        }
        var pc = try XCTUnwrap(camera(m))
        XCTAssertEqual(pc.targetHeight, 0.85)
        XCTAssertEqual(pc.subjectRect?.w, 0.25)

        // キーの設定（M-01 / M-02）: 無い時刻には作られ、同じ時刻では置き換わる
        m.setPseudoCameraKeyframe(clipId: "v1", at: 2, state: PseudoCameraState(cx: 0.6, cy: 0.4, zoom: 2, rotation: 3))
        pc = try XCTUnwrap(camera(m))
        XCTAssertEqual(pc.keyframes.count, 1)
        XCTAssertEqual(pc.keyframeState(at: 2).cx, 0.6)
        m.setPseudoCameraKeyframe(clipId: "v1", at: 2, state: PseudoCameraState(cx: 0.7, cy: 0.4, zoom: 2.5, rotation: 0))
        pc = try XCTUnwrap(camera(m))
        XCTAssertEqual(pc.keyframes.count, 1, "同じ時刻のキーは置き換え")
        XCTAssertEqual(pc.keyframes[0].cx, 0.7)

        // キーの削除
        m.deletePseudoCameraKeyframe(clipId: "v1", at: 2)
        XCTAssertTrue(try XCTUnwrap(camera(m)).keyframes.isEmpty)
        // Undo 1 回でキーが戻る
        m.effectiveUndoManager.undo()
        XCTAssertEqual(try XCTUnwrap(camera(m)).keyframes.count, 1)
    }

    func testDisableKeepsKeyframes() throws {
        // R-03: オフにしてもキーフレームは保持され、オンで復帰する
        let m = makeModel()
        m.applyPseudoCamera(clipId: "v1")
        m.setPseudoCameraKeyframe(clipId: "v1", at: 1, state: PseudoCameraState(cx: 0.5, cy: 0.5, zoom: 3, rotation: 0))
        m.updatePseudoCamera(clipId: "v1", "テスト") { $0.enabled = false }
        var pc = try XCTUnwrap(camera(m))
        XCTAssertFalse(pc.enabled)
        XCTAssertEqual(pc.keyframes.count, 1)
        m.updatePseudoCamera(clipId: "v1", "テスト") { $0.enabled = true }
        pc = try XCTUnwrap(camera(m))
        XCTAssertTrue(pc.enabled)
        XCTAssertEqual(pc.keyframeState(at: 1).zoom, 3)
    }
}
