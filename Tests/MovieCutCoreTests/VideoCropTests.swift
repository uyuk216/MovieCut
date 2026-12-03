import XCTest
import AVFoundation
@testable import MovieCutCore

/// X2 動画の区間切り出し: 範囲の解決(クランプ・エラー)、指定どおりの長さ・中身・音声のファイルができること、上書きしないこと。
final class VideoCropTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("videocrop-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    // MARK: 範囲の解決

    func testResolveKeepsInRange() throws {
        let r = try VideoCrop.resolve(start: 1, end: 2.5, sourceDuration: 4)
        XCTAssertEqual(r.start, 1); XCTAssertEqual(r.end, 2.5); XCTAssertFalse(r.clamped)
    }

    func testResolveClampsToSource() throws {
        let a = try VideoCrop.resolve(start: -1, end: 2, sourceDuration: 4)
        XCTAssertEqual(a.start, 0); XCTAssertEqual(a.end, 2); XCTAssertTrue(a.clamped)
        let b = try VideoCrop.resolve(start: 3, end: 99, sourceDuration: 4)
        XCTAssertEqual(b.start, 3); XCTAssertEqual(b.end, 4); XCTAssertTrue(b.clamped)
        let c = try VideoCrop.resolve(start: -5, end: 50, sourceDuration: 4)
        XCTAssertEqual(c.start, 0); XCTAssertEqual(c.end, 4); XCTAssertTrue(c.clamped, "素材より広い指定は素材全体")
    }

    func testResolveErrors() {
        XCTAssertThrowsError(try VideoCrop.resolve(start: 2, end: 1, sourceDuration: 4)) { XCTAssertEqual($0 as? VideoCrop.CropError, .reversedRange) }
        XCTAssertThrowsError(try VideoCrop.resolve(start: 2, end: 2, sourceDuration: 4)) { XCTAssertEqual($0 as? VideoCrop.CropError, .emptyRange) }
        XCTAssertThrowsError(try VideoCrop.resolve(start: .nan, end: 2, sourceDuration: 4)) { XCTAssertEqual($0 as? VideoCrop.CropError, .invalidRange) }
        XCTAssertThrowsError(try VideoCrop.resolve(start: 0, end: .infinity, sourceDuration: 4)) { XCTAssertEqual($0 as? VideoCrop.CropError, .invalidRange) }
        XCTAssertThrowsError(try VideoCrop.resolve(start: 5, end: 6, sourceDuration: 4)) { XCTAssertEqual($0 as? VideoCrop.CropError, .outOfBounds) }
        XCTAssertThrowsError(try VideoCrop.resolve(start: -3, end: -1, sourceDuration: 4)) { XCTAssertEqual($0 as? VideoCrop.CropError, .outOfBounds) }
        XCTAssertThrowsError(try VideoCrop.resolve(start: 3.999, end: 5, sourceDuration: 4)) { XCTAssertEqual($0 as? VideoCrop.CropError, .outOfBounds) }
    }

    // MARK: 合成素材

    /// 4 秒・10 fps・160x90。秒ごとに色が違う(0 秒=赤 / 1=緑 / 2=青 / 3=黄)。音声つきなら 440Hz の音を最初の 2 秒だけ鳴らす(あとは無音)。
    /// `keyInterval` は H.264 のキーフレーム間隔(コマ数)。
    func makeVideo(_ name: String = "src.mov", audio: Bool = false, keyInterval: Int = 10, codec: AVVideoCodecType = .h264) async throws -> URL {
        let url = dir.appendingPathComponent(name)
        let w = 160, h = 90, fps = 10, seconds = 4
        let writer = try AVAssetWriter(outputURL: url, fileType: name.hasSuffix(".mp4") ? .mp4 : .mov)
        let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: codec, AVVideoWidthKey: w, AVVideoHeightKey: h]
            .merging(codec == .h264 ? [AVVideoCompressionPropertiesKey: [AVVideoMaxKeyFrameIntervalKey: keyInterval, AVVideoAllowFrameReorderingKey: false]] : [:]) { a, _ in a })
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vIn, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
        writer.add(vIn)
        writer.startWriting(); writer.startSession(atSourceTime: .zero)
        let colors: [(UInt8, UInt8, UInt8)] = [(220, 40, 40), (40, 200, 60), (50, 70, 230), (230, 210, 40)]
        for f in 0..<(fps * seconds) {
            while !vIn.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            var pb: CVPixelBuffer?
            CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, nil, &pb)
            let buf = try XCTUnwrap(pb)
            CVPixelBufferLockBaseAddress(buf, [])
            let base = CVPixelBufferGetBaseAddress(buf)!.assumingMemoryBound(to: UInt8.self)
            let bpr = CVPixelBufferGetBytesPerRow(buf)
            let col = colors[(f / fps) % colors.count]
            for y in 0..<h { for x in 0..<w { let o = y * bpr + x * 4; base[o] = col.2; base[o + 1] = col.1; base[o + 2] = col.0; base[o + 3] = 255 } }
            CVPixelBufferUnlockBaseAddress(buf, [])
            adaptor.append(buf, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps)))
        }
        vIn.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed, "\(String(describing: writer.error))")
        guard audio else { return url }
        // 音声つきにする: 440Hz の WAV(0〜2 秒だけ鳴らし、あとは無音)を映像と合わせて、再エンコードなしで mov に書き出す
        let wav = dir.appendingPathComponent("tone.wav")
        try writeTone(wav, rate: 44100, seconds: seconds)
        let comp = AVMutableComposition()
        let videoAsset = AVURLAsset(url: url), toneAsset = AVURLAsset(url: wav)
        let vTrack = try await videoAsset.loadTracks(withMediaType: .video)[0]
        let aTrack = try await toneAsset.loadTracks(withMediaType: .audio)[0]
        let full = CMTimeRange(start: .zero, duration: CMTime(seconds: Double(seconds), preferredTimescale: 600))
        try comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!.insertTimeRange(full, of: vTrack, at: .zero)
        try comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!.insertTimeRange(full, of: aTrack, at: .zero)
        let withAudio = dir.appendingPathComponent("a-" + name.replacingOccurrences(of: ".mp4", with: ".mov"))
        let session = try XCTUnwrap(AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetPassthrough))
        session.outputURL = withAudio; session.outputFileType = .mov
        await session.export()
        XCTAssertEqual(session.status, .completed, "\(String(describing: session.error))")
        return withAudio
    }

    private func writeTone(_ url: URL, rate: Int, seconds: Int) throws {
        var data = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; data.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; data.append(Data(bytes: &x, count: 2)) }
        let frames = rate * seconds
        data.append("RIFF".data(using: .ascii)!); u32(UInt32(36 + frames * 2)); data.append("WAVE".data(using: .ascii)!)
        data.append("fmt ".data(using: .ascii)!); u32(16); u16(1); u16(1); u32(UInt32(rate)); u32(UInt32(rate * 2)); u16(2); u16(16)
        data.append("data".data(using: .ascii)!); u32(UInt32(frames * 2))
        for i in 0..<frames {
            let v = i < rate * 2 ? Int16(12000 * sin(2 * .pi * 440 * Double(i) / Double(rate))) : 0
            u16(UInt16(bitPattern: v))
        }
        try data.write(to: url)
    }

    /// 指定時刻(素材の秒)の映像フレームの中央の画素 (R, G, B)。
    func centerColor(_ url: URL, at t: Double) throws -> (Int, Int, Int) {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
        gen.appliesPreferredTrackTransform = true
        let img = try gen.copyCGImage(at: CMTime(seconds: t, preferredTimescale: 600), actualTime: nil)
        var data = [UInt8](repeating: 0, count: img.width * img.height * 4)
        let ctx = CGContext(data: &data, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: img.width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        let o = ((img.height / 2) * img.width + img.width / 2) * 4
        return (Int(data[o]), Int(data[o + 1]), Int(data[o + 2]))
    }

    /// 音声の RMS を [from, to) 秒で測る。
    func audioRMS(_ url: URL, from: Double, to: Double) async throws -> Double {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        let track = try XCTUnwrap(tracks.first)
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 600), end: CMTime(seconds: to, preferredTimescale: 600))
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false, AVNumberOfChannelsKey: 1])
        reader.add(out); reader.startReading()
        var sum = 0.0, n = 0.0
        while let sb = out.copyNextSampleBuffer(), let bb = CMSampleBufferGetDataBuffer(sb) {
            var len = 0; var ptr: UnsafeMutablePointer<Int8>?
            CMBlockBufferGetDataPointer(bb, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &len, dataPointerOut: &ptr)
            let p = UnsafeRawPointer(ptr!).bindMemory(to: Int16.self, capacity: len / 2)
            for i in 0..<(len / 2) { let v = Double(p[i]) / 32768; sum += v * v; n += 1 }
        }
        return n > 0 ? (sum / n).squareRoot() : 0
    }

    // MARK: 書き出し

    func testExportLengthAndContent() async throws {
        let src = try await makeVideo(keyInterval: 1)     // 全コマがキーフレーム
        let out = dir.appendingPathComponent("out", isDirectory: true)
        let r = try await VideoCrop.export(source: src, start: 1, end: 3, to: out)
        XCTAssertTrue(FileManager.default.fileExists(atPath: r.url.path))
        XCTAssertEqual(r.start, 1); XCTAssertEqual(r.end, 3); XCTAssertFalse(r.clamped)
        XCTAssertTrue(r.passthrough, "H.264 の mov はパススルーで切れる")
        XCTAssertEqual(r.url.pathExtension, "mov")
        let d = try await AVURLAsset(url: r.url).load(.duration).seconds
        XCTAssertEqual(d, 2.0, accuracy: 0.11, "指定した区間の長さ")
        // 中身: 区間の頭は緑(1〜2 秒)、後半は青(2〜3 秒)
        let c0 = try centerColor(r.url, at: 0.2), c1 = try centerColor(r.url, at: 1.5)
        XCTAssertGreaterThan(c0.1, c0.0 + 80, "頭は緑: \(c0)")
        XCTAssertGreaterThan(c1.2, c1.0 + 80, "後半は青: \(c1)")
    }

    func testExportKeepsOriginalAndNeverOverwrites() async throws {
        let src = try await makeVideo(keyInterval: 1)
        let before = try Data(contentsOf: src)
        let out = dir.appendingPathComponent("out", isDirectory: true)
        let a = try await VideoCrop.export(source: src, start: 0, end: 1, to: out)
        let b = try await VideoCrop.export(source: src, start: 0, end: 1, to: out)
        XCTAssertNotEqual(a.url, b.url)
        XCTAssertTrue(b.url.lastPathComponent.contains("-2"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: a.url.path))
        XCTAssertEqual(try Data(contentsOf: src), before, "元の素材は変わらない")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: out.path).filter { $0.hasPrefix(".part") }
        XCTAssertTrue(leftovers.isEmpty, "途中のファイルは残さない")
    }

    func testExportClampsToSourceDuration() async throws {
        let src = try await makeVideo(keyInterval: 1)
        let out = dir.appendingPathComponent("out", isDirectory: true)
        let r = try await VideoCrop.export(source: src, start: 3, end: 99, to: out)
        XCTAssertTrue(r.clamped)
        let total = try await AVURLAsset(url: src).load(.duration).seconds
        XCTAssertEqual(r.end, total, accuracy: 0.001)
        let d = try await AVURLAsset(url: r.url).load(.duration).seconds
        XCTAssertEqual(d, 1.0, accuracy: 0.11)
    }

    func testExportErrorsLeaveNothing() async throws {
        let src = try await makeVideo(keyInterval: 1)
        let out = dir.appendingPathComponent("out", isDirectory: true)
        for (s, e, err) in [(2.0, 1.0, VideoCrop.CropError.reversedRange), (2.0, 2.0, .emptyRange), (9.0, 10.0, .outOfBounds)] {
            do { _ = try await VideoCrop.export(source: src, start: s, end: e, to: out); XCTFail("エラーになるはず") }
            catch { XCTAssertEqual(error as? VideoCrop.CropError, err) }
        }
        let files = (try? FileManager.default.contentsOfDirectory(atPath: out.path)) ?? []
        XCTAssertTrue(files.isEmpty, "エラーのときはファイルを作らない: \(files)")
    }

    func testExportMissingSourceFails() async {
        do { _ = try await VideoCrop.export(source: dir.appendingPathComponent("none.mov"), start: 0, end: 1, to: dir.appendingPathComponent("o")); XCTFail() }
        catch { XCTAssertEqual(error as? VideoCrop.CropError, .cannotLoad) }
    }

    func testExportIncludesAudioForTheSameSection() async throws {
        let src = try await makeVideo(audio: true, keyInterval: 1)
        let out = dir.appendingPathComponent("out", isDirectory: true)
        // 1.5〜3.5 秒: 音は最初の 0.5 秒(素材 1.5〜2 秒)だけ鳴り、あとは無音
        let r = try await VideoCrop.export(source: src, start: 1.5, end: 3.5, to: out)
        let asset = AVURLAsset(url: r.url)
        let aTracks = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertFalse(aTracks.isEmpty, "音声トラックが入る")
        let loud = try await audioRMS(r.url, from: 0.05, to: 0.45), quiet = try await audioRMS(r.url, from: 0.7, to: 1.9)
        XCTAssertGreaterThan(loud, 0.1, "区間の頭(素材 1.5〜2 秒)は鳴っている")
        XCTAssertLessThan(quiet, 0.02, "それ以降(素材 2 秒〜)は無音")
    }

    func testPassthroughWithSparseKeyframesStartsAtRequestedTime() async throws {
        // キーフレームが先頭の 1 つだけ(10fps・間隔 100 コマ)の素材を 2.0 秒から切る
        let src = try await makeVideo("sparse.mp4", keyInterval: 100)
        let out = dir.appendingPathComponent("out", isDirectory: true)
        let r = try await VideoCrop.export(source: src, start: 2.0, end: 3.5, to: out)
        let d = try await AVURLAsset(url: r.url).load(.duration).seconds
        XCTAssertTrue(r.passthrough, "疎なキーフレームでもパススルーで書ける")
        XCTAssertEqual(d, 1.5, accuracy: 0.15)
        let c = try centerColor(r.url, at: 0.05)
        XCTAssertGreaterThan(c.2, c.0 + 80, "頭のコマは 2 秒目の色(青): \(c)")
    }

    func testFallsBackToReencodeWhenPassthroughCannotBeWritten() async throws {
        // ProRes は mp4 コンテナに入らない。中身が ProRes の .mov を .m4v の名前にして、パススルー(mp4)を失敗させる
        let mov = try await makeVideo("prores.mov", codec: .proRes422)
        let src = dir.appendingPathComponent("prores.m4v")
        try FileManager.default.moveItem(at: mov, to: src)
        let out = dir.appendingPathComponent("out", isDirectory: true)
        let r = try await VideoCrop.export(source: src, start: 1.0, end: 3.0, to: out)
        XCTAssertFalse(r.passthrough, "再エンコードに落ちる")
        XCTAssertEqual(r.url.pathExtension, "mp4")
        let d = try await AVURLAsset(url: r.url).load(.duration).seconds
        XCTAssertEqual(d, 2.0, accuracy: 0.15, "指定した区間の長さ")
        let c0 = try centerColor(r.url, at: 0.2), c1 = try centerColor(r.url, at: 1.5)
        XCTAssertGreaterThan(c0.1, c0.0 + 80, "頭は緑: \(c0)")
        XCTAssertGreaterThan(c1.2, c1.0 + 80, "後半は青: \(c1)")
        let files = try FileManager.default.contentsOfDirectory(atPath: out.path)
        XCTAssertEqual(files.count, 1, "途中のファイルは残さない: \(files)")
    }
}
