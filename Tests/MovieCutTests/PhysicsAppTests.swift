import XCTest
@testable import MovieCut
@testable import MovieCutCore

@MainActor
final class PhysicsAppTests: XCTestCase {

    private func clip(_ id: String, _ type: ClipType, start: Double, dur: Double,
                      x: Double = 0.5, y: Double = 0.5) -> Clip {
        var c = Clip()
        c.id = id; c.type = type; c.start = start; c.duration = dur
        c.x = x; c.y = y
        if type == .text { c.text = "あ"; c.fontSize = 80 }
        return c
    }

    /// target(2〜7 の文字、真上)、src／src2(0〜10 の文字)、far(20〜25 の文字)
    private func makeModel() -> ProjectModel {
        var p = Project.new()
        p.width = 400; p.height = 200
        p.tracks[0].clips = [
            clip("target", .text, start: 2, dur: 5, x: 0.5, y: 0.3),
            clip("src", .text, start: 0, dur: 10, x: 0.5, y: 0.85),
            clip("src2", .text, start: 0, dur: 10, x: 0.7, y: 0.85),
            clip("far", .text, start: 20, dur: 5),
        ]
        let m = ProjectModel(project: p)
        m.notices = OneTimeNotices()
        return m
    }

    private func targetClip(_ m: ProjectModel) -> Clip {
        m.project.allClips.first { $0.id == "target" }!
    }

    func testCandidatesExcludeSelfAndOutOfRange() {
        let m = makeModel()
        let ids = m.physicsObstacleCandidates(for: "target").map(\.id)
        XCTAssertEqual(ids, ["src", "src2"])
    }

    func testCandidatesIncludeShapeAndShapeCanBeTarget() {
        var p = Project.new()
        p.width = 400; p.height = 200
        var shape = clip("sh", .shape, start: 0, dur: 10, x: 0.5, y: 0.85)
        shape.w = 0.3; shape.h = 0.3
        shape.figure = Figure(kind: "rect", fill: "#ffffff")
        p.tracks[0].clips = [
            clip("target", .text, start: 2, dur: 5, x: 0.5, y: 0.3),
            shape,
        ]
        let m = ProjectModel(project: p)
        m.notices = OneTimeNotices()
        XCTAssertEqual(m.physicsObstacleCandidates(for: "target").map(\.id), ["sh"])
        XCTAssertTrue(m.applyPhysics(toClip: "sh"))
    }

    func testApplySetObstaclesAndReapplyKeepsSnapshot() throws {
        let m = makeModel()
        XCTAssertTrue(m.applyPhysics(toClip: "target"))
        XCTAssertNotNil(targetClip(m).physics)
        XCTAssertTrue(m.setPhysicsObstacles(toClip: "target", sourceIds: ["src"]))
        let physics = try XCTUnwrap(targetClip(m).physics)
        XCTAssertEqual(physics.obstacles.count, 1)
        XCTAssertEqual(physics.obstacles.first?.sourceClipId, "src")
        XCTAssertEqual(physics.obstacles.first?.centerX ?? -1, 200, accuracy: 1e-9)   // 0.5 × 400
        let baked = targetClip(m).keyframes

        // 出典を動かしても、再適用では保存済み矩形のまま(結果は変わらない。
        // 結果が同一なので edit は「変更なし」で false を返すのがこのコードベースの作法)
        var p = m.project
        let si = p.tracks[0].clips.firstIndex { $0.id == "src" }!
        p.tracks[0].clips[si].x = 0.95
        m.project = p
        _ = m.reapplyPhysics(toClip: "target")
        XCTAssertEqual(targetClip(m).keyframes, baked)
        XCTAssertEqual(targetClip(m).physics?.obstacles.first?.centerX ?? -1, 200, accuracy: 1e-9)

        // 取り直すと新しい姿で取り込まれ、障害物が落下経路から外れて結果が変わる
        XCTAssertTrue(m.recapturePhysicsObstacle(toClip: "target", sourceId: "src"))
        XCTAssertEqual(targetClip(m).physics?.obstacles.first?.centerX ?? -1, 380, accuracy: 1e-9)   // 0.95 × 400
        XCTAssertNotEqual(targetClip(m).keyframes, baked)
    }

    func testRecaptureFailureKeepsSavedRect() throws {
        let m = makeModel()
        XCTAssertTrue(m.applyPhysics(toClip: "target"))
        XCTAssertTrue(m.setPhysicsObstacles(toClip: "target", sourceIds: ["src"]))
        // 出典を区間外へ動かすと取り直せない。保存済み矩形は保持される
        var p = m.project
        let si = p.tracks[0].clips.firstIndex { $0.id == "src" }!
        p.tracks[0].clips[si].start = 100
        m.project = p
        XCTAssertFalse(m.recapturePhysicsObstacle(toClip: "target", sourceId: "src"))
        XCTAssertEqual(targetClip(m).physics?.obstacles.first?.centerX ?? -1, 200, accuracy: 1e-9)
    }

    func testSetObstaclesFailureIsNotified() throws {
        let m = makeModel()
        XCTAssertTrue(m.applyPhysics(toClip: "target"))
        // 区間外の出典だけを指定すると取り込みは全部失敗する。結果は同一で
        // edit が false を返す経路でも、失敗は通知される(ゲート指摘の確定バグ)
        XCTAssertFalse(m.setPhysicsObstacles(toClip: "target", sourceIds: ["far"]))
        XCTAssertTrue(targetClip(m).physics?.obstacles.isEmpty ?? false)
        XCTAssertTrue(m.statusText.contains("取り込めませんでした"))
    }

    func testSetObstaclesPreservesNilSourceObstacles() throws {
        let m = makeModel()
        XCTAssertTrue(m.applyPhysics(toClip: "target"))
        // 出典 ID を持たない障害物を直接仕込む(第1段のファイル等がありうる)
        var p = m.project
        let ti = p.tracks[0].clips.firstIndex { $0.id == "target" }!
        var physics = try XCTUnwrap(p.tracks[0].clips[ti].physics)
        physics.obstacles.append(PhysicsObstacle(centerX: 10, centerY: 10, width: 20, height: 20))
        p.tracks[0].clips[ti].physics = physics
        m.project = p
        XCTAssertTrue(m.setPhysicsObstacles(toClip: "target", sourceIds: ["src"]))
        let obstacles = targetClip(m).physics?.obstacles ?? []
        XCTAssertEqual(obstacles.count, 2)
        XCTAssertTrue(obstacles.contains { $0.sourceClipId == nil })
        XCTAssertTrue(obstacles.contains { $0.sourceClipId == "src" })
    }

    func testSetObstaclesPreservesExistingOrder() throws {
        let m = makeModel()
        XCTAssertTrue(m.applyPhysics(toClip: "target"))
        XCTAssertTrue(m.setPhysicsObstacles(toClip: "target", sourceIds: ["src", "src2"]))
        // nil 出典を真ん中に仕込む: [src, nil, src2]
        var p = m.project
        let ti = p.tracks[0].clips.firstIndex { $0.id == "target" }!
        var physics = try XCTUnwrap(p.tracks[0].clips[ti].physics)
        physics.obstacles.insert(PhysicsObstacle(centerX: 1, centerY: 1, width: 10, height: 10), at: 1)
        p.tracks[0].clips[ti].physics = physics
        m.project = p
        // src を外しても残りの並びは保たれる
        XCTAssertTrue(m.setPhysicsObstacles(toClip: "target", sourceIds: ["src2"]))
        let obstacles = targetClip(m).physics?.obstacles ?? []
        XCTAssertEqual(obstacles.count, 2)
        XCTAssertNil(obstacles[0].sourceClipId)
        XCTAssertEqual(obstacles[1].sourceClipId, "src2")
    }

    func testRemoveObstacleReapplies() throws {
        let m = makeModel()
        XCTAssertTrue(m.applyPhysics(toClip: "target"))
        XCTAssertTrue(m.setPhysicsObstacles(toClip: "target", sourceIds: ["src"]))
        XCTAssertTrue(m.removePhysicsObstacle(toClip: "target", sourceId: "src"))
        XCTAssertTrue(targetClip(m).physics?.obstacles.isEmpty ?? false)
    }

    func testClearPhysicsRestores() throws {
        let m = makeModel()
        let before = targetClip(m)
        XCTAssertTrue(m.applyPhysics(toClip: "target"))
        XCTAssertNotNil(targetClip(m).physics)
        XCTAssertTrue(m.clearPhysics(clipId: "target"))
        XCTAssertNil(targetClip(m).physics)
        XCTAssertEqual(targetClip(m).keyframes, before.keyframes)
        XCTAssertEqual(targetClip(m).x, before.x)
        XCTAssertEqual(targetClip(m).y, before.y)
    }
}
