import XCTest
@testable import MovieCutCore

/// 全体精査 領域2の確定バグの回帰テスト（統括の仮コード）。
/// A2-B1: 速度ランプの点・イージングの編集が素材の範囲（srcDuration）を守ること。
final class FullAuditArea2FixTests: XCTestCase {
    private func videoClip(duration: Double, offset: Double = 0, srcDuration: Double?) -> Clip {
        var c = Clip()
        c.type = .video
        c.src = "a.mp4"
        c.start = 0
        c.duration = duration
        c.offset = offset
        c.srcDuration = srcDuration
        return c
    }

    func testRampEditKeepsSourceSpanWithinMaterial() {
        var c = videoClip(duration: 10, srcDuration: 10)
        // 全区間 1→4 倍へ上げるランプ：積分は 10 秒区間で 25 秒分になり、素材 10 秒を越える
        XCTAssertTrue(SpeedEditing.setRamp(&c, [SpeedKey(t: 0, v: 1), SpeedKey(t: 10, v: 4)]))
        let span = ClipTiming.sourceSpan(c)
        XCTAssertLessThanOrEqual(c.offset + span, 10 + 1e-9, "素材の終わりを越えない")
        XCTAssertLessThan(c.duration, 10, "長さが素材に合わせて止まる")
        XCTAssertNotNil(c.rampPoints)
    }

    func testRampEditWithinMaterialUnchanged() {
        var c = videoClip(duration: 5, srcDuration: 10)
        // 積分 12.5 秒分ではなく 5 秒区間 1→2 倍＝7.5 秒分 < 素材の残り 10 秒
        XCTAssertTrue(SpeedEditing.setRamp(&c, [SpeedKey(t: 0, v: 1), SpeedKey(t: 5, v: 2)]))
        XCTAssertEqual(c.duration, 5, accuracy: 1e-9, "範囲内なら長さは変わらない")
    }

    func testRampEditWithoutSrcDurationUnchanged() {
        var c = videoClip(duration: 10, srcDuration: nil)
        XCTAssertTrue(SpeedEditing.setRamp(&c, [SpeedKey(t: 0, v: 1), SpeedKey(t: 10, v: 4)]))
        XCTAssertEqual(c.duration, 10, accuracy: 1e-9, "素材の長さが不明なら従来どおり")
    }
}
