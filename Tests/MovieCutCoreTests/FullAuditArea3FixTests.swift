import XCTest
import AVFoundation
@testable import MovieCutCore

/// 全体精査 領域3の確定バグ（A3-1）の回帰テスト（統括の仮コード）。
/// 音声のほうが長い素材で、映像の終わりを越えた時刻を取っても、ファイル全体が
/// 「読めない」扱いにならず、最後のコマと頭のコマが取れること。
final class FullAuditArea3FixTests: XCTestCase {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("fullaudit-area3-\(UUID().uuidString)")

    override func setUpWithError() throws { try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    /// 無音の WAV（16bit PCM モノラル）を書く。
    private func silentWav(seconds: Double, sampleRate: Int = 48000) -> URL {
        let frames = Int(seconds * Double(sampleRate))
        var data = Data()
        let byteCount = frames * 2
        func u32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { data.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { var x = v.littleEndian; withUnsafeBytes(of: &x) { data.append(contentsOf: $0) } }
        data.append(contentsOf: [UInt8]("RIFF".utf8)); u32(UInt32(36 + byteCount))
        data.append(contentsOf: [UInt8]("WAVE".utf8))
        data.append(contentsOf: [UInt8]("fmt ".utf8)); u32(16); u16(1); u16(1)
        u32(UInt32(sampleRate)); u32(UInt32(sampleRate * 2)); u16(2); u16(16)
        data.append(contentsOf: [UInt8]("data".utf8)); u32(UInt32(byteCount))
        data.append(Data(count: byteCount))
        let url = tmp.appendingPathComponent("silence.wav")
        try! data.write(to: url)
        return url
    }

    /// 映像 1 秒・音声 2 秒の mp4 を作る（asset 全体の長さ 2 秒 > 映像トラック 1 秒）。
    private func makeAudioLongerVideo() async throws -> URL {
        // 映像だけの 1 秒 mp4 を書き出しで作る
        let png = tmp.appendingPathComponent("red.png")
        let ctx = CGContext(data: nil, width: 64, height: 36, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 36))
        let dest = CGImageDestinationCreateWithURL(png as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil); CGImageDestinationFinalize(dest)
        var p = Project.new(); p.width = 64; p.height = 36; p.fps = 30
        var img = Clip(); img.type = .image; img.src = png.path; img.start = 0; img.duration = 1
        p.tracks[0].clips = [img]
        let videoOnly = tmp.appendingPathComponent("video-only.mp4")
        try await Exporter(project: p, assets: RenderAssets()).export(to: videoOnly, progress: nil)

        // 合成：映像 0〜1 秒＋音声 0〜2 秒
        let comp = AVMutableComposition()
        let vAsset = AVURLAsset(url: videoOnly)
        let vTrack = try XCTUnwrap(comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid))
        try vTrack.insertTimeRange(CMTimeRange(start: .zero, duration: CMTime(seconds: 1, preferredTimescale: 600)),
                                   of: try XCTUnwrap(vAsset.tracks(withMediaType: .video).first), at: .zero)
        let aAsset = AVURLAsset(url: silentWav(seconds: 2))
        let aTrack = try XCTUnwrap(comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid))
        try aTrack.insertTimeRange(CMTimeRange(start: .zero, duration: CMTime(seconds: 2, preferredTimescale: 600)),
                                   of: try XCTUnwrap(aAsset.tracks(withMediaType: .audio).first), at: .zero)
        let out = tmp.appendingPathComponent("audio-longer.mp4")
        let session = try XCTUnwrap(AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality))
        session.outputURL = out
        session.outputFileType = .mp4
        await session.export()
        try XCTUnwrap(session.error == nil ? () : nil, "合成の書き出しに失敗: \(String(describing: session.error))")
        return out
    }

    func testFrameBeyondVideoEndDoesNotPoisonFile() async throws {
        let file = try await makeAudioLongerVideo()
        let asset = AVURLAsset(url: file)
        XCTAssertGreaterThan(asset.duration.seconds, 1.5, "前提：asset 全体は映像より長い")
        XCTAssertLessThanOrEqual(asset.tracks(withMediaType: .video).first!.timeRange.end.seconds, 1.1, "前提：映像は約1秒")

        let assets = RenderAssets()
        // 映像の終わりを越えた時刻（asset の中）を exact で取る → 最後のコマが返る
        XCTAssertNotNil(assets.videoFrame(path: file.path, time: 1.5, exact: true), "映像の終わりを越えても最後のコマが返る")
        // その後もファイル全体が「読めない」扱いにならず、頭のコマが取れる
        XCTAssertNotNil(assets.videoFrame(path: file.path, time: 0, exact: true), "一度の失敗で以後全コマが黒くならない")
        XCTAssertNotNil(assets.videoFrame(path: file.path, time: 0.5, exact: true))
    }
}
