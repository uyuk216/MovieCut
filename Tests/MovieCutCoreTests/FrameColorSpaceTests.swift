import XCTest
import AVFoundation
@testable import MovieCutCore

/// M-1 回帰(ライン8): BT.601 タグ付き素材の色がずれないこと。
/// 601 素材は取り出した CGImage に色空間が付かず、描画時に再解釈されて
/// 緑 (0,253,0) が (63,251,0) になっていた(実測)。709 素材は対照として同じ検証をする。
final class FrameColorSpaceTests: XCTestCase {
    private func makeSolidGreenVideo(matrix: String, primaries: String, to url: URL) throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 320, AVVideoHeightKey: 180,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: primaries,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: matrix,
            ],
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 180,
        ])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, nil, &pb)
        let buf = try XCTUnwrap(pb)
        CVPixelBufferLockBaseAddress(buf, [])
        let basePtr = CVPixelBufferGetBaseAddress(buf)!
        let bpr = CVPixelBufferGetBytesPerRow(buf)
        for y in 0..<180 {
            for x in 0..<320 {
                let p = basePtr.advanced(by: y * bpr + x * 4)
                p.storeBytes(of: UInt8(0), as: UInt8.self)                 // B
                p.advanced(by: 1).storeBytes(of: UInt8(255), as: UInt8.self) // G
                p.advanced(by: 2).storeBytes(of: UInt8(0), as: UInt8.self)   // R
                p.advanced(by: 3).storeBytes(of: UInt8(255), as: UInt8.self) // A
            }
        }
        CVPixelBufferUnlockBaseAddress(buf, [])
        for i in 0..<30 {
            while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.005) }
            XCTAssertTrue(adaptor.append(buf, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 30)))
        }
        input.markAsFinished()
        let done = expectation(description: "finish writing")
        writer.finishWriting { done.fulfill() }
        wait(for: [done], timeout: 30)
        XCTAssertEqual(writer.status, .completed, "\(String(describing: writer.error))")
    }

    private func centerPixel(_ img: CGImage) -> (Int, Int, Int) {
        var px = [UInt8](repeating: 0, count: img.width * img.height * 4)
        let ctx = CGContext(data: &px, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: img.width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        let i = ((img.height / 2) * img.width + img.width / 2) * 4
        return (Int(px[i]), Int(px[i + 1]), Int(px[i + 2]))
    }

    /// 判定の単体検証(精査 R1): P3／BT.2020 など 601 以外のタグでは付け替えない。
    /// ICC 色空間は P3／2020 でも名前が nil になるため、判定は色タグで行う。
    func testTagDecision() {
        XCTAssertTrue(FrameColorSpace.isBT601(matrix: "ITU_R_601_4", primaries: "SMPTE_C"))
        XCTAssertTrue(FrameColorSpace.isBT601(matrix: "ITU_R_601_4", primaries: nil))
        XCTAssertTrue(FrameColorSpace.isBT601(matrix: nil, primaries: "SMPTE_C"))
        XCTAssertTrue(FrameColorSpace.isBT601(matrix: nil, primaries: "EBU_3213"))
        XCTAssertFalse(FrameColorSpace.isBT601(matrix: "ITU_R_709_2", primaries: "ITU_R_709_2"))
        XCTAssertFalse(FrameColorSpace.isBT601(matrix: "ITU_R_2020", primaries: "ITU_R_2020"))
        XCTAssertFalse(FrameColorSpace.isBT601(matrix: nil, primaries: "ITU_R_709_2"))
        XCTAssertFalse(FrameColorSpace.isBT601(matrix: nil, primaries: nil))
    }

    /// 601 でないフレームは、画像そのものが返る(付け替えで広色域を潰さない)。
    func testNon601FrameIsReturnedUntouched() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("m1r1-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("v2020.mp4")
        try makeSolidGreenVideo(matrix: AVVideoYCbCrMatrix_ITU_R_2020, primaries: AVVideoColorPrimaries_ITU_R_2020, to: url)
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        let raw = try gen.copyCGImage(at: CMTime(seconds: 0.5, preferredTimescale: 600), actualTime: nil)
        XCTAssertTrue(FrameColorSpace.normalized(raw, sourceTaggedBT601: false) === raw, "601 でなければ同じ画像を返す")
    }

    /// 呼び出し側の判定(ピクセルバッファの色タグ)が実データで正しく働くこと(再精査 Q5)。
    /// 順次読み・逆再生読みはこの判定を通して付け替えるかどうかを決める。
    func testBufferTagDecisionOnRealBuffers() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("m1q5-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func firstBuffer(_ url: URL) throws -> CVPixelBuffer {
            let asset = AVURLAsset(url: url)
            let track = try XCTUnwrap(asset.tracks(withMediaType: .video).first)
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            reader.add(output)
            XCTAssertTrue(reader.startReading())
            let sb = try XCTUnwrap(output.copyNextSampleBuffer())
            return try XCTUnwrap(CMSampleBufferGetImageBuffer(sb))
        }
        let u601 = dir.appendingPathComponent("a601.mp4")
        try makeSolidGreenVideo(matrix: AVVideoYCbCrMatrix_ITU_R_601_4, primaries: AVVideoColorPrimaries_SMPTE_C, to: u601)
        XCTAssertTrue(FrameColorSpace.bufferTaggedBT601(try firstBuffer(u601)), "601 素材のバッファは 601 と判定する")
        let u2020 = dir.appendingPathComponent("a2020.mp4")
        try makeSolidGreenVideo(matrix: AVVideoYCbCrMatrix_ITU_R_2020, primaries: AVVideoColorPrimaries_ITU_R_2020, to: u2020)
        XCTAssertFalse(FrameColorSpace.bufferTaggedBT601(try firstBuffer(u2020)), "2020 素材のバッファは 601 と判定しない")
        let u709 = dir.appendingPathComponent("a709.mp4")
        try makeSolidGreenVideo(matrix: AVVideoYCbCrMatrix_ITU_R_709_2, primaries: AVVideoColorPrimaries_ITU_R_709_2, to: u709)
        XCTAssertFalse(FrameColorSpace.bufferTaggedBT601(try firstBuffer(u709)), "709 素材のバッファは 601 と判定しない")
    }

    /// 無タグ素材では、形式記述側(プレビュー)とバッファ側(書き出し)の 601 判定が
    /// 一致すること。デコーダの既定は長辺 720 が境界(実測)。食い違うと経路で色がずれる。
    func testUntaggedPathsAgreeAcrossResolutions() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("m1agree-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func untaggedVideo(_ w: Int, _ h: Int) throws -> URL {
            let url = dir.appendingPathComponent("u\(w)x\(h).mp4")
            let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
                AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 8_000_000],
            ])
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
            writer.add(input); XCTAssertTrue(writer.startWriting()); writer.startSession(atSourceTime: .zero)
            while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.002) }
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
            let buf = try XCTUnwrap(pb)
            CVPixelBufferLockBaseAddress(buf, [])
            let base = CVPixelBufferGetBaseAddress(buf)!.assumingMemoryBound(to: UInt8.self)
            for j in 0..<(w * h * 4) { base[j] = 120 }
            CVPixelBufferUnlockBaseAddress(buf, [])
            XCTAssertTrue(adaptor.append(buf, withPresentationTime: .zero))
            input.markAsFinished()
            let sem = DispatchSemaphore(value: 0)
            writer.finishWriting { sem.signal() }
            XCTAssertEqual(sem.wait(timeout: .now() + 30), .success)
            return url
        }
        func bufferDecision(_ url: URL) throws -> Bool {
            let asset = AVURLAsset(url: url)
            let track = try XCTUnwrap(asset.tracks(withMediaType: .video).first)
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            reader.add(output); XCTAssertTrue(reader.startReading())
            let sb = try XCTUnwrap(output.copyNextSampleBuffer())
            return FrameColorSpace.bufferTaggedBT601(try XCTUnwrap(CMSampleBufferGetImageBuffer(sb)))
        }
        for (w, h, expected) in [(320, 180, true), (704, 396, true), (720, 480, false), (854, 480, false), (640, 720, false), (1280, 720, false)] {
            let url = try untaggedVideo(w, h)
            let asset = AVURLAsset(url: url)
            XCTAssertEqual(RenderAssets.assetTaggedBT601(asset), expected, "\(w)x\(h) の形式記述側の判定")
            XCTAssertEqual(try bufferDecision(url), expected, "\(w)x\(h) のバッファ側の判定と一致する")
        }
    }

    func testBT601TaggedSourceKeepsItsColors() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("m1-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for (name, matrix, primaries) in [
            ("v601", AVVideoYCbCrMatrix_ITU_R_601_4, AVVideoColorPrimaries_SMPTE_C),
            ("v709", AVVideoYCbCrMatrix_ITU_R_709_2, AVVideoColorPrimaries_ITU_R_709_2),
        ] {
            let url = dir.appendingPathComponent("\(name).mp4")
            try makeSolidGreenVideo(matrix: matrix, primaries: primaries, to: url)
            // 書き出し経路(順次読み)
            let seq = SequentialVideoFrames(url: url) { _ in nil }
            let f1 = try XCTUnwrap(seq.frame(at: 0.5), "\(name) sequential")
            let p1 = centerPixel(f1)
            XCTAssertLessThanOrEqual(p1.0, 24, "\(name) sequential 緑の赤成分が小さい: \(p1)")
            XCTAssertGreaterThanOrEqual(p1.1, 240, "\(name) sequential 緑: \(p1)")
            XCTAssertLessThanOrEqual(p1.2, 24, "\(name) sequential 緑の青成分が小さい: \(p1)")
            // プレビュー経路(generator)
            let ra = RenderAssets()
            let f2 = try XCTUnwrap(ra.generatorFrame(path: url.path, time: 0.5, exact: true), "\(name) generator")
            let p2 = centerPixel(f2)
            XCTAssertLessThanOrEqual(p2.0, 24, "\(name) generator 緑の赤成分が小さい: \(p2)")
            XCTAssertGreaterThanOrEqual(p2.1, 240, "\(name) generator 緑: \(p2)")
            XCTAssertLessThanOrEqual(p2.2, 24, "\(name) generator 緑の青成分が小さい: \(p2)")
        }
    }
}
