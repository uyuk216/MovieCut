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

    /// BC2-01: 停止コマの取得に失敗しても、直前の正常コマで受けて真っ黒にしない。
    /// 書き出し向け(generatorFrame の既定)では違う時刻のコマを差し替えない。
    func testFailedStoppedFrameFallsBackToLastGoodFrame() async throws {
        let url = try await writeVideo()
        let assets = RenderAssets()
        XCTAssertNotNil(assets.videoFrame(path: url.path, time: 0.5), "前提: 読めるうちは取れる")
        // ファイルを壊れた中身に差し替える(削除だと開いている generator が読み続けてしまうため)。
        // 「読めなかった」記録が無い状態での差し替えなので、直前コマの受け皿は消えない。
        try Data("not a video".utf8).write(to: url)
        XCTAssertNotNil(assets.videoFrame(path: url.path, time: 1.5),
                        "素材が読めなくなっても、停止プレビューは直前の正常コマを返す(真っ黒にしない)")
        XCTAssertNil(assets.generatorFrame(path: url.path, time: 1.5),
                     "書き出し経路では失敗を nil のまま返す(違う時刻のコマでごまかさない)")
    }
}
