import XCTest
import CoreGraphics
@testable import MovieCutCore

final class PhysicsCaptureTests: XCTestCase {

    private func project(clips: [Clip]) -> Project {
        var p = Project()
        p.width = 400; p.height = 200
        var tr = Track(name: "V"); tr.clips = clips
        p.tracks = [tr]
        p.characters = []
        return p
    }

    private func textClip(id: String, start: Double, dur: Double, x: Double = 0.25, y: Double = 0.5) -> Clip {
        var c = Clip()
        c.id = id; c.type = .text; c.start = start; c.duration = dur
        c.text = "あ"; c.fontSize = 80
        c.x = x; c.y = y
        return c
    }

    func testCaptureStaticPosition() throws {
        let source = textClip(id: "src", start: 0, dur: 10)
        let target = textClip(id: "tgt", start: 2, dur: 5)
        let renderer = Renderer(project: project(clips: [source, target]), assets: RenderAssets())
        let ob = try XCTUnwrap(PhysicsCapture.obstacle(source: source, target: target, renderer: renderer))
        XCTAssertEqual(ob.centerX, 100, accuracy: 1e-9)   // 0.25 × 400
        XCTAssertEqual(ob.centerY, 100, accuracy: 1e-9)   // 0.5 × 200
        XCTAssertGreaterThan(ob.width, 0)
        XCTAssertGreaterThan(ob.height, 0)
        XCTAssertEqual(ob.sourceClipId, "src")
        let size = try XCTUnwrap(renderer.objectSize(of: source, at: 2))
        XCTAssertEqual(ob.width, Double(size.width), accuracy: 1e-9)
        XCTAssertEqual(ob.height, Double(size.height), accuracy: 1e-9)
    }

    func testCaptureEvaluatesKeysAtTargetStart() throws {
        var source = textClip(id: "src", start: 0, dur: 10)
        source.keyframes = ["x": [Keyframe(t: 0, v: 0.1), Keyframe(t: 4, v: 0.5)]]
        let target = textClip(id: "tgt", start: 2, dur: 5)
        let renderer = Renderer(project: project(clips: [source, target]), assets: RenderAssets())
        let ob = try XCTUnwrap(PhysicsCapture.obstacle(source: source, target: target, renderer: renderer))
        // ローカル時刻 2 の補間値 0.3 → 0.3 × 400
        XCTAssertEqual(ob.centerX, 120, accuracy: 1e-9)
    }

    func testCapturePathModeSource() throws {
        var source = textClip(id: "src", start: 0, dur: 10)
        source.positionPath = "spline"
        source.keyframes = [
            "x": [Keyframe(t: 0, v: 0.1), Keyframe(t: 4, v: 0.5)],
            "y": [Keyframe(t: 0, v: 0.2), Keyframe(t: 4, v: 0.6)],
        ]
        let target = textClip(id: "tgt", start: 2, dur: 5)
        let renderer = Renderer(project: project(clips: [source, target]), assets: RenderAssets())
        let ob = try XCTUnwrap(PhysicsCapture.obstacle(source: source, target: target, renderer: renderer))
        let expected = Animation.position(in: source, at: 2)
        XCTAssertEqual(ob.centerX, expected.x * 400, accuracy: 1e-9)
        XCTAssertEqual(ob.centerY, expected.y * 200, accuracy: 1e-9)
    }

    func testCaptureReflectsScale() throws {
        var source = textClip(id: "src", start: 0, dur: 10)
        let target = textClip(id: "tgt", start: 2, dur: 5)
        let p = project(clips: [source, target])
        let renderer = Renderer(project: p, assets: RenderAssets())
        let base = try XCTUnwrap(PhysicsCapture.obstacle(source: source, target: target, renderer: renderer))
        source.scale = 2
        let scaled = try XCTUnwrap(PhysicsCapture.obstacle(source: source, target: target, renderer: renderer))
        XCTAssertEqual(scaled.width, base.width * 2, accuracy: 1e-9)
        XCTAssertEqual(scaled.height, base.height * 2, accuracy: 1e-9)
    }

    func testCaptureWithNonzeroSourceStart() throws {
        // 出典の開始が 0 でない場合: 位置はローカル時刻、大きさはプロジェクト時刻で評価する
        var source = textClip(id: "src", start: 3, dur: 10)
        source.keyframes = [
            "x": [Keyframe(t: 0, v: 0.1), Keyframe(t: 4, v: 0.5)],
            "scale": [Keyframe(t: 0, v: 1), Keyframe(t: 4, v: 2)],
        ]
        let target = textClip(id: "tgt", start: 5, dur: 5)
        let renderer = Renderer(project: project(clips: [source, target]), assets: RenderAssets())
        let ob = try XCTUnwrap(PhysicsCapture.obstacle(source: source, target: target, renderer: renderer))
        // ローカル時刻 2 の補間値 0.3 → 0.3 × 400
        XCTAssertEqual(ob.centerX, 120, accuracy: 1e-9)
        // 大きさはプロジェクト時刻 5 の評価(scale 1.5)と一致する
        let size = try XCTUnwrap(renderer.objectSize(of: source, at: 5))
        XCTAssertEqual(ob.width, Double(size.width), accuracy: 1e-9)
        XCTAssertEqual(ob.height, Double(size.height), accuracy: 1e-9)
        // scale キーの無い出典と比べて 1.5 倍(時刻引数の取り違えでも検出できる形)
        var plain = source
        plain.keyframes = ["x": [Keyframe(t: 0, v: 0.1), Keyframe(t: 4, v: 0.5)]]
        let base = try XCTUnwrap(PhysicsCapture.obstacle(source: plain, target: target, renderer: renderer))
        XCTAssertEqual(ob.width / base.width, 1.5, accuracy: 1e-9)
        XCTAssertEqual(ob.height / base.height, 1.5, accuracy: 1e-9)
    }

    func testCaptureAtExactEndIsIncluded() throws {
        // 設計 §13.2: 区間外は「duration 超」。終了時刻ちょうどは含む
        let source = textClip(id: "src", start: 3, dur: 4)
        let target = textClip(id: "tgt", start: 7, dur: 2)
        let renderer = Renderer(project: project(clips: [source, target]), assets: RenderAssets())
        XCTAssertNotNil(PhysicsCapture.obstacle(source: source, target: target, renderer: renderer))
        let past = textClip(id: "tgt", start: 7.001, dur: 2)
        XCTAssertNil(PhysicsCapture.obstacle(source: source, target: past, renderer: renderer))
    }

    func testCaptureOutOfRangeReturnsNil() {
        let source = textClip(id: "src", start: 5, dur: 5)
        let renderer = Renderer(project: project(clips: [source]), assets: RenderAssets())
        let before = textClip(id: "tgt", start: 2, dur: 3)    // 出典の開始より前
        XCTAssertNil(PhysicsCapture.obstacle(source: source, target: before, renderer: renderer))
        let after = textClip(id: "tgt", start: 20, dur: 3)    // 出典の終了より後
        XCTAssertNil(PhysicsCapture.obstacle(source: source, target: after, renderer: renderer))
    }

    func testCaptureAudioSourceReturnsNil() {
        var source = textClip(id: "src", start: 0, dur: 10)
        source.type = .audio
        let target = textClip(id: "tgt", start: 2, dur: 5)
        let renderer = Renderer(project: project(clips: [source, target]), assets: RenderAssets())
        XCTAssertNil(PhysicsCapture.obstacle(source: source, target: target, renderer: renderer))
    }

    func testMakePhysicsUsesTargetStartPose() throws {
        let target = textClip(id: "tgt", start: 3, dur: 5, x: 0.5, y: 0.25)
        let renderer = Renderer(project: project(clips: [target]), assets: RenderAssets())
        let obstacle = PhysicsObstacle(centerX: 1, centerY: 2, width: 30, height: 40, sourceClipId: "src")
        let physics = try XCTUnwrap(PhysicsCapture.makePhysics(for: target, renderer: renderer, obstacles: [obstacle]))
        XCTAssertEqual(physics.startCenterX, 200, accuracy: 1e-9)
        XCTAssertEqual(physics.startCenterY, 50, accuracy: 1e-9)
        XCTAssertEqual(physics.canvasWidth, 400, accuracy: 1e-9)
        XCTAssertEqual(physics.canvasHeight, 200, accuracy: 1e-9)
        XCTAssertEqual(physics.gravityY, 2.78 * 200, accuracy: 1e-9)
        XCTAssertEqual(physics.obstacles, [obstacle])
    }

    func testObstacleSourceIdSurvivesRoundTrip() throws {
        let physics = ClipPhysics(obstacles: [
            PhysicsObstacle(centerX: 10, centerY: 20, width: 30, height: 40, sourceClipId: "src-1"),
        ])
        let data = try JSONEncoder().encode(physics)
        let back = try JSONDecoder().decode(ClipPhysics.self, from: data)
        XCTAssertEqual(back.obstacles.first?.sourceClipId, "src-1")
    }

    private func shapeClip(id: String, start: Double, dur: Double, w: Double = 0.3, h: Double = 0.3) -> Clip {
        var c = Clip()
        c.id = id; c.type = .shape; c.start = start; c.duration = dur
        c.w = w; c.h = h
        c.figure = Figure(kind: "rect", fill: "#ffffff")
        return c
    }

    func testObjectSizeForShape() throws {
        let shape = shapeClip(id: "sh", start: 1, dur: 10)
        let renderer = Renderer(project: project(clips: [shape]), assets: RenderAssets())
        let size = try XCTUnwrap(renderer.objectSize(of: shape, at: 2))
        XCTAssertEqual(Double(size.width), 120, accuracy: 1e-9)   // 0.3 × 400
        XCTAssertEqual(Double(size.height), 60, accuracy: 1e-9)   // 0.3 × 200
    }

    func testObjectSizeForShapeEvaluatesKeysAtLocalTime() throws {
        var shape = shapeClip(id: "sh", start: 1, dur: 10)
        shape.keyframes = ["w": [Keyframe(t: 0, v: 0.2), Keyframe(t: 4, v: 0.6)]]
        let renderer = Renderer(project: project(clips: [shape]), assets: RenderAssets())
        // プロジェクト時刻 3 = ローカル時刻 2 → w の補間値 0.4 → 0.4 × 400
        let size = try XCTUnwrap(renderer.objectSize(of: shape, at: 3))
        XCTAssertEqual(Double(size.width), 160, accuracy: 1e-9)
    }

    func testObjectSizeForShapeZeroIsNil() {
        let shape = shapeClip(id: "sh", start: 0, dur: 10, w: 0)
        let renderer = Renderer(project: project(clips: [shape]), assets: RenderAssets())
        XCTAssertNil(renderer.objectSize(of: shape, at: 1))
    }

    func testCaptureShapeObstacle() throws {
        let source = shapeClip(id: "sh", start: 0, dur: 10)
        let target = textClip(id: "tgt", start: 2, dur: 5)
        let renderer = Renderer(project: project(clips: [source, target]), assets: RenderAssets())
        let ob = try XCTUnwrap(PhysicsCapture.obstacle(source: source, target: target, renderer: renderer))
        XCTAssertEqual(ob.width, 120, accuracy: 1e-9)
        XCTAssertEqual(ob.height, 60, accuracy: 1e-9)
    }

    func testMakePhysicsForShapeTarget() throws {
        let shape = shapeClip(id: "sh", start: 0, dur: 10)
        let renderer = Renderer(project: project(clips: [shape]), assets: RenderAssets())
        let p = try XCTUnwrap(PhysicsCapture.makePhysics(for: shape, renderer: renderer))
        XCTAssertEqual(p.startWidth, 120, accuracy: 1e-9)
        XCTAssertEqual(p.startHeight, 60, accuracy: 1e-9)
    }
}
