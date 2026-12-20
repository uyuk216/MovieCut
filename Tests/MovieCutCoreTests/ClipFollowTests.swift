import Foundation
import XCTest
@testable import MovieCutCore

/// クリップ追従。親の動きの焼き込み・再適用・解除・保存・分割を確かめる。
final class ClipFollowTests: XCTestCase {
    private func image(
        _ id: String,
        start: Double = 0,
        duration: Double = 4,
        x: Double = 0.25,
        y: Double = 0.4
    ) -> Clip {
        var c = Clip()
        c.id = id
        c.type = .image
        c.start = start
        c.duration = duration
        c.x = x
        c.y = y
        c.scale = 1
        c.rotation = 0
        return c
    }

    private func follow(
        _ child: Clip,
        _ parent: Clip,
        scale: Bool = false,
        rotation: Bool = false
    ) -> ClipFollow {
        ClipFollowMath.makeFollow(
            follower: child,
            source: parent,
            followScale: scale,
            followRotation: rotation
        )
    }

    private func project(_ clips: [Clip]) -> Project {
        var p = Project()
        var track = Track()
        track.clips = clips
        p.tracks = [track]
        return p
    }

    // 親が止まっていれば、子も元の位置・大きさ・回転のまま。
    func testStillSource() throws {
        let parent = image("parent", x: 0.8, y: 0.7)
        var child = image("child")
        child.scale = 1.5
        child.rotation = 15

        let f = follow(child, parent, scale: true, rotation: true)
        let keys = try XCTUnwrap(
            ClipFollowMath.bake(follower: child, source: parent, follow: f)
        )

        XCTAssertEqual(keys["x"]?.map(\.t), [0, 4])
        XCTAssertEqual(keys["x"]?.map(\.v), [0.25, 0.25])
        XCTAssertEqual(keys["y"]?.map(\.v), [0.4, 0.4])
        XCTAssertEqual(keys["scale"]?.map(\.v), [1.5, 1.5])
        XCTAssertEqual(keys["rotation"]?.map(\.v), [15, 15])

        for frames in keys.values {
            XCTAssertTrue(frames.allSatisfy { $0.ease == .linear })
        }
    }

    // 親の頭から1秒・3秒のキーは、子の頭から2秒・4秒に来る。
    func testPositionAndLocalTimes() throws {
        var parent = image("parent", start: 3, duration: 5)
        parent.keyframes["x"] = [
            Keyframe(t: 1, v: 0.2),
            Keyframe(t: 3, v: 0.6)
        ]
        let child = image("child", start: 2, duration: 6)
        let f = follow(child, parent)

        XCTAssertEqual(
            ClipFollowMath.sampleTimes(follower: child, source: parent, follow: f),
            [0, 2, 4, 6]
        )

        let keys = try XCTUnwrap(
            ClipFollowMath.bake(follower: child, source: parent, follow: f)
        )
        XCTAssertEqual(keys["x"]?.map(\.t), [0, 2, 4, 6])
        XCTAssertEqual(keys["x"]?.map(\.v), [0.25, 0.25, 0.65, 0.65])
        XCTAssertEqual(keys["y"]?.map(\.v), [0.4, 0.4, 0.4, 0.4])
        XCTAssertNil(keys["scale"])
        XCTAssertNil(keys["rotation"])
    }

    // 大きさは親の倍率を掛ける。基準が0のときは子の大きさを保つ。
    func testScaleAndZeroBase() throws {
        var parent = image("parent")
        parent.keyframes["scale"] = [
            Keyframe(t: 0, v: 1),
            Keyframe(t: 4, v: 2)
        ]
        var child = image("child")
        child.scale = 1.5

        let f = follow(child, parent, scale: true)
        let keys = try XCTUnwrap(
            ClipFollowMath.bake(follower: child, source: parent, follow: f)
        )
        XCTAssertEqual(keys["scale"]?.map(\.v), [1.5, 3])

        var zero = ClipFollow(
            sourceClipId: parent.id,
            followScale: true,
            baseX: 0.25,
            baseY: 0.4,
            baseScale: 1.5,
            baseRotation: 0,
            sourceBaseX: 0.25,
            sourceBaseY: 0.4,
            sourceBaseScale: 0,
            sourceBaseRotation: 0
        )
        let unchanged = try XCTUnwrap(
            ClipFollowMath.bake(follower: child, source: parent, follow: zero)
        )
        XCTAssertEqual(unchanged["scale"]?.map(\.v), [1.5, 1.5])

        zero.sourceBaseScale = .infinity
        XCTAssertFalse(zero.hasValid)
        let nonFinite = try XCTUnwrap(
            ClipFollowMath.bake(follower: child, source: parent, follow: zero)
        )
        XCTAssertEqual(nonFinite["scale"]?.map(\.v), [1.5, 1.5])
    }

    // 回転は親の角度の差を足す。
    func testRotation() throws {
        var parent = image("parent")
        parent.keyframes["rotation"] = [
            Keyframe(t: 0, v: 0),
            Keyframe(t: 4, v: 90)
        ]
        var child = image("child")
        child.rotation = 15

        let f = follow(child, parent, rotation: true)
        let keys = try XCTUnwrap(
            ClipFollowMath.bake(follower: child, source: parent, follow: f)
        )
        XCTAssertEqual(keys["rotation"]?.map(\.v), [15, 105])
        XCTAssertNil(keys["scale"])
    }

    // 親より早く始まり、親より遅く終わる子。区間外では親の端を使う。
    func testBeforeAndAfterSource() throws {
        var parent = image("parent", start: 2, duration: 2)
        parent.keyframes["x"] = [
            Keyframe(t: 0, v: 0.2),
            Keyframe(t: 2, v: 0.8)
        ]
        let child = image("child", start: 0, duration: 6)
        let f = follow(child, parent)

        XCTAssertEqual(f.sourceBaseX, 0.2, accuracy: 1e-9)

        let keys = try XCTUnwrap(
            ClipFollowMath.bake(follower: child, source: parent, follow: f)
        )
        XCTAssertEqual(keys["x"]?.map(\.t), [0, 2, 4, 6])
        XCTAssertEqual(keys["x"]?.map(\.v), [0.25, 0.25, 0.85, 0.85])
    }

    // 子の頭が親の途中なら、その時点の補間値を基準にする。
    func testSourceBaseInMiddle() throws {
        var parent = image("parent", start: 1, duration: 4)
        parent.keyframes["x"] = [
            Keyframe(t: 0, v: 0.2),
            Keyframe(t: 4, v: 0.6)
        ]
        var child = image("child", start: 3, duration: 2)
        child.keyframes["x"] = [
            Keyframe(t: 0, v: 0.35),
            Keyframe(t: 2, v: 0.9)
        ]

        let f = follow(child, parent)
        XCTAssertEqual(f.baseX, 0.35, accuracy: 1e-9)
        XCTAssertEqual(f.sourceBaseX, 0.4, accuracy: 1e-9)

        let keys = try XCTUnwrap(
            ClipFollowMath.bake(follower: child, source: parent, follow: f)
        )
        XCTAssertEqual(keys["x"]?.map(\.v), [0.35, 0.55])
    }

    // 自分自身・音声・ぼかしは追従の対象にしない。
    func testInvalidFollowerAndSource() {
        let parent = image("parent")
        var child = image("child")

        let selfFollow = follow(child, child)
        let same = child
        XCTAssertNil(
            ClipFollowMath.bake(follower: child, source: same, follow: selfFollow)
        )
        XCTAssertFalse(
            ClipFollowMath.apply(follow: selfFollow, source: same, to: &child)
        )
        XCTAssertEqual(child, same)

        for type: ClipType in [.audio, .blur] {
            var invalid = child
            invalid.type = type
            let before = invalid
            let f = follow(invalid, parent)
            XCTAssertFalse(ClipFollowMath.canFollow(invalid))
            XCTAssertNil(
                ClipFollowMath.bake(follower: invalid, source: parent, follow: f)
            )
            XCTAssertFalse(
                ClipFollowMath.apply(follow: f, source: parent, to: &invalid)
            )
            XCTAssertEqual(invalid, before)

            let invalidSource = follow(parent, invalid)
            XCTAssertNil(
                ClipFollowMath.bake(
                    follower: parent,
                    source: invalid,
                    follow: invalidSource
                )
            )
        }
    }

    // 保存した基準で何度焼き直しても、移動量が重ならない。
    func testReapply() throws {
        var parent = image("parent")
        parent.keyframes["x"] = [
            Keyframe(t: 0, v: 0.2),
            Keyframe(t: 4, v: 0.5)
        ]
        var child = image("child")
        let f = follow(child, parent)

        XCTAssertTrue(ClipFollowMath.apply(follow: f, source: parent, to: &child))
        let first = child
        XCTAssertEqual(child.keyframes["x"]?.map(\.v), [0.25, 0.55])

        let saved = try XCTUnwrap(child.follow)
        XCTAssertFalse(
            ClipFollowMath.apply(follow: saved, source: parent, to: &child)
        )
        XCTAssertEqual(child, first)

        parent.keyframes["x"] = [
            Keyframe(t: 0, v: 0.2),
            Keyframe(t: 4, v: 0.8)
        ]
        XCTAssertTrue(
            ClipFollowMath.apply(follow: saved, source: parent, to: &child)
        )
        XCTAssertEqual(child.keyframes["x"]?.map(\.v), [0.25, 0.85])
        XCTAssertEqual(child.follow, f)
    }

    // 追従を消すと、頭の見た目が設定値に戻る。ほかの項目は残す。
    func testClearFollow() {
        var parent = image("parent")
        parent.keyframes["x"] = [
            Keyframe(t: 0, v: 0.2),
            Keyframe(t: 4, v: 0.6)
        ]
        var child = image("child")
        child.keyframes["x"] = [Keyframe(t: 0, v: 0.35)]
        let opacity = [Keyframe(t: 0, v: 0.6), Keyframe(t: 4, v: 1)]
        child.keyframes["opacity"] = opacity

        let f = follow(child, parent)
        XCTAssertTrue(ClipFollowMath.apply(follow: f, source: parent, to: &child))
        XCTAssertTrue(ClipFollowMath.clearFollow(from: &child))

        XCTAssertNil(child.follow)
        XCTAssertNil(child.keyframes["x"])
        XCTAssertNil(child.keyframes["y"])
        XCTAssertEqual(child.staticValue(of: "x"), 0.35, accuracy: 1e-6)
        XCTAssertEqual(child.staticValue(of: "y"), 0.4, accuracy: 1e-6)
        XCTAssertEqual(child.keyframes["opacity"], opacity)
        XCTAssertFalse(ClipFollowMath.clearFollow(from: &child))
    }

    // 頭以外で解除したときも、その時刻の見た目を保つ。
    func testClearAtInterpolatedTime() {
        var parent = image("parent")
        parent.keyframes["x"] = [
            Keyframe(t: 0, v: 0.2),
            Keyframe(t: 4, v: 0.6)
        ]
        var child = image("child")
        let f = follow(child, parent)
        XCTAssertTrue(ClipFollowMath.apply(follow: f, source: parent, to: &child))
        XCTAssertTrue(ClipFollowMath.clearFollow(from: &child, at: 2))
        XCTAssertEqual(child.staticValue(of: "x"), 0.45, accuracy: 1e-6)
    }

    // 手書きで経路モードと共存したまま解除すると、固定値は経路評価
    // (見た目)基準になり、経路モードも一緒に解除される(ラウンド8・推奨案 A)。
    func testClearFollowReleasesPathModeAndFreezesPathPosition() {
        var parent = image("parent")
        parent.keyframes["x"] = [
            Keyframe(t: 0, v: 0.2),
            Keyframe(t: 4, v: 0.6)
        ]
        var child = image("child")
        let f = follow(child, parent)
        XCTAssertTrue(ClipFollowMath.apply(follow: f, source: parent, to: &child))

        // 手書きプロジェクトだけに起きる共存状態を再現する。
        child.positionPath = "spline"
        child.keyframes["x"] = [
            Keyframe(t: 0, v: 0.1),
            Keyframe(t: 2, v: 0.9),
            Keyframe(t: 4, v: 0.15)
        ]
        child.keyframes["y"] = [
            Keyframe(t: 0, v: 0.9),
            Keyframe(t: 2, v: 0.85),
            Keyframe(t: 4, v: 0.1)
        ]

        // 解除前の見た目(経路評価)。軸別補間とは一致しない fixture。
        let look = Animation.position(in: child, at: 1)
        let axisX = Animation.interpolate(child.keyframes["x"]!, at: 1)!
        let axisY = Animation.interpolate(child.keyframes["y"]!, at: 1)!
        XCTAssertGreaterThan(hypot(look.x - axisX, look.y - axisY), 0.01)

        XCTAssertTrue(ClipFollowMath.clearFollow(from: &child, at: 1))
        XCTAssertNil(child.follow)
        XCTAssertNil(child.positionPath, "キーを消す解除では経路モードも解除する")
        XCTAssertNil(child.keyframes["x"])
        XCTAssertNil(child.keyframes["y"])
        XCTAssertEqual(child.staticValue(of: "x"), look.x, accuracy: 1e-9)
        XCTAssertEqual(child.staticValue(of: "y"), look.y, accuracy: 1e-9)
    }

    // 位置キーが無い状態で解除しても、経路モードは落とさない
    // (実際に消した位置キーが無い解除で、モードだけ落とさない)。
    func testClearFollowWithoutPositionKeysKeepsPathMode() {
        var parent = image("parent")
        parent.keyframes["scale"] = [
            Keyframe(t: 0, v: 1),
            Keyframe(t: 4, v: 2)
        ]
        var child = image("child")
        let f = follow(child, parent, scale: true)
        XCTAssertTrue(ClipFollowMath.apply(follow: f, source: parent, to: &child))

        // 利用者が焼き込み位置キーを消し、経路モードだけ付けた状態。
        child.keyframes["x"] = nil
        child.keyframes["y"] = nil
        child.positionPath = "spline"

        XCTAssertTrue(ClipFollowMath.clearFollow(from: &child))
        XCTAssertNil(child.follow)
        XCTAssertEqual(child.positionPath, "spline")
        XCTAssertNil(child.keyframes["scale"])
    }

    // 大きさだけ追従を外した場合、回転と位置の追従は残す。
    func testChangingOptions() throws {
        var parent = image("parent")
        parent.keyframes["scale"] = [
            Keyframe(t: 0, v: 1),
            Keyframe(t: 4, v: 2)
        ]
        parent.keyframes["rotation"] = [
            Keyframe(t: 0, v: 0),
            Keyframe(t: 4, v: 90)
        ]
        var child = image("child")
        child.scale = 1.5

        let f = follow(child, parent, scale: true, rotation: true)
        XCTAssertTrue(ClipFollowMath.apply(follow: f, source: parent, to: &child))
        XCTAssertEqual(child.keyframes["scale"]?.map(\.v), [1.5, 3])

        var updated = try XCTUnwrap(child.follow)
        updated.followScale = false
        XCTAssertTrue(
            ClipFollowMath.apply(follow: updated, source: parent, to: &child)
        )
        XCTAssertNil(child.keyframes["scale"])
        XCTAssertEqual(child.staticValue(of: "scale"), 1.5, accuracy: 1e-6)
        XCTAssertEqual(child.keyframes["rotation"]?.map(\.v), [0, 90])
        XCTAssertEqual(child.follow?.baseScale, 1.5)
        XCTAssertNotNil(child.keyframes["x"])
        XCTAssertNotNil(child.keyframes["y"])
    }

    // プロジェクトに保存して読み直しても、追従先と基準値・焼き込みが残る。
    func testProjectRoundTrip() throws {
        let parent = image("parent")
        var child = image("child")
        let f = follow(child, parent, scale: true)
        XCTAssertTrue(ClipFollowMath.apply(follow: f, source: parent, to: &child))

        let p = project([parent, child])
        let data = try p.encoded()
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(json.contains("\"follow\""))
        XCTAssertTrue(json.contains("\"followScale\""))
        XCTAssertFalse(json.contains("\"followRotation\""))

        let back = try Project.decode(from: data)
        let restored = try XCTUnwrap(back.allClips.first { $0.id == child.id })
        XCTAssertEqual(restored.follow, f)
        XCTAssertEqual(restored.keyframes, child.keyframes)

        let plain = project([parent])
        let plainJSON = String(decoding: try plain.encoded(), as: UTF8.self)
        XCTAssertFalse(plainJSON.contains("\"follow\""))
    }

    // 省略した項目は既定値。追従先のない情報は Clip に取り込まない。
    func testDecodeDefaultsAndInvalidFollow() throws {
        let data = Data(#"{"sourceClipId":"parent"}"#.utf8)
        let minimal = try JSONDecoder().decode(ClipFollow.self, from: data)
        XCTAssertTrue(minimal.hasValid)
        XCTAssertFalse(minimal.followScale)
        XCTAssertFalse(minimal.followRotation)
        XCTAssertEqual(minimal.baseX, 0)
        XCTAssertEqual(minimal.baseY, 0)
        XCTAssertEqual(minimal.baseScale, 1)
        XCTAssertEqual(minimal.baseRotation, 0)
        XCTAssertEqual(minimal.sourceBaseX, 0)
        XCTAssertEqual(minimal.sourceBaseY, 0)
        XCTAssertEqual(minimal.sourceBaseScale, 1)
        XCTAssertEqual(minimal.sourceBaseRotation, 0)

        let encoded = try JSONEncoder().encode(minimal)
        let json = String(decoding: encoded, as: UTF8.self)
        XCTAssertFalse(json.contains("\"followScale\""))
        XCTAssertFalse(json.contains("\"followRotation\""))
        XCTAssertTrue(json.contains("\"baseScale\""))
        XCTAssertTrue(json.contains("\"sourceBaseRotation\""))

        let child = image("child")
        let original = try JSONEncoder().encode(child)
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: original) as? [String: Any]
        )
        object["follow"] = ["sourceClipId": ""]
        let invalid = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(Clip.self, from: invalid)
        XCTAssertNil(decoded.follow)
    }

    // 時刻が重なる項目は1点にまとめ、焼き込みは小数6桁にそろえる。
    func testSampleTimesAndRounding() throws {
        var parent = image("parent")
        parent.keyframes["x"] = [
            Keyframe(t: 0, v: 0.2),
            Keyframe(t: 1.12345671, v: 0.3),
            Keyframe(t: 4, v: 0.6)
        ]
        parent.keyframes["y"] = [
            Keyframe(t: 1.1234567101, v: 0.4)
        ]
        parent.keyframes["scale"] = [Keyframe(t: 2, v: 2)]

        let child = image("child")
        let f = follow(child, parent)
        let times = ClipFollowMath.sampleTimes(
            follower: child, source: parent, follow: f
        )
        XCTAssertEqual(times.count, 3)
        XCTAssertEqual(times.first, 0)
        XCTAssertEqual(times.last, 4)
        XCTAssertFalse(times.contains(2))

        let keys = try XCTUnwrap(
            ClipFollowMath.bake(follower: child, source: parent, follow: f)
        )
        XCTAssertEqual(keys["x"]?.map(\.t), [0, 1.123457, 4])
        XCTAssertEqual(keys["y"]?.map(\.t), [0, 1.123457, 4])
    }

    // 分割はプロジェクト時刻で指定。右は再適用の情報だけを外す。
    func testSplit() throws {
        var parent = image("parent", start: 3, duration: 4)
        parent.keyframes["x"] = [
            Keyframe(t: 0, v: 0.2),
            Keyframe(t: 1, v: 0.3),
            Keyframe(t: 3, v: 0.5),
            Keyframe(t: 4, v: 0.6)
        ]
        var child = image("child", start: 3, duration: 4)
        let f = follow(child, parent)
        XCTAssertTrue(ClipFollowMath.apply(follow: f, source: parent, to: &child))

        let parts = try XCTUnwrap(ClipEditing.split(child, at: 5))
        XCTAssertEqual(parts.left.follow, f)
        XCTAssertNil(parts.right.follow)

        let left = try XCTUnwrap(parts.left.keyframes["x"])
        let right = try XCTUnwrap(parts.right.keyframes["x"])
        XCTAssertFalse(left.isEmpty)
        XCTAssertFalse(right.isEmpty)
        XCTAssertTrue(left.contains { abs($0.t - 1) < 1e-6 })
        XCTAssertTrue(right.contains { abs($0.t - 1) < 1e-6 })

        XCTAssertEqual(
            Animation.value(of: "x", in: parts.left, at: 2),
            Animation.value(of: "x", in: parts.right, at: 0),
            accuracy: 1e-6
        )
        XCTAssertEqual(
            Animation.value(of: "x", in: parts.right, at: 2),
            0.65,
            accuracy: 1e-6
        )
    }
    // 親の easeIn を焼き込んだ子が、区間の中間でも親の動きに追従する。
    func testBakePreservesEaseInAtMidpoint() {
        var parent = image("parent", start: 0, duration: 2, x: 0)
        parent.keyframes["x"] = [
            Keyframe(t: 0, v: 0, ease: .easeIn),
            Keyframe(t: 2, v: 1)
        ]
        var child = image("child", start: 0, duration: 2, x: 0)
        let f = follow(child, parent)

        XCTAssertTrue(
            ClipFollowMath.apply(follow: f, source: parent, to: &child)
        )

        let parentX = Animation.value(of: "x", in: parent, at: 1)
        let childX = Animation.value(of: "x", in: child, at: 1)

        XCTAssertEqual(childX, parentX, accuracy: 0.02)

        // 両端2点と10等分の内側9点。
        XCTAssertEqual(child.keyframes["x"]?.count, 11)
    }

    // 親の hold を焼き込んだ子が、ジャンプ直前まで元の値を保つ。
    func testBakePreservesHoldBeforeJump() {
        var parent = image("parent", start: 0, duration: 2, x: 0)
        parent.keyframes["x"] = [
            Keyframe(t: 0, v: 0, ease: .hold),
            Keyframe(t: 2, v: 1)
        ]
        var child = image("child", start: 0, duration: 2, x: 0)
        let f = follow(child, parent)

        XCTAssertTrue(
            ClipFollowMath.apply(follow: f, source: parent, to: &child)
        )

        XCTAssertEqual(
            Animation.value(of: "x", in: child, at: 1.999),
            0,
            accuracy: 1e-6
        )
        XCTAssertEqual(
            Animation.value(of: "x", in: child, at: 2),
            1,
            accuracy: 1e-6
        )
    }

    // 大きさ追従を後からオンにしても、オフの間に編集した子の大きさを保つ。
    func testEnableFollowScalePreservesEditedScale() throws {
        var parent = image("parent", start: 1, duration: 4)
        var child = image("child", start: 2, duration: 2)
        var f = follow(child, parent, scale: false, rotation: false)

        XCTAssertTrue(
            ClipFollowMath.apply(follow: f, source: parent, to: &child)
        )

        // 追従オフの間に子の大きさと親のアニメーションを編集する。
        child.scale = 2.0
        parent.keyframes["scale"] = [
            Keyframe(t: 0, v: 1),
            Keyframe(t: 2, v: 3)
        ]

        // 初回適用時の古い基準値を保持したままオンにする。
        XCTAssertEqual(f.baseScale, 1)
        XCTAssertEqual(f.sourceBaseScale, 1)
        f.followScale = true

        XCTAssertTrue(
            ClipFollowMath.apply(follow: f, source: parent, to: &child)
        )

        // 子の頭は親ローカル時刻1秒に対応する。
        XCTAssertEqual(
            Animation.value(of: "scale", in: child, at: 0),
            2.0,
            accuracy: 1e-6
        )

        let saved = try XCTUnwrap(child.follow)
        XCTAssertTrue(saved.followScale)
        XCTAssertEqual(saved.baseScale, 2.0, accuracy: 1e-6)
        XCTAssertEqual(saved.sourceBaseScale, 2.0, accuracy: 1e-6)

        // 取り直した基準から親の大きさの比が反映される。
        XCTAssertEqual(
            Animation.value(of: "scale", in: child, at: 1),
            3.0,
            accuracy: 1e-6
        )

        XCTAssertEqual(saved.baseX, f.baseX)
        XCTAssertEqual(saved.baseY, f.baseY)
        XCTAssertEqual(saved.sourceBaseX, f.sourceBaseX)
        XCTAssertEqual(saved.sourceBaseY, f.sourceBaseY)
        XCTAssertEqual(saved.baseRotation, f.baseRotation)
        XCTAssertEqual(saved.sourceBaseRotation, f.sourceBaseRotation)
    }

    // 回転追従を後からオンにしても、オフの間に編集した子の回転を保つ。
    func testEnableFollowRotationPreservesEditedRotation() throws {
        var parent = image("parent", start: 1, duration: 4)
        var child = image("child", start: 2, duration: 2)
        var f = follow(child, parent, scale: false, rotation: false)

        XCTAssertTrue(
            ClipFollowMath.apply(follow: f, source: parent, to: &child)
        )

        // 追従オフの間に子の回転と親のアニメーションを編集する。
        child.rotation = 30
        parent.keyframes["rotation"] = [
            Keyframe(t: 0, v: 0),
            Keyframe(t: 2, v: 90)
        ]

        // 初回適用時の古い基準値を保持したままオンにする。
        XCTAssertEqual(f.baseRotation, 0)
        XCTAssertEqual(f.sourceBaseRotation, 0)
        f.followRotation = true

        XCTAssertTrue(
            ClipFollowMath.apply(follow: f, source: parent, to: &child)
        )

        // 子の頭は親ローカル時刻1秒に対応する。
        XCTAssertEqual(
            Animation.value(of: "rotation", in: child, at: 0),
            30,
            accuracy: 1e-6
        )

        let saved = try XCTUnwrap(child.follow)
        XCTAssertTrue(saved.followRotation)
        XCTAssertEqual(saved.baseRotation, 30, accuracy: 1e-6)
        XCTAssertEqual(saved.sourceBaseRotation, 45, accuracy: 1e-6)

        // 取り直した基準から親の回転差が反映される。
        XCTAssertEqual(
            Animation.value(of: "rotation", in: child, at: 1),
            75,
            accuracy: 1e-6
        )

        XCTAssertEqual(saved.baseX, f.baseX)
        XCTAssertEqual(saved.baseY, f.baseY)
        XCTAssertEqual(saved.sourceBaseX, f.sourceBaseX)
        XCTAssertEqual(saved.sourceBaseY, f.sourceBaseY)
        XCTAssertEqual(saved.baseScale, f.baseScale)
        XCTAssertEqual(saved.sourceBaseScale, f.sourceBaseScale)
    }
}
