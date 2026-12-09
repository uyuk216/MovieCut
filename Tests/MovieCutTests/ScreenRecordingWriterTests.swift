import XCTest
import AVFoundation
import CoreMedia
import CoreVideo
@testable import MovieCut
@testable import MovieCutCore

/// RecordingFileWriter の実ファイル検証(TCC 不要の合成サンプル経路)。
/// 一時停止の PTS 詰め・マイク別トラック・カメラ小窓合成が、実際に読める .mov になるかを見る。
final class ScreenRecordingWriterTests: XCTestCase {

    private func pixelBuffer(width: Int, height: Int, red: UInt8, green: UInt8, blue: UInt8) -> CVPixelBuffer {
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &pb)
        let buf = pb!
        CVPixelBufferLockBaseAddress(buf, [])
        let base = CVPixelBufferGetBaseAddress(buf)!
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buf)
        for y in 0..<height {
            let row = base.advanced(by: y * bytesPerRow).assumingMemoryBound(to: UInt8.self)
            for x in 0..<width {
                row[x * 4 + 0] = blue; row[x * 4 + 1] = green; row[x * 4 + 2] = red; row[x * 4 + 3] = 255
            }
        }
        CVPixelBufferUnlockBaseAddress(buf, [])
        return buf
    }

    private func videoSample(_ pb: CVPixelBuffer, pts: Double, duration: Double = 0.1) -> CMSampleBuffer {
        var desc: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pb, formatDescriptionOut: &desc)
        var timing = CMSampleTimingInfo(duration: CMTime(seconds: duration, preferredTimescale: 600),
                                        presentationTimeStamp: CMTime(seconds: pts, preferredTimescale: 600),
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateForImageBuffer(allocator: nil, imageBuffer: pb, dataReady: true, makeDataReadyCallback: nil, refcon: nil, formatDescription: desc!, sampleTiming: &timing, sampleBufferOut: &sample)
        return sample!
    }

    private func audioSample(pts: Double, channels: Int, frames: Int = 4800) -> CMSampleBuffer {
        var asbd = AudioStreamBasicDescription(mSampleRate: 48000, mFormatID: kAudioFormatLinearPCM,
                                               mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
                                               mBytesPerPacket: UInt32(2 * channels), mFramesPerPacket: 1,
                                               mBytesPerFrame: UInt32(2 * channels), mChannelsPerFrame: UInt32(channels),
                                               mBitsPerChannel: 16, mReserved: 0)
        var desc: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &desc)
        let byteCount = frames * 2 * channels
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: byteCount, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: byteCount, flags: 0, blockBufferOut: &block)
        CMBlockBufferFillDataBytes(with: 0, blockBuffer: block!, offsetIntoDestination: 0, dataLength: byteCount)
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48000),
                                        presentationTimeStamp: CMTime(seconds: pts, preferredTimescale: 48000), decodeTimeStamp: .invalid)
        var sizes = [Int](repeating: 2 * channels, count: frames)
        var timed: CMSampleBuffer?
        CMSampleBufferCreate(allocator: nil, dataBuffer: block, dataReady: true, makeDataReadyCallback: nil, refcon: nil, formatDescription: desc, sampleCount: frames, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: frames, sampleSizeArray: &sizes, sampleBufferOut: &timed)
        return timed!
    }

    func testWriterProducesPlayableMovWithPauseCompactionMicTrackAndCameraOverlay() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("recwriter-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("test.mov")
        let cameraPB = pixelBuffer(width: 160, height: 120, red: 255, green: 0, blue: 0)
        let writer = try RecordingFileWriter(outputURL: url, width: 320, height: 240,
                                             includeAudio: true, includeMicrophone: true,
                                             cameraOverlay: .bottomRight, cameraProvider: { cameraPB })
        let screenPB = pixelBuffer(width: 320, height: 240, red: 0, green: 0, blue: 255)
        // 0.0〜0.5 を書く
        for i in 0...5 {
            Thread.sleep(forTimeInterval: 0.03)
            writer.appendVideo(videoSample(screenPB, pts: Double(i) * 0.1))
            writer.appendAudio(audioSample(pts: Double(i) * 0.1, channels: 2))
            writer.appendMicrophone(audioSample(pts: Double(i) * 0.1, channels: 1))
        }
        writer.pause()
        // 一時停止中(元PTS 0.6〜2.9)は破棄される
        for i in 6...29 {
            Thread.sleep(forTimeInterval: 0.01)
            writer.appendVideo(videoSample(screenPB, pts: Double(i) * 0.1))
        }
        writer.resume()
        // 再開後: 元PTS 3.0 は 0.6 へ詰まる。3.0〜3.5 を書く
        for i in 30...35 {
            Thread.sleep(forTimeInterval: 0.03)
            writer.appendVideo(videoSample(screenPB, pts: Double(i) * 0.1))
            writer.appendAudio(audioSample(pts: Double(i) * 0.1, channels: 2))
            writer.appendMicrophone(audioSample(pts: Double(i) * 0.1, channels: 1))
        }
        // writer キューを流してから終える
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in writer.queue.async { c.resume() } }
        try await writer.finish()

        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        // 全長は約 1.2 秒(0〜0.6 + 0.6〜1.2)。一時停止区間 2.4 秒が入っていないこと
        XCTAssertGreaterThan(duration, 0.8, "duration=\(duration)")
        XCTAssertLessThan(duration, 1.6, "一時停止区間が詰まっていない: duration=\(duration)")
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        XCTAssertEqual(videoTracks.count, 1)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(audioTracks.count, 2, "システム音声+マイクの2トラックのはず: \(audioTracks.count)")
        if let track = videoTracks.first {
            let size = try await track.load(.naturalSize)
            XCTAssertEqual(size.width, 320); XCTAssertEqual(size.height, 240)
        }
        // カメラ小窓: 右下の画素が赤寄りのはず
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        let cg = try gen.copyCGImage(at: CMTime(seconds: 0.3, preferredTimescale: 600), actualTime: nil)
        XCTAssertEqual(cg.width, 320); XCTAssertEqual(cg.height, 240)
        var pixels = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
        let ctx = CGContext(data: &pixels, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: cg.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        // CGContext は左上原点で描くので、右下小窓の中心付近 (x=280, y=200)
        let idx = (200 * cg.width + 280) * 4
        let r = pixels[idx], b = pixels[idx + 2]
        XCTAssertGreaterThan(r, 120, "小窓(赤)が合成されていない: r=\(r) b=\(b)")
        XCTAssertLessThan(b, 120, "小窓(赤)が合成されていない: r=\(r) b=\(b)")
    }
}
