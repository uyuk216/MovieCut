import XCTest
import AVFoundation
@testable import MovieCutCore

/// 第7波 配線: HDR(PQ/HLG)の書き出しが実際にファイルへ届くこと(HEVC のみ・部分実装)。
final class HdrExportWiringTests: XCTestCase {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("hdrexport-\(UUID().uuidString)")
    override func setUpWithError() throws { try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    func project(codec: String, hdr: HdrOutputSettings) -> Project {
        var c = Clip(); c.type = .text; c.start = 0; c.duration = 0.5; c.text = "■■■"; c.fontSize = 40; c.color = "#ffffff"
        var p = Project(); p.width = 128; p.height = 72; p.fps = 30; p.codec = codec
        p.tracks = [{ var t = Track(name: "t"); t.clips = [c]; return t }()]
        p.hdrOutput = hdr
        return p
    }

    func colorTags(_ url: URL) async throws -> (primaries: String?, transfer: String?) {
        let track = try await AVURLAsset(url: url).loadTracks(withMediaType: .video).first!
        let desc = try await track.load(.formatDescriptions).first!
        let ext = CMFormatDescriptionGetExtensions(desc) as? [String: Any] ?? [:]
        return (ext[kCMFormatDescriptionExtension_ColorPrimaries as String] as? String,
                ext[kCMFormatDescriptionExtension_TransferFunction as String] as? String)
    }

    func testPQExportIsTaggedBT2020PQ() async throws {
        let out = tmp.appendingPathComponent("pq.mp4")
        try await Exporter(project: project(codec: "hevc", hdr: HdrOutputSettings(transfer: .pq, maxCLL: 1000, maxFALL: 400)), assets: RenderAssets()).export(to: out, progress: nil)
        let tags = try await colorTags(out)
        XCTAssertEqual(tags.primaries, kCMFormatDescriptionColorPrimaries_ITU_R_2020 as String)
        XCTAssertEqual(tags.transfer, kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String)
    }

    func testHLGExportIsTaggedHLG() async throws {
        let out = tmp.appendingPathComponent("hlg.mp4")
        try await Exporter(project: project(codec: "hevc", hdr: HdrOutputSettings(transfer: .hlg)), assets: RenderAssets()).export(to: out, progress: nil)
        let tags = try await colorTags(out)
        XCTAssertEqual(tags.transfer, kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String)
    }

    func testSDRDefaultAndH264StayBT709() async throws {
        let sdr = tmp.appendingPathComponent("sdr.mp4")
        try await Exporter(project: project(codec: "hevc", hdr: HdrOutputSettings()), assets: RenderAssets()).export(to: sdr, progress: nil)
        let sdrTags = try await colorTags(sdr)
        XCTAssertEqual(sdrTags.primaries, kCMFormatDescriptionColorPrimaries_ITU_R_709_2 as String)
        // H.264 は HDR 非対応: SDR で書き出す(理由は標準エラーへ)
        let h264 = tmp.appendingPathComponent("h264.mp4")
        try await Exporter(project: project(codec: "h264", hdr: HdrOutputSettings(transfer: .pq)), assets: RenderAssets()).export(to: h264, progress: nil)
        let h264Tags = try await colorTags(h264)
        XCTAssertEqual(h264Tags.primaries, kCMFormatDescriptionColorPrimaries_ITU_R_709_2 as String)
    }

    func testConverterWhiteAndBlackCodes() {
        let pq = HdrFrameConverter(transfer: .pq, peakNits: 1000)
        let white = pq.convert(r: 255, g: 255, b: 255)
        // SDR 白(100 nits)は PQ で約 0.508 → 10bit で約 520
        XCTAssertEqual(Double(white.g), 0.508 * 1023, accuracy: 6)
        XCTAssertEqual(white.r, white.g, accuracy: 3)   // 白は白のまま(行列の各行の和は 1)
        XCTAssertEqual(pq.convert(r: 0, g: 0, b: 0).g, 0)
        XCTAssertEqual(HdrFrameConverter.masteringDisplayData(.bt2020).count, 24)
        XCTAssertEqual(HdrFrameConverter.contentLightLevelData(maxCLL: 1000, maxFALL: 400)?.count, 4)
        XCTAssertNil(HdrFrameConverter.contentLightLevelData(maxCLL: 1000, maxFALL: nil))
    }
}
