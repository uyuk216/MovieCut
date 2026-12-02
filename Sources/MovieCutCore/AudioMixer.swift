import Foundation
import AVFoundation
import CoreMedia
import CoreAudio

// MARK: - エラー

public enum AudioMixerError: LocalizedError {
    case cannotRead(path: String, underlying: Error?)
    case cannotWrite(url: URL, underlying: Error?)

    public var errorDescription: String? {
        switch self {
        case .cannotRead(let path, let e):
            return "音声素材を読み込めませんでした: \(path)" + (e.map { "(\($0.localizedDescription))" } ?? "")
        case .cannotWrite(let url, let e):
            return "音声ミックスを書き出せませんでした: \(url.lastPathComponent)" + (e.map { "(\($0.localizedDescription))" } ?? "")
        }
    }
}

// MARK: - 音声ソース(1クリップぶん、順番に読む)

/// 48 kHz ステレオ Float32(左右別)で、先頭から順番に取り出せる音声。
protocol PCMSource: AnyObject {
    /// 最大 frames フレームを left / right に書く。返り値は書いたフレーム数(終端では frames 未満)。
    func read(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) -> Int
}

/// 素材のチャンネル数のまま、役割(レイアウト)つきで読める音声ソース(5.1 書き出し専用。ラウンド5 Phase B)。
/// `PCMSource` の `read(left:right:frames:)`(ステレオ読み)とは独立で、既存の準拠型・既存の経路には影響しない。
protocol MultiPCMSource: PCMSource {
    /// 素材のチャンネル数(`readMulti` が書くチャンネル数)。
    var multiChannelCount: Int { get }
    /// チャンネルごとの役割(長さ = `multiChannelCount`。サンプルの並びはこの順)。
    var multiChannelRoles: [AudioChannelRole] { get }
    /// 最大 frames フレームを、チャンネルごとのバッファ(`buffers[c]` の先頭から)へ書く。返り値は書いたフレーム数。
    func readMulti(into buffers: [UnsafeMutablePointer<Float>], frames: Int) -> Int
}

private let mixSampleRate = 48000.0

/// AVAudioFile(WAV / MP3 / M4A / CAF など)から読む。サンプルレート違いは AVAudioConverter、チャンネル数はここで揃える(モノ → 左右同じ)。
/// 3ch 以上は `MultichannelDownmix` の係数でステレオへ落とす(従来は ch0/ch1 だけを拾い、センター等を黙って捨てていた)。
/// レート違い+3ch 以上では順序を入れ替え、素材レートのまま先にダウンミックスしてからステレオでリサンプルする
/// (理由は `init` のコメント参照。ダウンミックスもリサンプルも線形なので、順序を入れ替えても結果は等しい)。
final class FilePCMSource: PCMSource {
    private static let chunk: AVAudioFrameCount = 16384
    private let file: AVAudioFile
    private var converter: AVAudioConverter?
    private let inBuf: AVAudioPCMBuffer
    private let outBuf: AVAudioPCMBuffer
    /// リサンプル前にダウンミックスしたステレオ(素材レート)をコンバータへ渡す中間バッファ。
    /// 3ch 以上かつレート違いのときだけ使う。それ以外は nil で、従来の経路のまま。
    private let midBuf: AVAudioPCMBuffer?
    private var outCount = 0
    private var outPos = 0
    private var inputEOF = false
    private var finished = false
    /// チャンネルごとのステレオ係数(素材のチャンネル数分。1〜2ch は恒等/複製で従来と一致)。
    private let weights: [(l: Float, r: Float)]

    init(url: URL, offset: Double, channelMode: SourceChannelMode = .downmix) throws {
        file = try AVAudioFile(forReading: url)
        let inFmt = file.processingFormat
        weights = MultichannelDownmix.stereoWeights(channelCount: Int(inFmt.channelCount), mode: channelMode)
        let pos = AVAudioFramePosition(max(0, offset) * inFmt.sampleRate)
        if pos >= file.length { finished = true } else { file.framePosition = pos }
        guard let ib = AVAudioPCMBuffer(pcmFormat: inFmt, frameCapacity: Self.chunk) else {
            throw AudioMixerError.cannotRead(path: url.path, underlying: nil)
        }
        inBuf = ib
        if abs(inFmt.sampleRate - mixSampleRate) > 0.5 {
            if inFmt.channelCount > 2 {
                // 3ch 以上をそのまま AVAudioConverter に通すと、変換後の 3ch 目以降が 0 になって
                // 最初の 2ch しか残らない(2026-11-20 の Mac 対象テストで確定: 24 kHz の 5.1ch DC
                // [0.42, -0.36, 0.30, 0.12, 0.24, -0.24] が、期待値 0.8018 / -0.3176 ではなく
                // ch0/ch1 だけの 0.4200 / -0.3600 になった。無音の混入・チャンネル順の入れ替わり・
                // インターリーブされた単一ストリームとしての補間ではこの数値を再現できない)。
                // 出力フォーマットをチャンネル数だけで作る(レイアウトを持たない)多チャンネル変換が
                // 経路として信用できないため、多チャンネルはコンバータに渡さない。
                // 先に素材レートでダウンミックスし、実績のあるステレオ変換(44.1 kHz ステレオ等で
                // 既存テスト通過)だけを通す。ダウンミックス(サンプルごとの線形結合)もリサンプル
                // (チャンネルごとに同じ線形フィルタ)も線形なので順序の入れ替えは等価で、
                // DC でも期待値はそのまま一致する。
                guard let midFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: inFmt.sampleRate, channels: 2, interleaved: false),
                      let outFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: mixSampleRate, channels: 2, interleaved: false),
                      let conv = AVAudioConverter(from: midFmt, to: outFmt),
                      let mb = AVAudioPCMBuffer(pcmFormat: midFmt, frameCapacity: Self.chunk),
                      // 1 塊ぶんの入力から出る出力が入り切る大きさにする(WhisperAudioConverter と同じ見積もり)
                      let ob = AVAudioPCMBuffer(pcmFormat: outFmt, frameCapacity: AVAudioFrameCount((Double(Self.chunk) * mixSampleRate / inFmt.sampleRate).rounded(.up)) + 1024) else {
                    throw AudioMixerError.cannotRead(path: url.path, underlying: nil)
                }
                converter = conv
                midBuf = mb
                outBuf = ob
            } else {
                guard let outFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: mixSampleRate, channels: inFmt.channelCount, interleaved: false),
                      let conv = AVAudioConverter(from: inFmt, to: outFmt),
                      let ob = AVAudioPCMBuffer(pcmFormat: outFmt, frameCapacity: Self.chunk) else {
                    throw AudioMixerError.cannotRead(path: url.path, underlying: nil)
                }
                converter = conv
                midBuf = nil
                outBuf = ob
            }
        } else {
            midBuf = nil
            outBuf = ib
        }
    }

    /// inBuf(素材のチャンネル数)を `weights` でステレオへ落として dst(素材レート・2ch)へ書く。
    /// リサンプル前段専用。係数 0 のチャンネル(LFE 等)は飛ばす。
    private func downmixIntoStereo(_ src: AVAudioPCMBuffer, into dst: AVAudioPCMBuffer) {
        let frames = Int(src.frameLength)
        dst.frameLength = src.frameLength
        guard frames > 0, let sCh = src.floatChannelData, let dCh = dst.floatChannelData else { return }
        let sStride = src.stride, dStride = dst.stride
        for k in 0..<frames { dCh[0][k * dStride] = 0; dCh[1][k * dStride] = 0 }
        for c in 0..<min(Int(src.format.channelCount), weights.count) {
            let (wl, wr) = (weights[c].l, weights[c].r)
            if wl == 0 && wr == 0 { continue }
            let s = sCh[c]
            for k in 0..<frames {
                let v = s[k * sStride]
                dCh[0][k * dStride] += v * wl
                dCh[1][k * dStride] += v * wr
            }
        }
    }

    /// outBuf を次の塊で満たす。もう無ければ false。
    private func refill() -> Bool {
        if finished { return false }
        outPos = 0; outCount = 0
        guard let conv = converter else {
            do { try file.read(into: inBuf, frameCount: Self.chunk) } catch { finished = true; return false }
            outCount = Int(inBuf.frameLength)
            if outCount == 0 { finished = true; return false }
            return true
        }
        var err: NSError?
        let st = conv.convert(to: outBuf, error: &err) { [self] _, status in
            if inputEOF { status.pointee = .endOfStream; return nil }
            do { try file.read(into: inBuf, frameCount: Self.chunk) } catch { inputEOF = true; status.pointee = .endOfStream; return nil }
            if inBuf.frameLength == 0 { inputEOF = true; status.pointee = .endOfStream; return nil }
            status.pointee = .haveData
            // 3ch 以上は素材のまま渡さず、先にダウンミックスしたステレオ(midBuf)を渡す(init 参照)。
            // この経路では outBuf もステレオなので、read() は係数を二重に掛けず速い道でそのまま出す。
            if let mb = midBuf {
                downmixIntoStereo(inBuf, into: mb)
                return mb
            }
            return inBuf
        }
        outCount = Int(outBuf.frameLength)
        if st == .endOfStream || st == .error { finished = true }
        return outCount > 0
    }

    func read(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) -> Int {
        var done = 0
        while done < frames {
            if outPos >= outCount, !refill() { break }
            guard let ch = outBuf.floatChannelData else { break }
            let nch = Int(outBuf.format.channelCount)
            let n = min(frames - done, outCount - outPos)
            if nch <= 2 {
                // モノラル/ステレオは従来とビット同一の速い道
                let l = ch[0] + outPos, r = nch >= 2 ? ch[1] + outPos : ch[0] + outPos
                (left + done).update(from: l, count: n)
                (right + done).update(from: r, count: n)
            } else {
                // マルチチャンネル: 全チャンネルに係数を掛けて足す(LFE は係数 0)
                for k in 0..<n { left[done + k] = 0; right[done + k] = 0 }
                for c in 0..<min(nch, weights.count) {
                    let (wl, wr) = (weights[c].l, weights[c].r)
                    if wl == 0 && wr == 0 { continue }
                    let src = ch[c] + outPos
                    for k in 0..<n {
                        left[done + k] += src[k] * wl
                        right[done + k] += src[k] * wr
                    }
                }
            }
            outPos += n; done += n
        }
        return done
    }
}

/// AVAssetReader から読む(動画の音声トラックなど)。
/// 既定(ダウンミックス)は出力側で 48 kHz / 2ch の Float32 インターリーブに変換させる
/// (チャンネルの並び・レイアウトを知っている AVFoundation 側に落としてもらう)。
/// チャンネル選択(`channelMode != .downmix`)を指定したときだけ、素材のチャンネル数のまま読んで
/// `MultichannelDownmix` の係数で自前で選ぶ。この経路は素材のレイアウト順(AAC 5.1 は C L R Ls Rs LFE)で
/// 返ってくるので、並びは位置前提(WAV 順)ではなくトラックの AudioChannelLayout から決める
/// (取れなければ位置前提にフォールバック。docs/マルチチャンネル音声.md)。
final class AssetPCMSource: MultiPCMSource {
    private let reader: AVAssetReader
    private let output: AVAssetReaderTrackOutput
    private let rangeStart: Double
    private var pending: [Float] = []   // インターリーブ(チャンネル数分ずつ)
    private var pendingPos = 0          // フレーム単位
    private var leadFrames = 0          // 最初のバッファまでの無音(フレーム)
    private var started = false
    private var ended = false
    /// 読み取るチャンネル数(既定の経路は 2、選択時は素材のチャンネル数)。
    private let channels: Int
    /// チャンネルごとのステレオ係数(`channels` 分。2ch 経路は恒等)。
    private let weights: [(l: Float, r: Float)]
    /// チャンネルごとの役割(`channels` 分。5.1 書き出しの `readMulti` 用。レイアウトが取れなければ位置前提)。
    private let roles: [AudioChannelRole]

    /// 素材トラックのチャンネル数(形式記述の ASBD から。分からなければ nil)。
    private static func nativeChannelCount(of track: AVAssetTrack) -> Int? {
        for fdAny in track.formatDescriptions {
            let fd = fdAny as! CMAudioFormatDescription
            if let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fd) {
                let n = Int(asbd.pointee.mChannelsPerFrame)
                if n > 0 { return n }
            }
        }
        return nil
    }

    /// 素材トラックの AudioChannelLayout から、チャンネルごとの役割を求める(読み出し順 = 素材のレイアウト順)。
    /// - タグが UseChannelDescriptions 以外: タグから役割表へ(`MultichannelDownmix.roles(forLayoutTag:)`)
    /// - UseChannelDescriptions: 各 AudioChannelDescription の mChannelLabel から
    /// 取れない(レイアウト無し・未知のタグ・ラベルが不明・チャンネル数不一致)ときは nil を返し、
    /// 呼び出し側が位置前提(`roles(channelCount:)`)にフォールバックする。
    private static func nativeRoles(of track: AVAssetTrack, channelCount: Int) -> [AudioChannelRole]? {
        for fdAny in track.formatDescriptions {
            let fd = fdAny as! CMAudioFormatDescription
            guard let lp = CMAudioFormatDescriptionGetChannelLayout(fd, sizeOut: nil) else { continue }
            let tag = lp.pointee.mChannelLayoutTag
            let roles: [AudioChannelRole]?
            if tag == kAudioChannelLayoutTag_UseChannelDescriptions {
                // mChannelDescriptions は構造体末尾の可変長配列(宣言上は 1 要素)。先頭の位置から数だけ読む。
                let n = Int(lp.pointee.mNumberChannelDescriptions)
                guard n > 0, let off = MemoryLayout<AudioChannelLayout>.offset(of: \AudioChannelLayout.mChannelDescriptions) else { continue }
                let base = (UnsafeRawPointer(lp) + off).assumingMemoryBound(to: AudioChannelDescription.self)
                roles = MultichannelDownmix.roles(forChannelLabels: (0..<n).map { base[$0].mChannelLabel })
            } else {
                roles = MultichannelDownmix.roles(forLayoutTag: tag)
            }
            if let r = roles, r.count == channelCount { return r }
        }
        return nil
    }

    /// `forceNative`: `channelMode` が `.downmix` でも素材のチャンネル数のまま読む(5.1 書き出しの `readMulti` 用)。
    /// 既定(false)の経路は従来と同一。
    init?(url: URL, offset: Double, duration: Double, channelMode: SourceChannelMode = .downmix, forceNative: Bool = false) {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .audio).first,
              let r = try? AVAssetReader(asset: asset) else { return nil }
        let native = (channelMode == .downmix && !forceNative) ? nil : Self.nativeChannelCount(of: track)
        let outChannels = native ?? 2
        channels = outChannels
        // 素材のレイアウトから役割が取れればそれで、取れなければ従来の位置前提で係数を決める。
        // (既定の .downmix は native == nil で 2ch 変換を AVFoundation に任せるので、ここは通らず不変。)
        let layoutRoles = native != nil ? Self.nativeRoles(of: track, channelCount: outChannels) : nil
        if let layoutRoles {
            weights = MultichannelDownmix.stereoWeights(roles: layoutRoles, mode: channelMode)
        } else {
            weights = MultichannelDownmix.stereoWeights(channelCount: outChannels, mode: channelMode)
        }
        roles = layoutRoles ?? MultichannelDownmix.roles(channelCount: outChannels)
        var settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVSampleRateKey: mixSampleRate,
        ]
        settings[AVNumberOfChannelsKey] = outChannels
        let o = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        guard r.canAdd(o) else { return nil }
        r.add(o)
        rangeStart = max(0, offset)
        r.timeRange = CMTimeRange(start: CMTime(seconds: rangeStart, preferredTimescale: 48000),
                                  duration: CMTime(seconds: max(0.001, duration), preferredTimescale: 48000))
        guard r.startReading() else { return nil }
        reader = r; output = o
    }

    /// 次のサンプルバッファを pending に足す。無ければ false。
    private func fetch() -> Bool {
        guard !ended else { return false }
        guard let sb = output.copyNextSampleBuffer() else { ended = true; return false }
        if !started {
            started = true
            let lead = CMSampleBufferGetPresentationTimeStamp(sb).seconds - rangeStart
            if lead > 1.0 / mixSampleRate { leadFrames = Int((lead * mixSampleRate).rounded()) }
        }
        guard let bb = CMSampleBufferGetDataBuffer(sb) else { return true }
        let bytes = CMBlockBufferGetDataLength(bb)
        let floats = bytes / MemoryLayout<Float>.size
        if floats == 0 { return true }
        // 読み終えた分を捨ててから足す
        if pendingPos > 0 { pending.removeFirst(pendingPos * channels); pendingPos = 0 }
        let old = pending.count
        pending.append(contentsOf: [Float](repeating: 0, count: floats))
        pending.withUnsafeMutableBytes { raw in
            _ = CMBlockBufferCopyDataBytes(bb, atOffset: 0, dataLength: bytes, destination: raw.baseAddress! + old * MemoryLayout<Float>.size)
        }
        return true
    }

    func read(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) -> Int {
        var done = 0
        if !started { _ = fetch() }  // 先頭の無音(leadFrames)を知るため
        while done < frames, leadFrames > 0 {
            left[done] = 0; right[done] = 0; done += 1; leadFrames -= 1
        }
        while done < frames {
            if pendingPos * channels >= pending.count, !fetch() { break }
            let avail = (pending.count - pendingPos * channels) / channels
            if avail == 0 { continue }
            let n = min(frames - done, avail)
            if channels == 2 {
                for k in 0..<n {
                    left[done + k] = pending[(pendingPos + k) * 2]
                    right[done + k] = pending[(pendingPos + k) * 2 + 1]
                }
            } else {
                for k in 0..<n {
                    var lv: Float = 0, rv: Float = 0
                    let base = (pendingPos + k) * channels
                    for c in 0..<min(channels, weights.count) {
                        lv += pending[base + c] * weights[c].l
                        rv += pending[base + c] * weights[c].r
                    }
                    left[done + k] = lv
                    right[done + k] = rv
                }
            }
            pendingPos += n; done += n
        }
        return done
    }

    // MARK: 5.1 書き出し用(素材のチャンネル数のまま、レイアウト順で読む)

    var multiChannelCount: Int { channels }
    var multiChannelRoles: [AudioChannelRole] { roles }

    /// `forceNative` で開いた(または `channelMode != .downmix` で開いた)ときに、素材のチャンネルごとに書く。
    /// 並びは素材のレイアウト順のまま(役割は `multiChannelRoles`)。並べ替えは呼び出し側(ミックス)で行う。
    func readMulti(into buffers: [UnsafeMutablePointer<Float>], frames: Int) -> Int {
        var done = 0
        let nch = min(channels, buffers.count)
        if !started { _ = fetch() }
        while done < frames, leadFrames > 0 {
            for c in 0..<nch { buffers[c][done] = 0 }
            done += 1; leadFrames -= 1
        }
        while done < frames {
            if pendingPos * channels >= pending.count, !fetch() { break }
            let avail = (pending.count - pendingPos * channels) / channels
            if avail == 0 { continue }
            let n = min(frames - done, avail)
            for k in 0..<n {
                let base = (pendingPos + k) * channels
                for c in 0..<nch { buffers[c][done + k] = pending[base + c] }
            }
            pendingPos += n; done += n
        }
        return done
    }
}

/// AVAudioFile から、素材のチャンネル数のまま読む(WAV / CAF / M4A など。5.1 書き出し用)。
/// - 同一レート: 変換なしでそのまま返す。
/// - レート違い: **チャンネルごとにモノの `AVAudioConverter` を 1 つずつ**通す。
///   多チャンネルのままコンバータに渡すと 3ch 目以降が落ちることが実測で分かっている(`FilePCMSource.init` のコメント)ため、
///   モノ → モノ(実績のある経路)に分解した。リサンプルはチャンネルごとに同じ線形フィルタなので、
///   チャンネル別に処理しても結果は同じになる。入力は 1 塊ずつ全チャンネルへ配り(`.noDataNow` で状態を保ったまま)、
///   終端で `.endOfStream` を渡して残りを吐かせる。
/// - 役割は位置前提(`MultichannelDownmix.roles(channelCount:)`)。File 経路は WAV 系が主用途で、
///   `AVAudioFile` のレイアウトは WAV では当てにならないため Phase A と同じ判断で据え置く(docs 参照)。
final class FileMultiPCMSource: MultiPCMSource {
    private static let chunk: AVAudioFrameCount = 16384
    private let file: AVAudioFile
    let multiChannelCount: Int
    let multiChannelRoles: [AudioChannelRole]
    private let inBuf: AVAudioPCMBuffer
    private let resample: Bool
    private var converters: [AVAudioConverter] = []
    private var monoIn: [AVAudioPCMBuffer] = []
    private var monoOut: [AVAudioPCMBuffer] = []
    /// 直近の塊(チャンネルごと)。消費し終えたら次の塊で置き換える。
    private var pend: [[Float]]
    private var outPos = 0
    private var outCount = 0
    private var inputEOF = false
    private var flushed = false
    private var finished = false

    init(url: URL, offset: Double) throws {
        file = try AVAudioFile(forReading: url)
        let inFmt = file.processingFormat
        let n = max(1, Int(inFmt.channelCount))
        multiChannelCount = n
        multiChannelRoles = MultichannelDownmix.roles(channelCount: n)
        pend = [[Float]](repeating: [], count: n)
        let pos = AVAudioFramePosition(max(0, offset) * inFmt.sampleRate)
        if pos >= file.length { finished = true } else { file.framePosition = pos }
        guard let ib = AVAudioPCMBuffer(pcmFormat: inFmt, frameCapacity: Self.chunk) else {
            throw AudioMixerError.cannotRead(path: url.path, underlying: nil)
        }
        inBuf = ib
        resample = abs(inFmt.sampleRate - mixSampleRate) > 0.5
        if resample {
            guard let mi = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: inFmt.sampleRate, channels: 1, interleaved: false),
                  let mo = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: mixSampleRate, channels: 1, interleaved: false) else {
                throw AudioMixerError.cannotRead(path: url.path, underlying: nil)
            }
            let outCap = AVAudioFrameCount((Double(Self.chunk) * mixSampleRate / inFmt.sampleRate).rounded(.up)) + 1024
            for _ in 0..<n {
                guard let conv = AVAudioConverter(from: mi, to: mo),
                      let bi = AVAudioPCMBuffer(pcmFormat: mi, frameCapacity: Self.chunk),
                      let bo = AVAudioPCMBuffer(pcmFormat: mo, frameCapacity: outCap) else {
                    throw AudioMixerError.cannotRead(path: url.path, underlying: nil)
                }
                converters.append(conv); monoIn.append(bi); monoOut.append(bo)
            }
        }
    }

    /// 次の塊を pend に作る。もう無ければ false。
    private func refill() -> Bool {
        if finished { return false }
        outPos = 0; outCount = 0
        let n = multiChannelCount
        guard let inCh = inBuf.floatChannelData else { finished = true; return false }
        while true {
            var got = 0
            if !inputEOF {
                do { try file.read(into: inBuf, frameCount: Self.chunk); got = Int(inBuf.frameLength) } catch { got = 0 }
                if got == 0 { inputEOF = true }
            }
            if !resample {
                if got == 0 { finished = true; return false }
                for c in 0..<n { pend[c] = Array(UnsafeBufferPointer(start: inCh[c], count: got)) }
                outCount = got
                return true
            }
            if inputEOF && flushed { finished = true; return false }
            let flushing = inputEOF
            for c in 0..<n {
                let conv = converters[c], mi = monoIn[c], mo = monoOut[c]
                if !flushing, let dst = mi.floatChannelData?[0] {
                    dst.update(from: inCh[c], count: got)
                    mi.frameLength = AVAudioFrameCount(got)
                }
                var provided = false
                var err: NSError?
                let st = conv.convert(to: mo, error: &err) { _, status in
                    if flushing { status.pointee = .endOfStream; return nil }
                    if provided { status.pointee = .noDataNow; return nil }
                    provided = true
                    status.pointee = .haveData
                    return mi
                }
                if st == .error { finished = true; return false }
                let frames = Int(mo.frameLength)
                if let src = mo.floatChannelData?[0], frames > 0 {
                    pend[c] = Array(UnsafeBufferPointer(start: src, count: frames))
                } else {
                    pend[c] = []
                }
            }
            if flushing { flushed = true }
            // 全チャンネルは同じ設定なので出力数は同じはずだが、念のため最短に揃える
            outCount = pend.map(\.count).min() ?? 0
            if outCount > 0 { return true }
            if flushed { finished = true; return false }
            // コンバータが入力を溜めただけで出力が 0 のとき: 次の塊へ
        }
    }

    // PCMSource: ステレオ読みはこの型の用途ではない(5.1 のミックスは readMulti を使う)。
    // 念のため、役割ベースの BS.775 ダウンミックスで返す(FilePCMSource と同じ係数)。
    func read(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) -> Int {
        let w = MultichannelDownmix.stereoWeights(roles: multiChannelRoles, mode: .downmix)
        var done = 0
        while done < frames {
            if outPos >= outCount, !refill() { break }
            let n = min(frames - done, outCount - outPos)
            for k in 0..<n { left[done + k] = 0; right[done + k] = 0 }
            for c in 0..<min(multiChannelCount, w.count) {
                let (wl, wr) = multiChannelCount == 1 ? (Float(1), Float(1)) : (w[c].l, w[c].r)
                if wl == 0 && wr == 0 { continue }
                for k in 0..<n {
                    let v = pend[c][outPos + k]
                    left[done + k] += v * wl
                    right[done + k] += v * wr
                }
            }
            outPos += n; done += n
        }
        return done
    }

    func readMulti(into buffers: [UnsafeMutablePointer<Float>], frames: Int) -> Int {
        var done = 0
        while done < frames {
            if outPos >= outCount, !refill() { break }
            let n = min(frames - done, outCount - outPos)
            for c in 0..<min(multiChannelCount, buffers.count) {
                pend[c].withUnsafeBufferPointer { (buffers[c] + done).update(from: $0.baseAddress! + outPos, count: n) }
            }
            outPos += n; done += n
        }
        return done
    }
}

// MARK: - ミックス

/// ミックス段のレイヤー単位の後処理(第7波): バス・センド・トラックFX・オートメーション。
/// まとめ直す(`MixerRouting.needsRouting`)レイヤーだけが受け皿を持つ。クリップの音は受け皿に混ぜ、
/// 塊の終わりに「トラックFX → (プリフェーダーのセンド) → 音量・パン(オートメーションは置き換え) → ポストのセンド → 出力先」
/// の順で処理してマスターへ足す。バスは自分の音量・パンをかけてマスターへ(バス→バス接続は無いので循環しない)。
/// トラックFXで未対応: ノーマライズ・音程変更・VST3 の遅れ補償。サラウンド(5.1)書き出しへは未配線。
final class MixRouting {
    private struct Lane {
        let track: Track
        let l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>
        var chain: AudioFxChain?
        let outBus: MixerBus?
        let sends: [(bus: MixerBus, level: Float, preFader: Bool)]
    }
    private var lanes: [(index: Int, lane: Lane)] = []
    private var busBuffers: [String: (bus: MixerBus, l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>)] = [:]
    private let chunk: Int
    private let sr: Double

    init(project: Project, tracks: Set<Int>, chunk: Int, sr: Double, vst3Provider: (any AudioEffectProviding)?) {
        self.chunk = chunk
        self.sr = sr
        func newBuf() -> UnsafeMutablePointer<Float> {
            let p = UnsafeMutablePointer<Float>.allocate(capacity: chunk)
            p.update(repeating: 0, count: chunk)
            return p
        }
        func busBuf(_ b: MixerBus) {
            if busBuffers[b.id] == nil { busBuffers[b.id] = (b, newBuf(), newBuf()) }
        }
        for i in tracks.sorted() {
            let t = project.tracks[i]
            let outBus = MixerRouting.outputBus(for: t, in: project)
            let sends = MixerRouting.resolvedSends(for: t, in: project).map { (bus: $0.bus, level: Float($0.level), preFader: $0.preFader) }
            if let b = outBus { busBuf(b) }
            for s in sends { busBuf(s.bus) }
            var chain: AudioFxChain? = nil
            if let fx = t.trackFx, TrackAutomation.hasActiveFx(fx) || (vst3Provider != nil && !fx.enabledVST3Slots.isEmpty) || !fx.enabledAUSlots.isEmpty {
                let procs = AudioMixer.chainProcessors(for: fx, provider: vst3Provider, sampleRate: sr)
                if fx.hasChain || !procs.isEmpty { chain = AudioFxChain(fx, sr: sr, vst3Processors: procs) }
            }
            lanes.append((i, Lane(track: t, l: newBuf(), r: newBuf(), chain: chain, outBus: outBus, sends: sends)))
        }
    }

    func deallocate() {
        for (_, ln) in lanes { ln.l.deallocate(); ln.r.deallocate() }
        for (_, b) in busBuffers { b.l.deallocate(); b.r.deallocate() }
    }

    func buffers(for track: Int) -> (UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>)? {
        lanes.first { $0.index == track }.map { ($0.lane.l, $0.lane.r) }
    }

    func clear(count n: Int) {
        for (_, ln) in lanes { ln.l.update(repeating: 0, count: n); ln.r.update(repeating: 0, count: n) }
        for (_, b) in busBuffers { b.l.update(repeating: 0, count: n); b.r.update(repeating: 0, count: n) }
    }

    /// 塊の終わりに、受け皿の音を処理してマスター(`mL`/`mR`)へ足す。`chunkStart`+`shift` がプロジェクトのフレーム(オートメーションの時刻)。
    func finish(into mL: UnsafeMutablePointer<Float>, _ mR: UnsafeMutablePointer<Float>, count n: Int, chunkStart: Int, shift: Int) {
        guard !lanes.isEmpty else { return }
        for k in lanes.indices {
            let ln = lanes[k].lane
            ln.chain?.process(ln.l, ln.r, n)
            // プリフェーダーのセンド: レイヤーの音量・パンを通る前(FX の後)の音を、センド量だけバスへ
            for s in ln.sends where s.preFader { addSend(s, from: ln, count: n) }
            // 音量・パン: オートメーションがあれば、値でレイヤーの音量・パンを置き換える(乗算しない)
            let keys = ln.track.trackAutomation
            if TrackAutomation.hasAutomation(keys) {
                let baseV = ln.track.trackVolumeOrDefault, baseP = ln.track.trackPanOrDefault
                for i in 0..<n {
                    let t = Double(chunkStart + i + shift) / sr
                    let v = Float(TrackAutomation.volume(at: t, keys: keys, base: baseV))
                    let g = AudioPan.gains(TrackAutomation.pan(at: t, keys: keys, base: baseP))
                    ln.l[i] *= v * g.l
                    ln.r[i] *= v * g.r
                }
            } else {
                let g = TrackMix.of(ln.track).stereoGains
                if g.l != 1 || g.r != 1 { for i in 0..<n { ln.l[i] *= g.l; ln.r[i] *= g.r } }
            }
            for s in ln.sends where !s.preFader { addSend(s, from: ln, count: n) }
            // 出力先: バスがあればバスへ、無ければ(未設定・未知・空 id)マスターへ直行
            if let b = ln.outBus, let buf = busBuffers[b.id] {
                for i in 0..<n { buf.l[i] += ln.l[i]; buf.r[i] += ln.r[i] }
            } else {
                for i in 0..<n { mL[i] += ln.l[i]; mR[i] += ln.r[i] }
            }
        }
        // バス: 自分の音量・パンをかけてマスターへ
        for (_, b) in busBuffers {
            let g = b.bus.mix.stereoGains
            for i in 0..<n { mL[i] += b.l[i] * g.l; mR[i] += b.r[i] * g.r }
        }
    }

    private func addSend(_ s: (bus: MixerBus, level: Float, preFader: Bool), from ln: Lane, count n: Int) {
        guard let buf = busBuffers[s.bus.id] else { return }
        for i in 0..<n { buf.l[i] += ln.l[i] * s.level; buf.r[i] += ln.r[i] * s.level }
    }
}

public enum AudioMixer {
    public static let sampleRate = mixSampleRate

    struct MixResult {
        var duration: Double
        /// 実際に音を読めたクリップの数(0 なら音声なし)
        var sourceCount: Int
    }

    /// プロジェクト全体の音声を 48 kHz ステレオ Float32 の CAF/WAV(拡張子で決まる)に書き、長さ(秒)を返す。
    /// 対象: audio / voice クリップと、video クリップの音声トラック。消音レイヤーは飛ばす。
    @discardableResult
    public static func mixdown(project: Project, assets: RenderAssets, to url: URL,
                               vst3Provider: (any AudioEffectProviding)? = nil) throws -> Double {
        try mixdownDetailed(project: project, to: url, vst3Provider: vst3Provider).duration
    }

    /// VST3 プロバイダから、1 クリップ分の処理器列を作る(有効なスロットの順)。
    /// プロバイダが `VST3EffectProvider` のときは状態チャンクも渡す。
    /// 作れないスロットはプロバイダ側の約束でバイパス処理器になる(nil は担当外)。
    static func vst3Processors(for fx: AudioFx, provider: any AudioEffectProviding, sampleRate: Double) -> [any AudioEffectProcessing] {
        fx.enabledVST3Slots.compactMap { slot in
            if let vst3 = provider as? VST3EffectProvider {
                return vst3.makeProcessor(effectID: slot.audioEffectID, sampleRate: sampleRate,
                                          values: slot.params ?? [:], stateData: slot.stateData)
            }
            return provider.makeProcessor(effectID: slot.audioEffectID, sampleRate: sampleRate, values: slot.params ?? [:])
        }
    }

    /// クリップ(レイヤー)のエフェクトに付く VST3 と AU の処理器を、チェーンへ渡す順(VST3 → AU)で作る。
    /// AU は識別子から直接開くのでプロバイダを要らない(開けなければバイパス)。
    static func chainProcessors(for fx: AudioFx, provider: (any AudioEffectProviding)?, sampleRate: Double) -> [any AudioEffectProcessing] {
        let vst3 = provider.map { vst3Processors(for: fx, provider: $0, sampleRate: sampleRate) } ?? []
        let au = fx.enabledAUSlots.map {
            AUEffectProvider.processor(identity: $0.identity, sampleRate: sampleRate, params: $0.params, stateData: $0.stateData)
        }
        return vst3 + au
    }

    private struct Item {
        var clip: Clip
        var startFrame: Int
        var endFrame: Int
        var offset: Double
        /// 速度・逆再生のかかったクリップ(音声を一時ファイルに作ってから読む。`offset` はその一時ファイルの中の位置)
        var remapped = false
        /// ボイスクリップのミックス時の伸縮速度(`Clip.voiceStretchSpeed`。あるときだけ)
        var voiceSpeed: Double? = nil
        var gain: Float
        /// フェード(クリップ本来の頭からのサンプル数)。`fadeStart` は負の開始を切る前の頭、`length` はクリップ全体の長さ。
        var fadeStart = 0
        /// クリップ本来の頭(負の開始を切る前)のフレーム。音量キーの時刻の基準。
        var fullStart = 0
        var length = 0
        var fadeInFrames = 0
        var fadeOutFrames = 0
        var equalPower = false
        var hasFade: Bool { fadeInFrames > 0 || fadeOutFrames > 0 }
        /// 音量のキーフレーム(あるときだけ。倍率はサンプルごとに決まり、`gain` は使わない)
        var volumeEnv: VolumeEnvelope?
        /// 音声エフェクト(効くものがあるときだけ)
        var fx: AudioFx?
        /// パン(中央以外のときだけ)
        var pan: (l: Float, r: Float)?
        /// パンのキーフレーム(あるときだけ。左右ゲインはサンプルごとに決まり、`pan` は使わない)
        var panEnv: PanEnvelope?
        /// 自動ダッキング(声があるときに下げる。BGM の audio クリップで、声の区間があるときだけ)
        var duck: Duck?
        /// トラックミキサーの左右ゲイン(レイヤーの音量・パン。入れ子は乗算済み。標準は 1 = 何もしない)。最終段で左右別にかける
        var trackL: Float = 1
        var trackR: Float = 1
        /// ミックス段でまとめ直す最上位レイヤーの番号(バス・センド・トラックFX・オートメーションがあるときだけ。nil ならマスターへ直接)
        var routeTrack: Int? = nil
        /// 速い道(エフェクト・音量キー・パン・ダッキングが無い)で足りるか
        var plain: Bool { volumeEnv == nil && fx == nil && pan == nil && panEnv == nil && duck == nil }
    }

    /// `range` があれば、その区間だけを切り出して書く(出力の 0 秒 = range.start)。nil なら全体。
    /// `keepHeadroom`: 書き込み時に ±1 へ丸めず、Float のまま書く(書き出し時の
    /// ラウドネス正規化が、潰れていない波形を測るため。正規化が有効なときだけ使う)。
    /// 既定は従来どおり丸める(プレビュー・試聴はビット同一)。
    /// `voiceSpansOverride`: ダッキングの声の区間を外から渡す(ステム書き出しで、他レイヤーを
    /// 消音した写しでも元のプロジェクトどおりに下がるように)。nil なら `project` から数える。
    static func mixdownDetailed(project: Project, to url: URL, range: ExportRange? = nil, vst3Provider: (any AudioEffectProviding)? = nil, trackMixOverride: TrackMixGains? = nil, keepHeadroom: Bool = false, voiceSpansOverride: [Ducking.Span]? = nil) throws -> MixResult {
        let sr = mixSampleRate
        // 範囲の頭(サンプル)。クリップの位置をこの分だけ前へずらすと、負の開始と同じ扱いで頭が切られる
        let shift = range.map { Int(($0.start * sr).rounded()) } ?? 0
        let total = range.map { Int((($0.end - $0.start) * sr).rounded()) } ?? Int((project.endTime * sr).rounded())
        // 対象クリップを開始フレーム順に
        var items: [Item] = []
        // ダッキング: 声(ボイスクリップ)の区間。BGM が複数あっても 1 回だけ数える
        let voiceSpans = voiceSpansOverride ?? (project.allClips.contains(where: { $0.hasDuck }) ? Ducking.voiceSpans(in: project) : [])
        // 複合クリップの中の音は、親と同じ列に平らにして混ぜる(レイヤーの消音・ソロは各階層で決まる)
        // バス・センド・トラックFX・オートメーション(第7波)。試聴(trackMixOverride)では使わず、何も無ければ従来の道そのまま。
        let routedTrackSet: Set<Int> = trackMixOverride != nil ? [] : Set(project.tracks.indices.filter { MixerRouting.needsRouting(project.tracks[$0], in: project) })
        for (c, tmix0, inner, trackIndex) in CompoundEditing.audibleClipsWithRouting(in: project) where c.type == .audio || c.type == .voice || c.type == .video {
                let routed = routedTrackSet.contains(trackIndex)
                // まとめ直すレイヤーは、最上位の音量・パンを後段(レイヤーごとの処理)でかけるので、ここでは入れ子の分だけ
                let tmix = routed ? inner : tmix0
                guard let s = c.src, !s.isEmpty, c.duration > 0, !c.isFreeze else { continue }   // フリーズフレームは無音
                var sf = Int((c.start * sr).rounded()) - shift
                let fullStart = sf, fullLength = Int((c.duration * sr).rounded())
                let ef = min(total, sf + fullLength)
                // 速度・逆再生・音程のかかったクリップは、タイムライン上の長さに直した一時ファイルを読む(音程だけのときも同じ経路)
                let pitched = (c.audioFx?.pitchSemitones ?? 0) != 0
                let voiceSpeed = c.voiceStretchSpeed
                let remap = c.hasAudioRemap || pitched || voiceSpeed != nil
                // 速度・逆再生は、タイムライン上の長さに直した一時ファイルを読む(その中の位置 = クリップの頭からの秒)
                var off = remap ? 0 : c.offset
                if sf < 0 { off += Double(-sf) / sr; sf = 0 }  // 負の開始は頭を切る
                guard ef > sf else { continue }
                var item = Item(clip: c, startFrame: sf, endFrame: ef, offset: off, remapped: remap, gain: Float(c.volume ?? 1))
                item.voiceSpeed = voiceSpeed
                item.fullStart = fullStart
                let applied = trackMixOverride ?? tmix   // 試聴は元のミックスでのゲインを外から渡す
                item.trackL = applied.l; item.trackR = applied.r
                if routed { item.routeTrack = trackIndex }
                if c.hasAudioFade {
                    item.fadeStart = fullStart; item.length = fullLength
                    item.fadeInFrames = min(fullLength, Int((c.fadeInOrDefault * sr).rounded()))
                    item.fadeOutFrames = min(fullLength, Int((c.fadeOutOrDefault * sr).rounded()))
                    item.equalPower = c.fadeIsEqualPower
                }
                if c.hasVolumeKeys { item.volumeEnv = VolumeEnvelope(c.keyframes["volume"], sr: sr) }
                if let fx = c.audioFx, fx.isActive || (vst3Provider != nil && !fx.enabledVST3Slots.isEmpty) || !fx.enabledAUSlots.isEmpty { item.fx = fx }
                if c.hasPanKeys { item.panEnv = PanEnvelope(c.keyframes[Animation.panKey], sr: sr) }
            if item.panEnv == nil, c.hasPan { item.pan = AudioPan.gains(c.panOrDefault) }
                if c.hasDuck, Clip.supportsDuck(c), !voiceSpans.isEmpty { item.duck = c.duck }
                items.append(item)
        }
        items.sort { $0.startFrame < $1.startFrame }

        try? FileManager.default.removeItem(at: url)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sr,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let out: AVAudioFile
        do { out = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false) }
        catch { throw AudioMixerError.cannotWrite(url: url, underlying: error) }

        // 10 秒ずつ処理して、長いプロジェクトでも全部をメモリに置かない
        let chunk = Int(sr) * 10
        let mL = UnsafeMutablePointer<Float>.allocate(capacity: chunk), mR = UnsafeMutablePointer<Float>.allocate(capacity: chunk)
        let tL = UnsafeMutablePointer<Float>.allocate(capacity: chunk), tR = UnsafeMutablePointer<Float>.allocate(capacity: chunk)
        defer { mL.deallocate(); mR.deallocate(); tL.deallocate(); tR.deallocate() }
        // まとめ直すレイヤーごとの受け皿・エフェクト、バスの受け皿(第7波。無ければ空で、従来の道に影響しない)
        let routing = MixRouting(project: project, tracks: Set(items.compactMap { $0.routeTrack }), chunk: chunk, sr: sr, vst3Provider: vst3Provider)
        defer { routing.deallocate() }

        var sources: [Int: PCMSource] = [:]
        var chains: [Int: AudioFxChain] = [:]      // エフェクトの状態(クリップごと、塊をまたいで続く)
        var normGains: [Int: Float] = [:]          // ノーマライズの倍率(クリップを一度測って決める)
        var failed: Set<Int> = []
        var opened = 0
        // 速度・逆再生用の一時ファイル置き場(ミックスを終えたら消す)
        let remapDir = FileManager.default.temporaryDirectory.appendingPathComponent("moviecut-remap-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: remapDir) }
        var cs = 0
        while cs < total {
            let ce = min(total, cs + chunk)
            let n = ce - cs
            mL.update(repeating: 0, count: n); mR.update(repeating: 0, count: n)
            routing.clear(count: n)
            for (idx, it) in items.enumerated() where it.startFrame < ce && it.endFrame > cs && !failed.contains(idx) {
                // 出力先: まとめ直すレイヤーはその受け皿、それ以外はマスター(従来どおり)
                let (oL, oR) = it.routeTrack.flatMap { routing.buffers(for: $0) } ?? (mL, mR)
                var src: PCMSource
                if let s = sources[idx] { src = s } else {
                    guard let s = try openItem(it, remapDir: remapDir) else { failed.insert(idx); continue }
                    sources[idx] = s; opened += 1; src = s
                    if let fx = it.fx {
                        let processors = chainProcessors(for: fx, provider: vst3Provider, sampleRate: sr)
                        if fx.hasChain || !processors.isEmpty { chains[idx] = AudioFxChain(fx, sr: sr, vst3Processors: processors) }
                        if let n = fx.normalize, n.isActive { normGains[idx] = try normalizeGain(for: it, fx: fx, normalize: n, remapDir: remapDir, tL: tL, tR: tR, vst3Provider: vst3Provider) }
                    }
                    // VST3 の遅れ補償(第6波): 遅れがあれば、チェーンを先読みつきの読み出し側へ移す
                    if let ch = chains[idx], ch.latencyFrames > 0 {
                        src = LatencyCompensatedSource(inner: s, chain: ch, latency: ch.latencyFrames)
                        sources[idx] = src; chains[idx] = nil
                    }
                }
                let a = max(cs, it.startFrame), b = min(ce, it.endFrame)
                let got = src.read(left: tL, right: tR, frames: b - a)
                let base = a - cs
                let g = it.gain * (normGains[idx] ?? 1)
                if !it.plain {
                    chains[idx]?.process(tL, tR, got)
                    // エフェクト後の音に、音量(キーがあればサンプルごと)・フェード・パンをかける
                    let pl = it.pan?.l ?? 1, pr = it.pan?.r ?? 1
                    let ng = normGains[idx] ?? 1
                    // ダッキングの倍率(時刻だけで決まるので、塊の境目でも途切れない。タイムライン上の時刻 = 出力のフレーム)
                    let dg: [Float]? = it.duck.map { Ducking.gains(startFrame: a + shift, count: got, sr: sr, spans: voiceSpans, duck: $0) }
                    for k in 0..<got {
                        let pos = a + k - it.fullStart
                        var fg = it.volumeEnv.map { $0.gain(at: pos) * ng } ?? g
                        if let dg { fg *= dg[k] }
                        if it.hasFade { fg *= AudioFade.gain(pos: pos, length: it.length, fadeIn: it.fadeInFrames, fadeOut: it.fadeOutFrames, equalPower: it.equalPower) }
                        // パンにキーがあれば、サンプルごとの左右ゲイン(無ければ静的なパン = 従来どおり)
                        let (gl, gr) = it.panEnv.map { $0.gains(at: pos) } ?? (pl, pr)
                        // 最終段: トラックゲイン(標準は 1.0 ちょうどなので、掛けても従来とビット同一)
                        oL[base + k] += tL[k] * fg * gl * it.trackL
                        oR[base + k] += tR[k] * fg * gr * it.trackR
                    }
                } else if it.hasFade {
                    // フェード: サンプルごとに倍率をかける(クリップ本来の頭からの位置で決まるので、10 秒の塊の境目でも途切れない)
                    for k in 0..<got {
                        let fg = g * AudioFade.gain(pos: a + k - it.fadeStart, length: it.length, fadeIn: it.fadeInFrames, fadeOut: it.fadeOutFrames, equalPower: it.equalPower)
                        // 最終段: トラックゲイン(標準は 1.0 ちょうどなので、掛けても従来とビット同一)
                        oL[base + k] += tL[k] * fg * it.trackL
                        oR[base + k] += tR[k] * fg * it.trackR
                    }
                } else {
                    // 最終段: トラックゲインを g に畳む(標準は g * 1.0 = g で従来とビット同一)
                    let gl = g * it.trackL, gr = g * it.trackR
                    for k in 0..<got {
                        oL[base + k] += tL[k] * gl
                        oR[base + k] += tR[k] * gr
                    }
                }
                if it.endFrame <= ce { sources[idx] = nil }
            }
            routing.finish(into: mL, mR, count: n, chunkStart: cs, shift: shift)
            guard let buf = AVAudioPCMBuffer(pcmFormat: out.processingFormat, frameCapacity: AVAudioFrameCount(n)),
                  let ch = buf.floatChannelData else { throw AudioMixerError.cannotWrite(url: url, underlying: nil) }
            buf.frameLength = AVAudioFrameCount(n)
            for k in 0..<n {
                if keepHeadroom {
                    ch[0][k] = mL[k]
                    ch[1][k] = mR[k]
                } else {
                    ch[0][k] = min(1, max(-1, mL[k]))
                    ch[1][k] = min(1, max(-1, mR[k]))
                }
            }
            do { try out.write(from: buf) } catch { throw AudioMixerError.cannotWrite(url: url, underlying: error) }
            cs = ce
        }
        return MixResult(duration: Double(total) / sr, sourceCount: opened)
    }

    /// ノーマライズの倍率: クリップの使う範囲をもう一度読み、EQ → コンプレッサー → リバーブをかけた音のピーク(またはラウドネス)を測って決める。
    private static func normalizeGain(for it: Item, fx: AudioFx, normalize n: AudioFx.Normalize, remapDir: URL,
                                      tL: UnsafeMutablePointer<Float>, tR: UnsafeMutablePointer<Float>,
                                      vst3Provider: (any AudioEffectProviding)? = nil) throws -> Float {
        // 測定は、範囲で切る前のクリップ全体で測る(倍率が書き出し範囲・試聴範囲で変わらないように)。
        // 読み出し位置はクリップ本来の頭に戻し、長さはクリップ全体にする
        var m = it
        m.offset = it.remapped ? 0 : it.clip.offset   // 組み立て時の「切る前の offset」と同じ規則(引き算で戻すと浮動小数の誤差が出る)
        let fullFrames = Int((it.clip.duration * mixSampleRate).rounded())
        m.startFrame = 0
        m.endFrame = fullFrames
        guard let src = try openItem(m, remapDir: remapDir) else { return 1 }
        // 測定にも本番と同じ処理を通す(VST3 処理器は状態を持つので、測定用に別インスタンスを作る)
        let processors = chainProcessors(for: fx, provider: vst3Provider, sampleRate: mixSampleRate)
        let chain: AudioFxChain? = (fx.hasChain || !processors.isEmpty) ? AudioFxChain(fx, sr: mixSampleRate, vst3Processors: processors) : nil
        let meter = LevelMeter()
        var left = fullFrames
        let block = 16384
        while left > 0 {
            let want = min(block, left)
            let got = src.read(left: tL, right: tR, frames: want)
            if got <= 0 { break }
            chain?.process(tL, tR, got)
            meter.add(tL, tR, got)
            left -= got
        }
        return AudioNormalizer.gain(n, meter: meter)
    }

    /// ミキサーが読むソースを開く。速度・逆再生のクリップは、音声を作り直した一時ファイルから。作り直せないときは警告を出して無音にする。
    private static func openItem(_ it: Item, remapDir: URL) throws -> PCMSource? {
        guard let raw = try openItemRaw(it, remapDir: remapDir) else { return nil }
        // ノイズ除去(強): いちばん静かな 0.5 秒からノイズの型を作り、入力にスペクトルゲートをかける(音程・速度の変更のあと、EQ などの前)
        guard let fx = it.fx else { return raw }
        var src: PCMSource = raw
        var limited = false
        let frames = it.endFrame - it.startFrame
        if fx.spectralDenoiseOn {
            let profile = SpectralDenoise.estimateProfile(open: {
                guard let s = try? openItemRaw(it, remapDir: remapDir) else { return nil }
                return LimitedSource(s, frames: frames)
            }, sampleRate: mixSampleRate)
            if let profile {   // 短すぎる・読めない: そのまま
                src = SpectralDenoiseSource(inner: LimitedSource(raw, frames: frames), profile: profile, strength: fx.denoiseStrength)
                limited = true
            }
        }
        // 反響除去: ノイズ除去のあと(ノイズを残響の尾と取り違えないため)。強さ 0 なら何も挟まない
        if fx.dereverbStrength > 0 {
            src = Dereverb.makeSource(inner: limited ? src : LimitedSource(raw, frames: frames), strength: fx.dereverbStrength, sampleRate: mixSampleRate)
        }
        return src
    }

    /// 先頭から frames フレームだけ読ませる(ミキサーが使う範囲に揃える)。
    private final class LimitedSource: PCMSource {
        let inner: PCMSource
        var left: Int
        init(_ s: PCMSource, frames: Int) { inner = s; left = max(0, frames) }
        func read(left l: UnsafeMutablePointer<Float>, right r: UnsafeMutablePointer<Float>, frames: Int) -> Int {
            let n = min(frames, left)
            if n <= 0 { return 0 }
            let got = inner.read(left: l, right: r, frames: n)
            left -= got
            return got
        }
    }

    private static func openItemRaw(_ it: Item, remapDir: URL) throws -> PCMSource? {
        guard it.remapped else { return try openSource(it.clip, offset: it.offset, span: it.clip.duration) }
        let c = it.clip
        let url: URL
        do {
            url = try AudioRemap.render(clip: c, open: { clip, off, span in try openSource(clip, offset: off, span: span) }, in: remapDir, speedOverride: it.voiceSpeed)
        } catch {
            if case AudioMixerError.cannotRead = error { throw error }
            if case AudioRemap.Failure.noSource = error { return nil }   // 音声トラックが無い動画: 無音でよい(警告は要らない)
            FileHandle.standardError.write(Data("警告: 速度・逆再生の音声を作れなかったので無音にします(\((c.src as NSString?)?.lastPathComponent ?? "?"): \(error))\n".utf8))
            return nil
        }
        var out = url
        let semis = it.fx?.pitchSemitones ?? 0
        if semis != 0 {
            do { out = try PitchShift.renderFile(from: url, semitones: semis, in: remapDir) }
            catch {
                FileHandle.standardError.write(Data("警告: 音程を変えられなかったので無音にします(\(error))\n".utf8))
                return nil
            }
        }
        do { return try FilePCMSource(url: out, offset: it.offset) }
        catch {
            FileHandle.standardError.write(Data("警告: 速度・逆再生の音声を読めなかったので無音にします(\(error))\n".utf8))
            return nil
        }
    }

    /// クリップの音声を開く。video に音声が無い・読めないときは nil(無音扱い)、audio / voice が読めないときは例外。
    /// `span` は読む長さ(秒。動画の音声トラックを範囲で読むのに使う)。
    static func openSource(_ c: Clip, offset: Double, span: Double) throws -> PCMSource? {
        let url = URL(fileURLWithPath: c.src ?? "")
        // 素材チャンネルの使い方はクリップの設定から(未設定 = ダウンミックス)。
        // ここを通る経路(ミックス・速度変更・無音検出・スペクトログラム・文字起こし用読み出し)はすべて同じ扱いになる。
        let mode = c.channelModeOrDefault
        if c.type == .video {
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            return AssetPCMSource(url: url, offset: offset, duration: span, channelMode: mode)
        }
        do {
            return try FilePCMSource(url: url, offset: offset, channelMode: mode)
        } catch {
            // mp4 の音声など AVAudioFile で開けないものは AVAssetReader で
            if FileManager.default.fileExists(atPath: url.path),
               let s = AssetPCMSource(url: url, offset: offset, duration: span, channelMode: mode) { return s }
            throw AudioMixerError.cannotRead(path: url.path, underlying: error)
        }
    }
}

// MARK: - 5.1 ミックス(改善ラウンド5 Phase B)

/// 5.1 ミックスの 1 クリップぶんの読み手。
private enum SurroundVoice {
    /// ステレオとして読む(エフェクト付き・速度/逆再生/音程のクリップ)。L/R へ置く。
    case stereo(PCMSource)
    /// 素材のチャンネル数のまま読む。`placements[c]` = 素材チャンネル c を canonical 順のどこへ何倍で置くか。
    case multi(MultiPCMSource, [[(channel: Int, gain: Float)]])
}

extension AudioMixer {
    /// プロジェクト全体の音声を 48 kHz・**canonical 順 L R C LFE Ls Rs の 6ch** Float32(非インターリーブ・
    /// 5.1 レイアウト `MPEG_5_1_A` つき)で書く。拡張子で形式が決まる(.caf / .wav)。
    /// 既存の `mixdownDetailed`(ステレオ)とは完全に別の関数で、あちらのコードには触れていない(既定出力のバイト一致のため)。
    /// 項目の集め方(`Item` の組み立て)は `mixdownDetailed` と同じ規則を複製している(ステレオ本体を共有化して壊すより複製を選んだ)。
    ///
    /// クリップごとの寄与:
    /// - エフェクト付き(内蔵チェーン/VST3/ノーマライズ/ノイズ除去)・速度/逆再生/音程のクリップ → **ステレオ寄与**
    ///   (従来のステレオ読み + `AudioFxChain` を通し、L/R へ置く。DSP がステレオ前提で、`AudioRemap` の一時ファイルも
    ///   ステレオ前提のため)
    /// - それ以外 → 素材のチャンネル数で読み、`MultichannelDownmix.surround51Placements` の規則で置く
    ///   (3ch 以上はパススルー、ステレオは L/R、モノラルは C。チャンネル選択は `.firstPair` → L/R、`.center` → C)
    /// - ゲイン・フェード・音量キー・ダッキングは全チャンネル共通の倍率。パンは L/R にだけ。
    ///   トラックミキサーは L/R に trackL/trackR、他(C/LFE/Ls/Rs)には (trackL+trackR)/2
    static func mixdownSurround51(project: Project, to url: URL, range: ExportRange? = nil, vst3Provider: (any AudioEffectProviding)? = nil) throws -> MixResult {
        let sr = mixSampleRate
        let shift = range.map { Int(($0.start * sr).rounded()) } ?? 0
        let total = range.map { Int((($0.end - $0.start) * sr).rounded()) } ?? Int((project.endTime * sr).rounded())
        var items: [Item] = []
        let voiceSpans = project.allClips.contains(where: { $0.hasDuck }) ? Ducking.voiceSpans(in: project) : []
        for (c, tmix) in CompoundEditing.audibleClipsWithTrackMix(in: project) where c.type == .audio || c.type == .voice || c.type == .video {
            guard let s = c.src, !s.isEmpty, c.duration > 0, !c.isFreeze else { continue }
            var sf = Int((c.start * sr).rounded()) - shift
            let fullStart = sf, fullLength = Int((c.duration * sr).rounded())
            let ef = min(total, sf + fullLength)
            let pitched = (c.audioFx?.pitchSemitones ?? 0) != 0
            let voiceSpeed = c.voiceStretchSpeed
            let remap = c.hasAudioRemap || pitched || voiceSpeed != nil
            var off = remap ? 0 : c.offset
            if sf < 0 { off += Double(-sf) / sr; sf = 0 }
            guard ef > sf else { continue }
            var item = Item(clip: c, startFrame: sf, endFrame: ef, offset: off, remapped: remap, gain: Float(c.volume ?? 1))
            item.voiceSpeed = voiceSpeed
            item.fullStart = fullStart
            item.trackL = tmix.l; item.trackR = tmix.r
            if c.hasAudioFade {
                item.fadeStart = fullStart; item.length = fullLength
                item.fadeInFrames = min(fullLength, Int((c.fadeInOrDefault * sr).rounded()))
                item.fadeOutFrames = min(fullLength, Int((c.fadeOutOrDefault * sr).rounded()))
                item.equalPower = c.fadeIsEqualPower
            }
            if c.hasVolumeKeys { item.volumeEnv = VolumeEnvelope(c.keyframes["volume"], sr: sr) }
            if let fx = c.audioFx, fx.isActive || (vst3Provider != nil && !fx.enabledVST3Slots.isEmpty) || !fx.enabledAUSlots.isEmpty { item.fx = fx }
            if c.hasPanKeys { item.panEnv = PanEnvelope(c.keyframes[Animation.panKey], sr: sr) }
            if item.panEnv == nil, c.hasPan { item.pan = AudioPan.gains(c.panOrDefault) }
            if c.hasDuck, Clip.supportsDuck(c), !voiceSpans.isEmpty { item.duck = c.duck }
            items.append(item)
        }
        items.sort { $0.startFrame < $1.startFrame }

        try? FileManager.default.removeItem(at: url)
        let nOut = MultichannelDownmix.surround51ChannelCount
        var settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sr,
            AVNumberOfChannelsKey: nOut,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let out: AVAudioFile
        do {
            settings[AVChannelLayoutKey] = Surround51Layout.data(tag: kAudioChannelLayoutTag_MPEG_5_1_A)
            out = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        } catch {
            // レイアウト付きで開けない形式のときは、レイアウトなし(6ch の並びだけ)で書く
            try? FileManager.default.removeItem(at: url)
            settings.removeValue(forKey: AVChannelLayoutKey)
            do { out = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false) }
            catch { throw AudioMixerError.cannotWrite(url: url, underlying: error) }
        }

        let chunk = Int(sr) * 10
        let mix = (0..<nOut).map { _ in UnsafeMutablePointer<Float>.allocate(capacity: chunk) }
        let tL = UnsafeMutablePointer<Float>.allocate(capacity: chunk), tR = UnsafeMutablePointer<Float>.allocate(capacity: chunk)
        let fgBuf = UnsafeMutablePointer<Float>.allocate(capacity: chunk)
        // パンのキーフレームがあるクリップの、サンプルごとの左右ゲイン(無いクリップでは使わない)
        let panLBuf = UnsafeMutablePointer<Float>.allocate(capacity: chunk), panRBuf = UnsafeMutablePointer<Float>.allocate(capacity: chunk)
        var scratch: [UnsafeMutablePointer<Float>] = []   // 素材チャンネルごとの読み出し用(必要な数まで増やす)
        defer { mix.forEach { $0.deallocate() }; tL.deallocate(); tR.deallocate(); fgBuf.deallocate(); panLBuf.deallocate(); panRBuf.deallocate(); scratch.forEach { $0.deallocate() } }

        var voices: [Int: SurroundVoice] = [:]
        var chains: [Int: AudioFxChain] = [:]
        var normGains: [Int: Float] = [:]
        var failed: Set<Int> = []
        var opened = 0
        let remapDir = FileManager.default.temporaryDirectory.appendingPathComponent("moviecut-remap-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: remapDir) }
        var cs = 0
        while cs < total {
            let ce = min(total, cs + chunk)
            let n = ce - cs
            for m in mix { m.update(repeating: 0, count: n) }
            for (idx, it) in items.enumerated() where it.startFrame < ce && it.endFrame > cs && !failed.contains(idx) {
                let voice: SurroundVoice
                if let v = voices[idx] { voice = v } else {
                    if it.remapped || it.fx != nil {
                        guard let s = try openItem(it, remapDir: remapDir) else { failed.insert(idx); continue }
                        var v: SurroundVoice = .stereo(s)
                        if let fx = it.fx {
                            let processors = chainProcessors(for: fx, provider: vst3Provider, sampleRate: sr)
                            if fx.hasChain || !processors.isEmpty { chains[idx] = AudioFxChain(fx, sr: sr, vst3Processors: processors) }
                            if let nz = fx.normalize, nz.isActive { normGains[idx] = try normalizeGain(for: it, fx: fx, normalize: nz, remapDir: remapDir, tL: tL, tR: tR, vst3Provider: vst3Provider) }
                        }
                        // VST3 の遅れ補償(ステレオと同じ)
                        if let ch = chains[idx], ch.latencyFrames > 0 {
                            v = .stereo(LatencyCompensatedSource(inner: s, chain: ch, latency: ch.latencyFrames))
                            chains[idx] = nil
                        }
                        voice = v
                    } else {
                        guard let m = try openMultiSource(it.clip, offset: it.offset, span: it.clip.duration) else { failed.insert(idx); continue }
                        let roles = m.multiChannelRoles.count == m.multiChannelCount ? m.multiChannelRoles : MultichannelDownmix.roles(channelCount: m.multiChannelCount)
                        voice = .multi(m, MultichannelDownmix.surround51Placements(roles: roles, mode: it.clip.channelModeOrDefault))
                    }
                    voices[idx] = voice; opened += 1
                }
                let a = max(cs, it.startFrame), b = min(ce, it.endFrame)
                let base = a - cs
                let ng = normGains[idx] ?? 1
                let g = it.gain * ng
                let pl = it.pan?.l ?? 1, pr = it.pan?.r ?? 1
                // 読んだ分(got)の倍率を作る共通処理(ゲイン/音量キー・ダッキング・フェード。全チャンネル共通)
                func fillFactors(_ got: Int) {
                    let dg: [Float]? = it.duck.map { Ducking.gains(startFrame: a + shift, count: got, sr: sr, spans: voiceSpans, duck: $0) }
                    for k in 0..<got {
                        let pos = a + k - it.fullStart
                        var f = it.volumeEnv.map { $0.gain(at: pos) * ng } ?? g
                        if let dg { f *= dg[k] }
                        if it.hasFade { f *= AudioFade.gain(pos: pos, length: it.length, fadeIn: it.fadeInFrames, fadeOut: it.fadeOutFrames, equalPower: it.equalPower) }
                        fgBuf[k] = f
                        if let pe = it.panEnv { (panLBuf[k], panRBuf[k]) = pe.gains(at: pos) }
                    }
                }
                switch voice {
                case .stereo(let src):
                    let got = src.read(left: tL, right: tR, frames: b - a)
                    chains[idx]?.process(tL, tR, got)
                    fillFactors(got)
                    if it.panEnv != nil {
                        for k in 0..<got {
                            mix[MultichannelDownmix.ch51L][base + k] += tL[k] * fgBuf[k] * panLBuf[k] * it.trackL
                            mix[MultichannelDownmix.ch51R][base + k] += tR[k] * fgBuf[k] * panRBuf[k] * it.trackR
                        }
                    } else {
                        for k in 0..<got {
                            mix[MultichannelDownmix.ch51L][base + k] += tL[k] * fgBuf[k] * pl * it.trackL
                            mix[MultichannelDownmix.ch51R][base + k] += tR[k] * fgBuf[k] * pr * it.trackR
                        }
                    }
                case .multi(let src, let placements):
                    let nc = min(src.multiChannelCount, placements.count)
                    while scratch.count < nc { scratch.append(UnsafeMutablePointer<Float>.allocate(capacity: chunk)) }
                    let got = src.readMulti(into: Array(scratch[0..<nc]), frames: b - a)
                    fillFactors(got)
                    let trackMid = (it.trackL + it.trackR) / 2
                    for c in 0..<nc {
                        let s = scratch[c]
                        for (o, gain) in placements[c] {
                            // パンとトラックの左右ゲインは L/R にだけ。他(C/LFE/Ls/Rs)は共通倍率とトラックの平均
                            let dst = mix[o]
                            if it.panEnv != nil, o == MultichannelDownmix.ch51L || o == MultichannelDownmix.ch51R {
                                // パンのキーあり: 左右ゲインがサンプルごとに変わる
                                let pb = o == MultichannelDownmix.ch51L ? panLBuf : panRBuf
                                let tk = o == MultichannelDownmix.ch51L ? it.trackL : it.trackR
                                for k in 0..<got { dst[base + k] += s[k] * fgBuf[k] * (gain * pb[k] * tk) }
                                continue
                            }
                            let coef: Float
                            switch o {
                            case MultichannelDownmix.ch51L: coef = gain * pl * it.trackL
                            case MultichannelDownmix.ch51R: coef = gain * pr * it.trackR
                            default: coef = gain * trackMid
                            }
                            for k in 0..<got { dst[base + k] += s[k] * fgBuf[k] * coef }
                        }
                    }
                }
                if it.endFrame <= ce { voices[idx] = nil }
            }
            guard let buf = AVAudioPCMBuffer(pcmFormat: out.processingFormat, frameCapacity: AVAudioFrameCount(n)),
                  let ch = buf.floatChannelData else { throw AudioMixerError.cannotWrite(url: url, underlying: nil) }
            buf.frameLength = AVAudioFrameCount(n)
            for c in 0..<nOut { for k in 0..<n { ch[c][k] = min(1, max(-1, mix[c][k])) } }
            do { try out.write(from: buf) } catch { throw AudioMixerError.cannotWrite(url: url, underlying: error) }
            cs = ce
        }
        return MixResult(duration: Double(total) / sr, sourceCount: opened)
    }

    /// 5.1 ミックス用: クリップの音声を素材のチャンネル数のまま読める形で開く。
    /// video に音声が無い・読めないときは nil(無音扱い)、audio / voice が読めないときは例外(`openSource` と同じ約束)。
    private static func openMultiSource(_ c: Clip, offset: Double, span: Double) throws -> MultiPCMSource? {
        let url = URL(fileURLWithPath: c.src ?? "")
        let mode = c.channelModeOrDefault
        if c.type == .video {
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            return AssetPCMSource(url: url, offset: offset, duration: span, channelMode: mode, forceNative: true)
        }
        do {
            return try FileMultiPCMSource(url: url, offset: offset)
        } catch {
            if FileManager.default.fileExists(atPath: url.path),
               let s = AssetPCMSource(url: url, offset: offset, duration: span, channelMode: mode, forceNative: true) { return s }
            throw AudioMixerError.cannotRead(path: url.path, underlying: error)
        }
    }
}

public extension Project {
    /// プロジェクトの終わり(全クリップの start+duration の最大、秒)。
    var endTime: Double {
        allClips.map { $0.start + $0.duration }.max().map { max(0, $0) } ?? 0
    }
}
