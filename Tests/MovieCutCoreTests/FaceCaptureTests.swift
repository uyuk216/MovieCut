import XCTest
import Foundation
@testable import MovieCutCore

final class FaceCaptureTests: XCTestCase {

    // MARK: - テスト用の顔テンプレート(パラメータ → 点列を合成する)

    /// 目の開き・口の開き・口幅を指定して観測を作る。点列は顔ローカル座標で組み、
    /// roll と顔の大きさ・位置を与えて画像座標へ変換する(抽出が比率を復元する前提)。
    private func observation(time: Double, eyeOpen: Double = 0.32, mouthOpen: Double = 0.05,
                             mouthWidth: Double = 0.28, roll: Double = 0,
                             faceWidth: Double = 0.5, center: CGPoint = CGPoint(x: 0.45, y: 0.45)) -> FaceLandmarkObservation {
        func eye(cx: Double, cy: Double) -> [CGPoint] {
            let d = 0.16, h = eyeOpen * d / 2
            return [CGPoint(x: cx - d / 2, y: cy), CGPoint(x: cx + d / 2, y: cy),
                    CGPoint(x: cx - d / 4, y: cy - h), CGPoint(x: cx + d / 4, y: cy - h),
                    CGPoint(x: cx - d / 4, y: cy + h), CGPoint(x: cx + d / 4, y: cy + h)]
        }
        let my = 0.12, mh = mouthOpen * mouthWidth / 2
        let outer = [CGPoint(x: -mouthWidth / 2, y: my), CGPoint(x: mouthWidth / 2, y: my),
                     CGPoint(x: 0, y: my - mh - 0.01), CGPoint(x: 0, y: my + mh + 0.01)]
        let inner = [CGPoint(x: -mouthWidth / 4, y: my - mh), CGPoint(x: mouthWidth / 4, y: my - mh),
                     CGPoint(x: -mouthWidth / 4, y: my + mh), CGPoint(x: mouthWidth / 4, y: my + mh)]
        let a = roll * .pi / 180
        func toImage(_ p: CGPoint) -> CGPoint {
            let x = Double(p.x) * faceWidth, y = Double(p.y) * faceWidth
            return CGPoint(x: Double(center.x) + x * cos(a) - y * sin(a),
                           y: Double(center.y) + x * sin(a) + y * cos(a))
        }
        let rect = CGRect(x: center.x - CGFloat(faceWidth) / 2, y: center.y - CGFloat(faceWidth) / 2,
                          width: CGFloat(faceWidth), height: CGFloat(faceWidth))
        return FaceLandmarkObservation(
            time: time, faceRect: rect, roll: roll,
            leftEye: eye(cx: -0.20, cy: -0.10).map(toImage),
            rightEye: eye(cx: 0.20, cy: -0.10).map(toImage),
            outerLips: outer.map(toImage), innerLips: inner.map(toImage))
    }

    private func series(_ n: Int, _ make: (Int) -> FaceLandmarkObservation) -> [FaceLandmarkObservation] {
        (0..<n).map { make($0) }
    }

    // MARK: - 抽出

    func testExtractionRecoversParameters() {
        let p = FaceCaptureExtraction.parameters(from: observation(time: 0))
        XCTAssertEqual(p.eyeOpen ?? -1, 0.32, accuracy: 1e-9)
        XCTAssertEqual(p.mouthOpen ?? -1, 0.05, accuracy: 1e-9)
        XCTAssertEqual(p.widthRatio ?? -1, 0.28, accuracy: 1e-9)
    }

    func testExtractionInvariantToRollAndFaceSize() {
        let p = FaceCaptureExtraction.parameters(from: observation(
            time: 0, eyeOpen: 0.21, mouthOpen: 0.4, mouthWidth: 0.31,
            roll: 25, faceWidth: 0.3, center: CGPoint(x: 0.5, y: 0.4)))
        XCTAssertEqual(p.eyeOpen ?? -1, 0.21, accuracy: 1e-9)
        XCTAssertEqual(p.mouthOpen ?? -1, 0.4, accuracy: 1e-9)
        XCTAssertEqual(p.widthRatio ?? -1, 0.31, accuracy: 1e-9)
    }

    func testExtractionMissingPoints() {
        var o = observation(time: 0)
        o.leftEye = []; o.rightEye = []
        XCTAssertNil(FaceCaptureExtraction.parameters(from: o).eyeOpen)
        o = observation(time: 0)
        o.outerLips = []; o.innerLips = []
        let p = FaceCaptureExtraction.parameters(from: o)
        XCTAssertNil(p.mouthOpen)
        XCTAssertNil(p.widthRatio)
    }

    func testVowelTable() {
        let th = FaceCaptureThresholds()
        XCTAssertEqual(FaceCaptureExtraction.vowel(mouthOpen: 0.2, widthRatio: 0.36, thresholds: th), "i")
        XCTAssertEqual(FaceCaptureExtraction.vowel(mouthOpen: 0.5, widthRatio: 0.30, thresholds: th), "a")
        XCTAssertEqual(FaceCaptureExtraction.vowel(mouthOpen: 0.35, widthRatio: 0.24, thresholds: th), "o")
        XCTAssertEqual(FaceCaptureExtraction.vowel(mouthOpen: 0.2, widthRatio: 0.24, thresholds: th), "u")
        XCTAssertEqual(FaceCaptureExtraction.vowel(mouthOpen: 0.35, widthRatio: 0.30, thresholds: th), "e")
    }

    // MARK: - 量子化

    func testQuantizeBlink() {
        let dt = 1.0 / 15.0
        let obs = series(20) { k in
            observation(time: Double(k) * dt, eyeOpen: (8...10).contains(k) ? 0.04 : 0.32)
        }
        let track = FaceCaptureBuilder.build(observations: obs)
        let eyeSamples = track.samples.filter { $0.eye != nil }
        XCTAssertEqual(eyeSamples.first?.eye, .open)
        let closed = eyeSamples.first { $0.eye == .closed }
        XCTAssertNotNil(closed)
        XCTAssertEqual(closed?.t ?? -1, Double(8) * dt, accuracy: 1e-9)
        let reopened = eyeSamples.last { $0.eye == .open && $0.t > (closed?.t ?? 0) }
        XCTAssertNotNil(reopened)
    }

    func testQuantizeSingleSpikeRemoved() {
        let dt = 1.0 / 15.0
        let obs = series(15) { k in
            observation(time: Double(k) * dt, eyeOpen: k == 7 ? 0.04 : 0.32)
        }
        let track = FaceCaptureBuilder.build(observations: obs)
        XCTAssertFalse(track.samples.contains { $0.eye == .closed })
    }

    func testQuantizeHysteresisNoFlicker() {
        let dt = 1.0 / 15.0
        // half 帯(0.16〜0.26)の中の往復では half に一度入るだけでちらつかず、
        // 閉閾値まわりの交互(0.15/0.17)では候補が毎回消えて closed に確定しない
        let obs = series(30) { k in
            let v: Double
            if k < 5 { v = 0.32 } else if k < 15 { v = k % 2 == 0 ? 0.20 : 0.24 } else { v = k % 2 == 0 ? 0.15 : 0.17 }
            return observation(time: Double(k) * dt, eyeOpen: v)
        }
        let track = FaceCaptureBuilder.build(observations: obs)
        XCTAssertTrue(track.samples.contains { $0.eye == .half })
        XCTAssertFalse(track.samples.contains { $0.eye == .closed })
    }

    func testQuantizeVowelSequence() {
        let dt = 1.0 / 15.0
        let obs = series(25) { k in
            switch k {
            case 0..<5: return observation(time: Double(k) * dt, mouthOpen: 0.05, mouthWidth: 0.28)
            case 5..<15: return observation(time: Double(k) * dt, mouthOpen: 0.5, mouthWidth: 0.30)
            default: return observation(time: Double(k) * dt, mouthOpen: 0.2, mouthWidth: 0.36)
            }
        }
        let track = FaceCaptureBuilder.build(observations: obs)
        let mouths = track.samples.compactMap { $0.mouth }
        XCTAssertEqual(mouths.first, .closed)
        XCTAssertTrue(mouths.contains(.vowel("a")))
        XCTAssertEqual(mouths.last, .vowel("i"))
        let aSample = track.samples.first { $0.mouth == .vowel("a") }
        XCTAssertEqual(aSample?.t ?? -1, Double(5) * dt, accuracy: 1e-9)
    }

    func testQuantizeGapReset() {
        let dt = 1.0 / 15.0
        var obs = series(6) { k in observation(time: Double(k) * dt, eyeOpen: 0.32) }
        let t0 = Double(5) * dt + 1.5
        for k in 0..<3 { obs.append(observation(time: t0 + Double(k) * dt, eyeOpen: 0.04)) }
        let track = FaceCaptureBuilder.build(observations: obs)
        let afterGap = track.samples.first { $0.t >= t0 - 1e-9 && $0.eye != nil }
        XCTAssertEqual(afterGap?.eye, .closed)
        XCTAssertEqual(afterGap?.t ?? -1, t0, accuracy: 1e-9)
    }

    func testBuildHoldSamplesKeepCoverage() {
        // 目を開けたまま・口を閉じたまま 3 秒: 保持サンプルでカバーが切れない
        let dt = 1.0 / 15.0
        let obs = series(45) { k in
            observation(time: Double(k) * dt, eyeOpen: 0.32, mouthOpen: 0.05, mouthWidth: 0.28)
        }
        let track = FaceCaptureBuilder.build(observations: obs)
        XCTAssertEqual(track.override(at: 1.5).eye, .open)
        XCTAssertEqual(track.override(at: 1.5).mouth, .closed)
        XCTAssertEqual(track.override(at: 2.9).eye, .open)
        XCTAssertEqual(track.override(at: 2.9).mouth, .closed)
    }

    func testMedianFilterDoesNotCrossGap() {
        // 空白の直後に 1 点だけの瞬き: 空白前の値と混ざって潰れない
        let dt = 1.0 / 15.0
        var obs = series(6) { k in observation(time: Double(k) * dt, eyeOpen: 0.32) }
        let t0 = Double(5) * dt + 1.5
        obs.append(observation(time: t0, eyeOpen: 0.04))
        let track = FaceCaptureBuilder.build(observations: obs)
        let afterGap = track.samples.first { $0.t >= t0 - 1e-9 && $0.eye != nil }
        XCTAssertEqual(afterGap?.eye, .closed)
        XCTAssertEqual(afterGap?.t ?? -1, t0, accuracy: 1e-9)
    }

    func testVowelChangeSurvivesHoldTiming() {
        // 母音の候補が保留中の観測で保持サンプルが due になっても、
        // 確定した新しい母音が旧母音の保持に上書きされない
        let dt = 1.0 / 15.0
        let obs = series(20) { k in
            if k < 11 { return observation(time: Double(k) * dt, mouthOpen: 0.5, mouthWidth: 0.30) }
            return observation(time: Double(k) * dt, mouthOpen: 0.2, mouthWidth: 0.36)
        }
        let track = FaceCaptureBuilder.build(observations: obs)
        XCTAssertEqual(track.override(at: 0.85).mouth, .vowel("i"))
        XCTAssertEqual(track.override(at: 1.0).mouth, .vowel("i"))
        XCTAssertEqual(track.override(at: 1.2).mouth, .vowel("i"))
        // 口の変化で目の保持タイマーがリセットされず、目もカバーされ続ける
        XCTAssertEqual(track.override(at: 1.2).eye, .open)
    }

    func testHoldTimersArePerItem() {
        // 口だけが頻繁に変化しても、目の保持は目の間隔で出てカバーが切れない
        let dt = 1.0 / 15.0
        let obs = series(45) { k in
            observation(time: Double(k) * dt, eyeOpen: 0.32,
                        mouthOpen: (k / 5) % 2 == 0 ? 0.05 : 0.5, mouthWidth: 0.28)
        }
        let track = FaceCaptureBuilder.build(observations: obs)
        XCTAssertEqual(track.override(at: 1.5).eye, .open)
        XCTAssertEqual(track.override(at: 2.9).eye, .open)
    }

    func testFirstAppearanceMidSegmentEmitsSample() {
        // 目の観測が区間の途中から始まっても、その時点からカバーされる
        let dt = 1.0 / 15.0
        let base = observation(time: 0, mouthOpen: 0.05, mouthWidth: 0.28)
        func noEyes(_ t: Double) -> FaceLandmarkObservation {
            FaceLandmarkObservation(time: t, faceRect: base.faceRect, roll: base.roll,
                                    leftEye: [], rightEye: [],
                                    outerLips: base.outerLips, innerLips: base.innerLips)
        }
        var obs: [FaceLandmarkObservation] = (0..<5).map { noEyes(Double($0) * dt) }
        obs += (5..<20).map { observation(time: Double($0) * dt, eyeOpen: 0.32, mouthOpen: 0.05, mouthWidth: 0.28) }
        let track = FaceCaptureBuilder.build(observations: obs)
        XCTAssertNil(track.override(at: 0.2).eye)
        XCTAssertEqual(track.override(at: 0.5).eye, .open)
    }

    func testBuildEmptyObservations() {
        let track = FaceCaptureBuilder.build(observations: [])
        XCTAssertFalse(track.hasValidSamples)
    }

    // MARK: - 評価解決

    func testOverrideCoverageAndItemIndependence() {
        let track = FaceCaptureTrack(samples: [
            FaceCaptureSample(t: 0, mouth: .vowel("a")),
            FaceCaptureSample(t: 2.0, eye: .closed),
        ])
        XCTAssertEqual(track.override(at: 0.4).mouth, .vowel("a"))
        XCTAssertNil(track.override(at: 0.4).eye)
        XCTAssertNil(track.override(at: 1.2).mouth)   // 直近サンプルから 1.0 秒を超えたら従来評価
        XCTAssertEqual(track.override(at: 2.5).eye, .closed)
        XCTAssertNil(track.override(at: 2.5).mouth)   // 項目は独立(目はカバー内でも口は外)
        XCTAssertNil(track.override(at: 3.5).eye)
    }

    func testOverrideHalfFallsToOpenSide() {
        // half は評価では blinking = false(開に倒す)。解決自体は half をそのまま返す
        let track = FaceCaptureTrack(samples: [FaceCaptureSample(t: 0, eye: .half)])
        XCTAssertEqual(track.override(at: 0.5).eye, .half)
    }

    // MARK: - 形式

    func testFormatRoundTrip() throws {
        let dt = 1.0 / 15.0
        let obs = series(12) { k in
            observation(time: Double(k) * dt, eyeOpen: k == 6 ? 0.04 : 0.32, mouthOpen: k >= 8 ? 0.5 : 0.05, mouthWidth: 0.30)
        }
        let track = FaceCaptureBuilder.build(observations: obs)
        let data = try JSONEncoder().encode(track)
        let back = try JSONDecoder().decode(FaceCaptureTrack.self, from: data)
        XCTAssertEqual(back, track)
        XCTAssertTrue(track.samples.contains { $0.head != nil })   // head も同じ列に混ざる
    }

    func testFormatSalvageBadEnumAndUnknownKeys() throws {
        let json = """
        {"version": 2, "futureKey": {"x": 1}, "samples": [
          {"t": 0.5, "eye": "weird", "mouth": "a", "unknownItem": 3},
          {"t": 1.0, "eye": "closed"}
        ]}
        """
        let track = try JSONDecoder().decode(FaceCaptureTrack.self, from: Data(json.utf8))
        XCTAssertEqual(track.version, 2)
        XCTAssertEqual(track.samples.count, 2)
        XCTAssertNil(track.samples[0].eye)                    // 壊れた項目だけ落ちる
        XCTAssertEqual(track.samples[0].mouth, .vowel("a"))
        XCTAssertEqual(track.extra["futureKey"], .object(["x": .number(1)]))
        let reEncoded = String(decoding: try JSONEncoder().encode(track), as: UTF8.self)
        XCTAssertTrue(reEncoded.contains("futureKey"))        // 未知キーは書き戻される
        XCTAssertTrue(reEncoded.contains("unknownItem"))
    }

    func testNormalizedMergesSameTimeAndSorts() {
        let track = FaceCaptureTrack(samples: [
            FaceCaptureSample(t: 2.0, eye: .open),
            FaceCaptureSample(t: 1.0, eye: .closed),
            FaceCaptureSample(t: 1.0, mouth: .open),
            FaceCaptureSample(t: -1, eye: .open),
        ])
        let n = track.normalized
        XCTAssertEqual(n.samples.map(\.t), [1.0, 2.0])
        XCTAssertEqual(n.samples[0].eye, .closed)
        XCTAssertEqual(n.samples[0].mouth, .open)
    }

    func testSplit() {
        let track = FaceCaptureTrack(samples: [
            FaceCaptureSample(t: 0, eye: .open),
            FaceCaptureSample(t: 1.0, mouth: .closed),
            FaceCaptureSample(t: 2.0, eye: .open),
            FaceCaptureSample(t: 3.0, mouth: .closed),
        ])
        let parts = track.split(at: 1.5)
        XCTAssertEqual(parts.left?.samples.map(\.t), [0, 1.0])
        // 右側の t=0 には、分割点で有効だった口(closed)が持ち越される
        XCTAssertEqual(parts.right?.samples.map(\.t), [0, 0.5, 1.5])
        XCTAssertEqual(parts.right?.samples.first?.mouth, .closed)
        XCTAssertEqual(parts.right?.override(at: 0).mouth, .closed)
        XCTAssertNil(track.split(at: 10).right)
    }

    func testClipJSONRoundTrip() throws {
        var clip = Clip()
        clip.type = .tachie
        clip.faceCapture = FaceCaptureTrack(samples: [
            FaceCaptureSample(t: 0, eye: .open, mouth: .closed),
            FaceCaptureSample(t: 0.5, eye: .closed),
        ])
        let data = try JSONEncoder().encode(clip)
        let back = try JSONDecoder().decode(Clip.self, from: data)
        XCTAssertEqual(back.faceCapture, clip.faceCapture)
    }
}
