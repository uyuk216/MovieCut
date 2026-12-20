import XCTest
import MovieCutCore
@testable import MovieCut

/// モーションパス第2段・第1歩（モード切替 UI の配線）。
/// オン/オフは `positionPath` だけを書き換え、キー列は無変換で可逆。
@MainActor
final class MotionPathToggleAppTests: XCTestCase {

    private func image(_ id: String, keyed: Bool = true) -> Clip {
        var c = Clip()
        c.id = id
        c.type = .image
        c.start = 0
        c.duration = 10
        c.x = 0.5
        c.y = 0.5
        if keyed {
            c.keyframes = [
                "x": [Keyframe(t: 0, v: 0.2, ease: .easeInOut),
                      Keyframe(t: 5, v: 0.6, ease: .bezier(0.7, 0, 0.2, 1)),
                      Keyframe(t: 10, v: 0.3)],
                "y": [Keyframe(t: 0, v: 0.8, ease: .easeInOut),
                      Keyframe(t: 10, v: 0.2)],
            ]
        }
        return c
    }

    private func makeModel(_ clips: [Clip]) -> ProjectModel {
        var p = Project.new()
        p.tracks[0].clips = clips
        let m = ProjectModel(project: p)
        m.notices = OneTimeNotices()
        return m
    }

    func testOnWritesSplineOnlyAndOffRestoresExactly() {
        let original = image("c1")
        let m = makeModel([original])
        XCTAssertTrue(m.setPositionPath(clipId: "c1", on: true))
        let on = m.project.tracks[0].clips[0]
        XCTAssertEqual(on.positionPath, "spline")
        var expected = original
        expected.positionPath = "spline"
        XCTAssertEqual(on, expected, "オンで変わるのは positionPath だけのはず")

        XCTAssertTrue(m.setPositionPath(clipId: "c1", on: false))
        XCTAssertEqual(m.project.tracks[0].clips[0], original,
                       "オフで元のクリップに完全に戻るはず（キー無変換の可逆切替）")
    }

    func testSameDirectionIsNoOp() {
        let m = makeModel([image("c1")])
        XCTAssertFalse(m.setPositionPath(clipId: "c1", on: false))
        XCTAssertTrue(m.setPositionPath(clipId: "c1", on: true))
        XCTAssertFalse(m.setPositionPath(clipId: "c1", on: true))
    }

    func testToggleIsOneUndoStepEach() {
        let m = makeModel([image("c1")])
        XCTAssertTrue(m.setPositionPath(clipId: "c1", on: true))
        m.effectiveUndoManager.undo()
        XCTAssertNil(m.project.tracks[0].clips[0].positionPath)
        m.effectiveUndoManager.redo()
        XCTAssertEqual(m.project.tracks[0].clips[0].positionPath, "spline")
    }

    func testUnknownValueBlocksOnAndIsPreserved() {
        var c = image("c1")
        c.extra["positionPath"] = .string("bezier")
        let m = makeModel([c])
        XCTAssertFalse(m.setPositionPath(clipId: "c1", on: true),
                       "未知値が保持されている間はオンにしない")
        let after = m.project.tracks[0].clips[0]
        XCTAssertNil(after.positionPath)
        XCTAssertEqual(after.extra["positionPath"], .string("bezier"),
                       "未知値は原文のまま保持されるはず")
        XCTAssertEqual(after, c)
    }

    func testLockedRejectsToggle() {
        let m = makeModel([image("c1")])
        m.busyMessage = "処理中"
        XCTAssertTrue(m.isLocked)
        XCTAssertFalse(m.setPositionPath(clipId: "c1", on: true))
        XCTAssertNil(m.project.tracks[0].clips[0].positionPath)
    }

    /// `"positionPath": null` は「キー無し」扱いで、未知値にはならない
    /// (Lenient が decodeIfPresent で null を nil に畳む。Windows と同じ)。
    func testNullPositionPathIsNotUnknown() throws {
        let json = #"{"id":"c1","type":"image","start":0,"duration":10,"x":0.5,"y":0.5,"positionPath":null}"#
        let c = try JSONDecoder().decode(Clip.self, from: Data(json.utf8))
        XCTAssertNil(c.positionPath)
        XCTAssertNil(c.extra["positionPath"], "null は extra に保持されないはず")
        let m = makeModel([c])
        XCTAssertTrue(m.setPositionPath(clipId: "c1", on: true),
                      "null のクリップは通常どおりオンにできるはず")
    }

    /// 未知値クリップの保存→再読込で原文が残る。
    func testUnknownValueSurvivesEncodeDecode() throws {
        var c = image("c1")
        c.extra["positionPath"] = .string("bezier")
        let data = try JSONEncoder().encode(c)
        let back = try JSONDecoder().decode(Clip.self, from: data)
        XCTAssertNil(back.positionPath)
        XCTAssertEqual(back.extra["positionPath"], .string("bezier"))
    }

    func testKeylessClipCanToggle() {
        let m = makeModel([image("c1", keyed: false)])
        XCTAssertTrue(m.setPositionPath(clipId: "c1", on: true))
        XCTAssertEqual(m.project.tracks[0].clips[0].positionPath, "spline")
    }
}
