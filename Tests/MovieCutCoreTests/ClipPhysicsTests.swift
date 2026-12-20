import XCTest
import Foundation
@testable import MovieCutCore

final class ClipPhysicsTests: XCTestCase {
    private func physics() -> ClipPhysics {
        ClipPhysics(
            gravityX: 0, gravityY: 3000, restitution: 0.6, friction: 0.25,
            initialVelocityX: 0, initialVelocityY: 0,
            boundsFloor: true, boundsLeft: true, boundsRight: true, boundsCeiling: false,
            obstacles: [], startCenterX: 960, startCenterY: 200,
            startWidth: 100, startHeight: 100, canvasWidth: 1920, canvasHeight: 1080,
            sampleInterval: 1.0 / 30
        )
    }

    private func imageClip() -> Clip {
        var clip = Clip()
        clip.type = .image
        clip.start = 5
        clip.duration = 4
        clip.x = 0.5
        clip.y = 200.0 / 1080
        return clip
    }

    private func defaultPositionClip() -> Clip {
        var clip = imageClip()
        clip.x = nil
        clip.y = nil
        return clip
    }

    private func animatedClip() -> Clip {
        var clip = imageClip()
        clip.x = 0.3
        clip.y = 0.7
        clip.keyframes["x"] = [Keyframe(t: 0, v: 0.1), Keyframe(t: 2, v: 0.8)]
        clip.keyframes["y"] = [Keyframe(t: 0, v: 0.9), Keyframe(t: 3, v: 0.2)]
        clip.positionPath = "spline"
        return clip
    }

    private func assertRestored(_ clip: Clip, to original: Clip,
                                file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(clip.keyframes, original.keyframes, file: file, line: line)
        XCTAssertEqual(clip.x, original.x, file: file, line: line)
        XCTAssertEqual(clip.y, original.y, file: file, line: line)
        XCTAssertEqual(clip.positionPath, original.positionPath, file: file, line: line)
        XCTAssertNil(clip.physics, file: file, line: line)
    }

    private func assertAtRest(_ samples: [PhysicsSample], x: Double, y: Double,
                              file: StaticString = #filePath, line: UInt = #line) {
        // 最後の約半秒にわたり、接触位置に固定されていることを確認する。
        let count = 16
        XCTAssertGreaterThanOrEqual(samples.count, count, file: file, line: line)
        for s in samples.suffix(count) {
            XCTAssertEqual(s.centerX, x, file: file, line: line)
            XCTAssertEqual(s.centerY, y, file: file, line: line)
        }
    }

    func testFreeFall() {
        var p = physics()
        p.boundsFloor = false
        p.boundsLeft = false
        p.boundsRight = false
        let samples = Physics2D.simulate(p, duration: 1)
        XCTAssertEqual(samples.last?.t, 1)
        for s in samples {
            let expected = p.startCenterY + 0.5 * p.gravityY * s.t * s.t
            // 半陰的オイラーの等刻み誤差は g*t*Δt/2。端数処理も見込み Δt = 1/240 秒でその倍まで許す。
            XCTAssertEqual(s.centerY, expected, accuracy: p.gravityY * s.t / 240)
            XCTAssertEqual(s.centerX, p.startCenterX)
        }
    }

    func testFloorBounceAndRest() throws {
        var p = physics()
        p.boundsLeft = false
        p.boundsRight = false
        let samples = Physics2D.simulate(p, duration: 6)
        let floorY = p.canvasHeight - p.startHeight / 2
        let drop = floorY - p.startCenterY
        let impact = sqrt(2 * drop / p.gravityY)
        let ascent = p.restitution * impact
        // 初回の衝突から次の着地までの中央付近で、最も高い点を拾う。
        let flight = samples.filter { abs($0.t - (impact + ascent)) <= ascent / 2 }
        let apex = try XCTUnwrap(flight.map(\.centerY).min())
        // 衝突時刻と上昇積分に各1刻み分の移動、頂点の観測に半サンプル分の自由落下を見込む。
        let speed = p.gravityY * impact
        let error = 2 * speed * Physics2D.substep + p.gravityY * pow(p.sampleInterval, 2) / 8
        XCTAssertEqual((floorY - apex) / drop, p.restitution * p.restitution, accuracy: error / drop)
        XCTAssertTrue(samples.contains { $0.t < impact + p.sampleInterval && $0.centerY > apex })
        XCTAssertTrue(samples.allSatisfy { $0.centerY <= floorY })
        assertAtRest(samples, x: p.startCenterX, y: floorY)
    }

    func testRightWallReversesMotion() throws {
        var p = physics()
        p.gravityY = 0
        p.boundsFloor = false
        p.initialVelocityX = 800
        let wall = p.canvasWidth - p.startWidth / 2
        let hit = (wall - p.startCenterX) / p.initialVelocityX
        let samples = Physics2D.simulate(p, duration: 2)
        let before = try XCTUnwrap(samples.last { $0.t < hit })
        let after = try XCTUnwrap(samples.first { $0.t > hit })
        let end = try XCTUnwrap(samples.last)
        // 衝突直前の標本は壁から最大でも1サンプル分の移動距離にある。
        XCTAssertEqual(before.centerX, wall, accuracy: p.initialVelocityX * p.sampleInterval)
        XCTAssertGreaterThan(before.centerX, p.startCenterX)
        XCTAssertLessThan(end.centerX, after.centerX)
        XCTAssertTrue(samples.allSatisfy { $0.centerX <= wall })
    }

    func testLandingOnObstacle() {
        var p = physics()
        p.boundsFloor = false
        let block = PhysicsObstacle(centerX: 960, centerY: 800, width: 400, height: 40)
        p.obstacles = [block]
        let top = block.centerY - block.height / 2
        assertAtRest(Physics2D.simulate(p, duration: 6), x: p.startCenterX, y: top - p.startHeight / 2)
    }

    func testDeterminism() {
        let p = physics()
        let samples = Physics2D.simulate(p, duration: 4)
        XCTAssertFalse(samples.isEmpty)
        XCTAssertEqual(samples, Physics2D.simulate(p, duration: 4))
    }

    func testExtremeAndNonFiniteInputs() {
        var elastic = physics()
        elastic.restitution = 2
        XCTAssertEqual(elastic.normalized.restitution, 1)
        var upward = physics()
        upward.gravityY = -500
        XCTAssertEqual(upward.normalized.gravityY, upward.gravityY)
        var invalid = physics()
        invalid.gravityX = .nan
        invalid.initialVelocityY = .nan
        invalid.restitution = .nan
        for p in [elastic, upward, invalid] {
            // 天井なしの上向き加速でも、3秒間の変位はキャンバス高の3倍未満。
            let samples = Physics2D.simulate(p, duration: 3)
            XCTAssertEqual(samples.last?.t, 3)
            XCTAssertTrue(samples.allSatisfy {
                $0.t.isFinite && $0.centerX.isFinite && $0.centerY.isFinite &&
                abs($0.centerX) <= 3 * p.canvasWidth && abs($0.centerY) <= 3 * p.canvasHeight
            })
        }
    }

    func testFallBeyondCanvas() throws {
        var p = physics()
        p.boundsFloor = false
        let duration = 2.0
        let samples = Physics2D.simulate(p, duration: duration)
        XCTAssertEqual(samples.count, Int(duration / p.sampleInterval) + 1)
        let end = try XCTUnwrap(samples.last)
        XCTAssertGreaterThan(end.centerY - p.startHeight / 2, p.canvasHeight)
    }

    func testLongDurationSampleLimit() {
        let samples = Physics2D.simulate(physics(), duration: 3600)
        XCTAssertFalse(samples.isEmpty)
        XCTAssertEqual(Physics2D.maxSamples, 7200)
        XCTAssertLessThanOrEqual(samples.count, Physics2D.maxSamples)
    }

    func testApplyCreatesLinearPositionKeys() throws {
        var clip = imageClip()
        let p = physics()
        XCTAssertTrue(ClipPhysicsMath.apply(physics: p, to: &clip))
        XCTAssertNotNil(clip.physics)
        for (axis, expected) in [("x", p.startCenterX / p.canvasWidth), ("y", p.startCenterY / p.canvasHeight)] {
            let keys = try XCTUnwrap(clip.keyframes[axis])
            XCTAssertGreaterThan(keys.count, 1)
            let first = try XCTUnwrap(keys.first)
            XCTAssertEqual(first.t, 0)
            // 焼き込みは小数点以下6桁に丸めるため、最小単位の半分まで許す。
            XCTAssertEqual(first.v, expected, accuracy: 0.5e-6)
            XCTAssertTrue(keys.allSatisfy { $0.ease == .linear })
        }
    }

    func testClearRestoresOriginalPosition() {
        let original = animatedClip()
        var clip = original
        XCTAssertTrue(ClipPhysicsMath.apply(physics: physics(), to: &clip))
        XCTAssertTrue(ClipPhysicsMath.clearPhysics(from: &clip))
        assertRestored(clip, to: original)
        XCTAssertFalse(ClipPhysicsMath.clearPhysics(from: &clip))
        assertRestored(clip, to: original)
    }

    func testClearRestoresNilPosition() throws {
        var clip = defaultPositionClip()
        XCTAssertTrue(ClipPhysicsMath.apply(physics: physics(), to: &clip))
        XCTAssertNotNil(clip.physics)
        for axis in ["x", "y"] {
            let keys = try XCTUnwrap(clip.keyframes[axis])
            XCTAssertGreaterThan(keys.count, 1)
        }
        XCTAssertTrue(ClipPhysicsMath.clearPhysics(from: &clip))
        XCTAssertNil(clip.x)
        XCTAssertNil(clip.y)
    }

    func testClearRestoresNilPositionAfterReapplication() {
        var clip = defaultPositionClip()
        var p = physics()
        XCTAssertTrue(ClipPhysicsMath.apply(physics: p, to: &clip))
        p.restitution = 0.2
        XCTAssertTrue(ClipPhysicsMath.apply(physics: p, to: &clip))
        XCTAssertTrue(ClipPhysicsMath.clearPhysics(from: &clip))
        XCTAssertNil(clip.x)
        XCTAssertNil(clip.y)
    }

    func testClearRestoresNilPositionAfterProjectRoundTrip() throws {
        var clip = defaultPositionClip()
        XCTAssertTrue(ClipPhysicsMath.apply(physics: physics(), to: &clip))
        var project = Project()
        if project.tracks.isEmpty { project.tracks.append(.init()) }
        project.tracks[0].clips = [clip]
        let decoded = try Project.decode(from: project.encoded())
        var restored = try XCTUnwrap(decoded.tracks.first?.clips.first)
        XCTAssertNotNil(restored.physics)
        XCTAssertTrue(ClipPhysicsMath.clearPhysics(from: &restored))
        XCTAssertNil(restored.x)
        XCTAssertNil(restored.y)
    }

    func testClearDistinguishesEmptyAndMissingXKeyframes() {
        var empty = defaultPositionClip()
        empty.keyframes["x"] = []
        XCTAssertTrue(ClipPhysicsMath.apply(physics: physics(), to: &empty))
        XCTAssertTrue(ClipPhysicsMath.clearPhysics(from: &empty))
        XCTAssertEqual(empty.keyframes["x"], [])

        var missing = defaultPositionClip()
        missing.keyframes["x"] = nil
        XCTAssertTrue(ClipPhysicsMath.apply(physics: physics(), to: &missing))
        XCTAssertTrue(ClipPhysicsMath.clearPhysics(from: &missing))
        XCTAssertNil(missing.keyframes["x"])
    }

    func testIdenticalReapplicationIsNoOp() {
        var clip = imageClip()
        let p = physics()
        XCTAssertTrue(ClipPhysicsMath.apply(physics: p, to: &clip))
        let keys = clip.keyframes
        XCTAssertFalse(ClipPhysicsMath.apply(physics: p, to: &clip))
        XCTAssertEqual(clip.keyframes, keys)
    }

    func testChangedRestitutionPreservesOriginalBackup() {
        let original = animatedClip()
        var clip = original
        var p = physics()
        XCTAssertTrue(ClipPhysicsMath.apply(physics: p, to: &clip))
        let keys = clip.keyframes["y"]
        p.restitution = 0.2
        XCTAssertTrue(ClipPhysicsMath.apply(physics: p, to: &clip))
        XCTAssertNotEqual(clip.keyframes["y"], keys)
        XCTAssertTrue(ClipPhysicsMath.clearPhysics(from: &clip))
        assertRestored(clip, to: original)
    }

    func testProjectRoundTripAndOmittedPhysics() throws {
        var clip = animatedClip()
        let data = try JSONEncoder().encode(clip)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(json["physics"])

        XCTAssertTrue(ClipPhysicsMath.apply(physics: physics(), to: &clip))
        let saved = try XCTUnwrap(clip.physics)
        var project = Project()
        if project.tracks.isEmpty { project.tracks.append(.init()) }
        project.tracks[0].clips = [clip]
        let decoded = try Project.decode(from: project.encoded())
        let restored = try XCTUnwrap(decoded.tracks.first?.clips.first)
        XCTAssertEqual(restored.physics, saved)
    }

    func testOtioRoundTripPreservesPhysics() throws {
        var clip = Clip()
        clip.type = .video
        clip.src = "/m/a.mp4"
        clip.start = 0
        clip.duration = 4
        clip.x = 0.5
        clip.y = 200.0 / 1080
        XCTAssertTrue(ClipPhysicsMath.apply(physics: physics(), to: &clip))
        let saved = try XCTUnwrap(clip.physics)
        var project = Project()
        project.fps = 30
        var track = Track(name: "V")
        track.clips = [clip]
        project.tracks = [track]

        let out = OtioExporter.export(project: project)
        // キーフレームは OTIO では申告対象なので hasLoss は見ない。ここで見るのは physics が保持されること。
        let decoded = try OtioImporter.parse(data: out.data).project
        let restored = try XCTUnwrap(decoded.tracks.first?.clips.first)
        XCTAssertEqual(restored.physics, saved)
    }

    func testSplitRetainsPhysicsOnlyOnLeft() throws {
        var clip = imageClip()
        XCTAssertTrue(ClipPhysicsMath.apply(physics: physics(), to: &clip))
        let saved = try XCTUnwrap(clip.physics)
        let split = try XCTUnwrap(ClipEditing.split(clip, at: clip.start + clip.duration / 2))
        XCTAssertEqual(split.left.physics, saved)
        XCTAssertNil(split.right.physics)
        for axis in ["x", "y"] {
            let keys = try XCTUnwrap(split.right.keyframes[axis])
            XCTAssertFalse(keys.isEmpty)
        }
    }

    func testUnsupportedClipTypesRemainUnchanged() {
        var audio = imageClip()
        audio.type = .audio
        var blur = imageClip()
        blur.type = .blur
        for var clip in [audio, blur] {
            let before = clip
            XCTAssertFalse(ClipPhysicsMath.canApply(clip))
            XCTAssertFalse(ClipPhysicsMath.apply(physics: physics(), to: &clip))
            XCTAssertEqual(clip, before)
        }
    }
}
