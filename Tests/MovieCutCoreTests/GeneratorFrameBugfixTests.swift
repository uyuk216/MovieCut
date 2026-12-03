import XCTest
import CoreGraphics
import AVFoundation
@testable import MovieCutCore

/// BC2-01 / BC2-02(2026-12-04)の回帰テスト。
/// - BC2-02: 共有 AVAssetImageGenerator への同時呼び出しでアプリ全体が固まった。
/// - BC2-01: 停止中のシークでプレビューが真っ黒になり、再生するまで復帰しなかった。
final class GeneratorFrameBugfixTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("mc-bugfix-macui-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    /// 160x90・10fps・2 秒。前半(0〜0.9s)は赤、後半(1.0〜1.9s)は青。
    private func writeVideo(_ name: String = "v.mp4") async throws -> URL {
        let url = dir.appendingPathComponent(name)
        let w = 160, h = 90, fps = 10, seconds = 2
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [AVVideoMaxKeyFrameIntervalKey: 5, AVVideoAllowFrameReorderingKey: false]])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vIn, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
        writer.add(vIn)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for f in 0..<(fps * seconds) {
            while !vIn.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            var pb: CVPixelBuffer?
            CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, nil, &pb)
            let buf = try XCTUnwrap(pb)
            CVPixelBufferLockBaseAddress(buf, [])
            let base = CVPixelBufferGetBaseAddress(buf)!.assumingMemoryBound(to: UInt8.self)
            let bpr = CVPixelBufferGetBytesPerRow(buf)
            // BGRA: 前半は赤 (R=220,G=40,B=40)、後半は青 (R=50,G=70,B=230)
            let (r, g, b): (UInt8, UInt8, UInt8) = f < fps ? (220, 40, 40) : (50, 70, 230)
            for y in 0..<h { for x in 0..<w { let o = y * bpr + x * 4; base[o] = b; base[o + 1] = g; base[o + 2] = r; base[o + 3] = 255 } }
            CVPixelBufferUnlockBaseAddress(buf, [])
            adaptor.append(buf, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps)))
        }
        vIn.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed, "\(String(describing: writer.error))")
        return url
    }

    private func centerRGB(_ img: CGImage) -> (Int, Int, Int) {
        var d = [UInt8](repeating: 0, count: img.width * img.height * 4)
        let c = CGContext(data: &d, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: img.width * 4,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        let i = ((img.height / 2) * img.width + img.width / 2) * 4
        return (Int(d[i]), Int(d[i + 1]), Int(d[i + 2]))
    }

    private func projectAndClip(_ path: String) -> (Project, Clip) {
        var clip = Clip()
        clip.type = .video; clip.src = path; clip.start = 0; clip.duration = 2
        var p = Project()
        p.width = 160; p.height = 90; p.bg = "#000000"; p.characters = []
        var tr = Track(name: "L1"); tr.clips = [clip]
        p.tracks = [tr]
        return (p, clip)
    }

    /// BC2-02: 複数スレッドから同時にコマ取得しても固まらず、全て返る。
    func testConcurrentVideoFrameCallsDoNotHang() async throws {
        let url = try await writeVideo()
        let assets = RenderAssets()
        let group = DispatchGroup()
        let counterLock = NSLock()
        var ok = 0, ng = 0
        for worker in 0..<8 {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                for j in 0..<10 {
                    let t = Double((worker * 10 + j) % 20) / 10.0
                    let img = assets.videoFrame(path: url.path, time: t)
                    counterLock.lock()
                    if img != nil { ok += 1 } else { ng += 1 }
                    counterLock.unlock()
                }
                group.leave()
            }
        }
        let result = group.wait(timeout: .now() + 60)
        XCTAssertEqual(result, .success, "同時呼び出しが 60 秒以内に終わらない(ハング再発)")
        XCTAssertEqual(ng, 0, "取れないコマがあった")
        XCTAssertEqual(ok, 80)
    }

    /// BC2-01: 停止中(書き出しモードでない経路)のシーク先でも、その時刻のコマが描かれる(真っ黒にならない)。
    func testStoppedSeekRendersActualFrame() async throws {
        let url = try await writeVideo()
        let assets = RenderAssets()
        let (p, _) = projectAndClip(url.path)
        let renderer = Renderer(project: p, assets: assets)
        let first = try XCTUnwrap(renderer.renderImage(t: 0.5))
        let c0 = centerRGB(first)
        XCTAssertGreaterThan(c0.0, 150, "0.5 秒は赤のはず: \(c0)")
        let seeked = try XCTUnwrap(renderer.renderImage(t: 1.5))
        let c1 = centerRGB(seeked)
        XCTAssertGreaterThan(c1.2, 150, "1.5 秒へシークしても青コマが出るはず(真っ黒にならない): \(c1)")
        XCTAssertLessThan(c1.0, 120, "直前の赤コマの使い回しではないこと: \(c1)")
    }

    /// BC2-02: objectSize はコマをデコードせずに大きさを返す(メインスレッドのレイアウト計算を塞がない)。
    func testObjectSizeDoesNotDecodeFrame() async throws {
        let url = try await writeVideo()
        let assets = RenderAssets()
        let (p, clip) = projectAndClip(url.path)
        XCTAssertNil(assets.knownVideoSize(path: url.path), "前提: まだコマを読んでいない")
        let size = try XCTUnwrap(Renderer(project: p, assets: assets).objectSize(of: clip, at: 0.5))
        XCTAssertEqual(size.width, 160, accuracy: 1e-9)
        XCTAssertEqual(size.height, 90, accuracy: 1e-9)
        XCTAssertNil(assets.knownVideoSize(path: url.path), "objectSize がコマ取得(デコード)をしていないこと")
        XCTAssertEqual(assets.videoNaturalSize(path: url.path), CGSize(width: 160, height: 90))
    }

    /// ノイズ画の動画(640x360・10fps・6 秒)。ファイルが大きく、generator が全量を
    /// メモリに抱え込まないので、差し替え後の失敗を安定して再現できる。
    private func writeNoiseVideo(_ name: String = "big.mp4") async throws -> URL {
        let url = dir.appendingPathComponent(name)
        let w = 640, h = 360, fps = 10, seconds = 6
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [AVVideoMaxKeyFrameIntervalKey: 10, AVVideoAllowFrameReorderingKey: false]])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vIn, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
        writer.add(vIn)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var seed: UInt64 = 0x9e3779b97f4a7c15
        func rnd() -> UInt8 { seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17; return UInt8(truncatingIfNeeded: seed >> 32) }
        for f in 0..<(fps * seconds) {
            while !vIn.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            var pb: CVPixelBuffer?
            CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, nil, &pb)
            let buf = try XCTUnwrap(pb)
            CVPixelBufferLockBaseAddress(buf, [])
            let base = CVPixelBufferGetBaseAddress(buf)!.assumingMemoryBound(to: UInt8.self)
            let bpr = CVPixelBufferGetBytesPerRow(buf)
            for y in 0..<h { for x in 0..<w { let o = y * bpr + x * 4; base[o] = rnd(); base[o + 1] = rnd(); base[o + 2] = rnd(); base[o + 3] = 255 } }
            CVPixelBufferUnlockBaseAddress(buf, [])
            adaptor.append(buf, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps)))
        }
        vIn.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed, "\(String(describing: writer.error))")
        return url
    }

    /// BC2-01: 素材自体が読めなくなった場合は、直前の正常コマでごまかさず nil を返す
    /// (プレビュー側が「素材なし」の札を出せるように。精査 C-2)。
    /// あわせて、書き出し経路(generatorFrame の既定)が別時刻のコマや再試行で
    /// ごまかさないことも見る(精査 C-1)。
    func testMissingMaterialDoesNotReuseLastGoodFrame() async throws {
        let url = try await writeNoiseVideo()
        let assets = RenderAssets()
        XCTAssertNotNil(assets.videoFrame(path: url.path, time: 0.5, fallbackToLastGood: true), "前提: 読めるうちは取れる(直前コマも保持される)")
        // ファイルを壊れた中身に差し替える(削除だと開いている generator が読み続けてしまうため)。
        try Data("not a video".utf8).write(to: url)
        XCTAssertNil(assets.videoFrame(path: url.path, time: 5.5, fallbackToLastGood: true),
                     "素材が読めないときは直前コマを返さない(素材なしとして扱う)")
        XCTAssertNil(assets.generatorFrame(path: url.path, time: 5.5),
                     "書き出し経路では失敗を nil のまま返す(違う時刻のコマでごまかさない)")
    }

    /// BC2-01: 素材の一部のコマが壊れて読めなくても、停止プレビューは真っ黒にならない
    /// (再試行か直前の正常コマのどちらかで受ける)。
    func testStoppedFrameSurvivesCorruptedSamples() async throws {
        let url = try await writeVideo()
        let assets = RenderAssets()
        XCTAssertNotNil(assets.videoFrame(path: url.path, time: 0.5, fallbackToLastGood: true), "前提: 読めるうちは取れる")
        // mdat の中ほど(後半のコマ)を潰す。moov は末尾にあるので、素材としては開けるまま。
        var data = try Data(contentsOf: url)
        let lo = data.count * 2 / 5, hi = data.count * 3 / 5
        data.replaceSubrange(lo..<hi, with: [UInt8](repeating: 0, count: hi - lo))
        try data.write(to: url)
        XCTAssertNotNil(assets.videoFrame(path: url.path, time: 1.2, fallbackToLastGood: true),
                        "一部のコマが壊れても、停止プレビューは真っ黒にならない")
    }

    /// 再精査 R-1: ファイルに書く経路(静止画書き出し・サムネイル等。fallbackToLastGood を
    /// 立てない経路)は、コマ取得に失敗しても別時刻のコマでごまかさない。
    /// 停止プレビュー経路(フラグあり)は同じ失敗でも直前の正常コマで受ける。
    /// 同じ大きさのまま中身を潰し、更新日時を戻して指紋を保つ(直前コマが使える条件を揃える)。
    /// 映像に「穴」(サンプルの無い時間帯)がある mp4。0〜1 秒と 2〜3 秒にだけ映像があり、1〜2 秒は空。
    /// BC2-01 の素材(セグメント連結 mp4)と同じ構造で、穴の時刻は通常取得が失敗する。
    private func writeGapVideo(_ name: String = "gap.mp4") async throws -> URL {
        let src = try await writeVideo("gap-src.mp4")
        let asset = AVURLAsset(url: src)
        let track = try await asset.loadTracks(withMediaType: .video).first
        let vtrack = try XCTUnwrap(track)
        let comp = AVMutableComposition()
        let ct = try XCTUnwrap(comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid))
        try ct.insertTimeRange(CMTimeRange(start: .zero, duration: CMTime(seconds: 1, preferredTimescale: 600)), of: vtrack, at: .zero)
        try ct.insertTimeRange(CMTimeRange(start: CMTime(seconds: 1, preferredTimescale: 600), duration: CMTime(seconds: 1, preferredTimescale: 600)), of: vtrack, at: CMTime(seconds: 2, preferredTimescale: 600))
        let out = dir.appendingPathComponent(name)
        let session = try XCTUnwrap(AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetPassthrough))
        session.outputURL = out
        session.outputFileType = .mp4
        await session.export()
        XCTAssertEqual(session.status, .completed, "\(String(describing: session.error))")
        return out
    }

    func testFileWritingPathDoesNotSubstituteFrame() async throws {
        let url = try await writeGapVideo()
        let assets = RenderAssets()
        XCTAssertNotNil(assets.videoFrame(path: url.path, time: 0.5, fallbackToLastGood: true), "前提: 読めるうちは取れる")
        // 穴の時刻(1.5 秒)で通常取得が成功してしまう環境では、この区別は検証できない
        try XCTSkipIf(assets.generatorFrame(path: url.path, time: 1.5, exact: true) != nil,
                      "この環境では穴の時刻でも通常取得が成功するため、差し替えの区別を検証できない")
        XCTAssertNil(assets.videoFrame(path: url.path, time: 1.5),
                     "ファイルに書く経路: 失敗を別時刻のコマでごまかさない")
        XCTAssertNotNil(assets.videoFrame(path: url.path, time: 1.5, fallbackToLastGood: true),
                        "停止プレビュー経路: 同じ失敗でも直前の正常コマで受ける(真っ黒にしない)")
    }
}
