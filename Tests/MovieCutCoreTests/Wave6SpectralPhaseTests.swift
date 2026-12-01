import XCTest
@testable import MovieCutCore

/// 第6波: スペクトル消音のノイズ型は、左右をモノに混ぜずパワーで作る(逆相対策)。
/// (従来は (l+r)/2 のモノから型を作っていたため、左右が逆相の素材では
/// ノイズが打ち消し合って型がほぼ 0 になり、ゲートが働かなかった)
final class Wave6SpectralPhaseTests: XCTestCase {
    private let sr = 48000.0

    /// 決定的な疑似乱数ノイズ [-amp, amp]。
    private func noise(_ count: Int, amp: Float, seed: UInt64 = 42) -> [Float] {
        var state = seed
        return (0..<count).map { _ in
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let u = Float(state >> 40) / Float(1 << 24)
            return (u * 2 - 1) * amp
        }
    }

    private func rms(_ a: [Float]) -> Double {
        (a.reduce(0) { $0 + Double($1 * $1) } / Double(a.count)).squareRoot()
    }

    func testAntiPhaseNoiseStillGetsAProfile() throws {
        let n = Int(1.5 * sr)
        let x = noise(n, amp: 0.3)
        let anti = x.map { -$0 }
        let profAnti = try XCTUnwrap(SpectralDenoise.estimateProfile(open: { SpectralDenoise.ArraySource(x, anti) }, sampleRate: sr))
        let profIn = try XCTUnwrap(SpectralDenoise.estimateProfile(open: { SpectralDenoise.ArraySource(x, x) }, sampleRate: sr))
        let totalAnti = profAnti.power.reduce(0, +)
        let totalIn = profIn.power.reduce(0, +)
        XCTAssertGreaterThan(totalAnti, totalIn * 0.25, "逆相でも型ができる(同相の 1/4 以上): anti \(totalAnti) / in \(totalIn)")
        XCTAssertLessThan(totalAnti, totalIn * 4)
    }

    func testAntiPhaseNoiseIsActuallyReduced() {
        let n = Int(1.5 * sr)
        let x = noise(n, amp: 0.3)
        let anti = x.map { -$0 }
        let out = SpectralDenoise.process(left: x, right: anti, sampleRate: sr, strength: 0.8)
        // 中央 1 秒の RMS で比べる(端の窓の影響を避ける)。
        let mid = Array(out.left[Int(0.25 * sr)..<Int(1.25 * sr)])
        XCTAssertLessThan(rms(mid), rms(x) * 0.35, "逆相ノイズも消える: \(rms(mid)) vs \(rms(x))")
    }
}
