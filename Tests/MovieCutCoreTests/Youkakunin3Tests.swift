import XCTest
@testable import MovieCutCore

/// 第5便 要確認2件の回帰テスト。
/// 1) ProxySources.collect: 同じシーンを複数箇所から参照したときの contexts と収集漏れ。
/// 2) OpticalFlowInterpolator.warp: 空・不正な Bitmap でも落ちず nil を返すこと。
final class Youkakunin3Tests: XCTestCase {
    private func clip(_ id: String, _ type: ClipType, src: String? = nil) -> Clip {
        var c = Clip(); c.id = id; c.type = type; c.src = src; c.start = 0; c.duration = 1
        return c
    }
    private func compound(_ id: String, _ kids: [Clip]) -> Clip {
        var c = clip(id, .compound)
        var t = Track(name: "inner"); t.clips = kids
        c.tracks = [t]
        return c
    }
    private func sceneClip(_ id: String, _ sid: String) -> Clip {
        var c = clip(id, .scene); c.sceneId = sid; return c
    }
    private func project(_ clips: [Clip], scenes: [SceneDefinition]) -> Project {
        var p = Project()
        var t = Track(name: "main"); t.clips = clips
        p.tracks = [t]
        p.scenes = scenes
        return p
    }
    private func scene(_ sid: String, _ clips: [Clip]) -> SceneDefinition {
        var s = SceneDefinition(); s.id = sid
        var t = Track(name: "t"); t.clips = clips
        s.tracks = [t]
        return s
    }

    /// 同じシーンがトップレベルと複合の中の両方から参照されても、contexts は辿った順に依らず同じになる。
    func testSceneReferencedFromTopAndCompoundContexts() {
        let sc = scene("S1", [clip("v", .video, src: "/m/in-scene.mp4"),
                              compound("ci", [clip("v2", .video, src: "/m/in-scene-comp.mp4")])])
        let deepFirst = project([compound("c1", [sceneClip("sA", "S1")]), sceneClip("sB", "S1")], scenes: [sc])
        let shallowFirst = project([sceneClip("sB", "S1"), compound("c1", [sceneClip("sA", "S1")])], scenes: [sc])
        for p in [deepFirst, shallowFirst] {
            let got = Dictionary(uniqueKeysWithValues: ProxySources.collect(in: p).map { ($0.path, $0.contexts) })
            XCTAssertEqual(got["/m/in-scene.mp4"], [.scene])
            XCTAssertEqual(got["/m/in-scene-comp.mp4"], [.scene, .compound])
        }
    }

    /// 深い複合の中の参照が先に辿られても、浅い側の参照からシーン内の複合の素材を取りこぼさない。
    func testSceneDeepReferenceFirstDoesNotLoseInnerCompoundMaterial() {
        // シーンの中身: 複合 > 複合 > 映像。深い側は外側に複合が7段あるため、内側2段目で深さ予算を使い切る。
        let sc = scene("S1", [compound("i1", [compound("i2", [clip("v", .video, src: "/m/deep-scene.mp4")])])])
        var deep: Clip = sceneClip("sDeep", "S1")
        for i in 1...7 { deep = compound("d\(i)", [deep]) }
        let p = project([deep, sceneClip("sTop", "S1")], scenes: [sc])
        XCTAssertEqual(ProxySources.videoPaths(in: p), ["/m/deep-scene.mp4"],
                       "浅い参照もあるのに、深い参照を先に辿ったせいで素材が収集から漏れた")
    }

    /// 相互参照するシーンを複数箇所から参照しても終わり、素材は集まる。
    func testMutuallyReferencingScenesReferencedTwiceTerminate() {
        let a = scene("SA", [sceneClip("toB", "SB"), clip("va", .video, src: "/m/a.mp4")])
        let b = scene("SB", [sceneClip("toA", "SA"), clip("vb", .video, src: "/m/b.mp4")])
        let p = project([sceneClip("s1", "SA"), sceneClip("s2", "SB"), sceneClip("s3", "SA")], scenes: [a, b])
        XCTAssertEqual(ProxySources.videoPaths(in: p), ["/m/a.mp4", "/m/b.mp4"])
    }

    // MARK: OpticalFlow warp の空・不正バッファ

    func testWarpEmptyBitmapReturnsNil() {
        let r = OpticalFlowInterpolator.warp(.init(width: 0, height: 0, bytes: []),
                                             by: FlowField(width: 0, height: 0, data: []))
        XCTAssertNil(r)
    }

    func testWarpShortBytesReturnsNil() {
        let bm = OpticalFlowInterpolator.Bitmap(width: 2, height: 2, bytes: [0, 0, 0])
        let r = OpticalFlowInterpolator.warp(bm, by: .constant(width: 2, height: 2, dx: 0, dy: 0))
        XCTAssertNil(r)
    }

    /// 共有参照のダイヤモンド(各シーンが次のシーンを2回参照する鎖)でも、辿り直しが指数的に膨らまず終わる。
    func testDiamondSceneChainTerminatesQuickly() {
        var scenes: [SceneDefinition] = []
        for i in 0..<22 {
            if i == 21 {
                scenes.append(scene("S\(i)", [clip("vlast", .video, src: "/m/last.mp4")]))
            } else {
                scenes.append(scene("S\(i)", [sceneClip("r1-\(i)", "S\(i + 1)"), sceneClip("r2-\(i)", "S\(i + 1)")]))
            }
        }
        let p = project([sceneClip("top", "S0")], scenes: scenes)
        XCTAssertEqual(ProxySources.videoPaths(in: p), ["/m/last.mp4"])
    }

    /// warp: フローのデータが短いときも nil を返す(範囲外を読みに行かない)。
    func testWarpShortFlowDataReturnsNil() {
        let bm = OpticalFlowInterpolator.Bitmap(width: 2, height: 2, bytes: [UInt8](repeating: 0, count: 16))
        let r = OpticalFlowInterpolator.warp(bm, by: FlowField(width: 2, height: 2, data: [0, 0, 0]))
        XCTAssertNil(r)
    }
}
