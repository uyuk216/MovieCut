import Foundation

/// 処理の遅れ(レイテンシ)を申告できる音声処理器(第6波: VST3 の遅延補償)。
/// VST3 は申告値を `getLatencySamples` で返す(ブリッジの `latencyAndTail` / 処理ごとの報告)。
public protocol AudioEffectLatencyReporting: AnyObject {
    /// 出力が入力より遅れるフレーム数(0 以上)。
    var latencyFrames: Int { get }
}

extension VST3HostProcessor: AudioEffectLatencyReporting {}

extension AudioFxChain {
    /// チェーン全体の遅れ(直列なので VST3 処理器の遅れの和。内蔵エフェクトは遅れなし)。
    var latencyFrames: Int {
        vst3Processors.reduce(0) { $0 + max(0, ($1 as? AudioEffectLatencyReporting)?.latencyFrames ?? 0) }
    }
}

/// エフェクトチェーンを通した音を、遅れを打ち消して返す PCMSource(オフラインのミックス専用)。
///
/// 最初の読み出しの前に、素材の頭 `latency` フレームをチェーンへ流して出力を捨てる(先読み)。
/// その後は読んだ分だけチェーンを通して返すので、出力の 0 フレーム目 = 素材の 0 フレーム目になる。
/// 素材が尽きたら、チェーンの中に残った `latency` フレームを無音を流して吐き出させる。
/// 遅れが 0 のときは使わない(呼び出し側が従来どおりチェーンを直接かける = ビット同一)。
final class LatencyCompensatedSource: PCMSource {
    private let inner: PCMSource
    private let chain: AudioFxChain
    private let latency: Int
    private var primed = false
    private var drainLeft: Int
    private let scratchL: UnsafeMutablePointer<Float>, scratchR: UnsafeMutablePointer<Float>
    private static let block = 4096

    init(inner: PCMSource, chain: AudioFxChain, latency: Int) {
        self.inner = inner; self.chain = chain; self.latency = max(0, latency); self.drainLeft = max(0, latency)
        scratchL = .allocate(capacity: Self.block); scratchR = .allocate(capacity: Self.block)
    }
    deinit { scratchL.deallocate(); scratchR.deallocate() }

    private func prime() {
        primed = true
        var rest = latency
        while rest > 0 {
            let want = min(rest, Self.block)
            var got = inner.read(left: scratchL, right: scratchR, frames: want)
            if got < want {   // 素材が遅れより短い: 足りない分は無音を流す(ここで流した無音は吐き出し分から引く)
                (scratchL + got).update(repeating: 0, count: want - got); (scratchR + got).update(repeating: 0, count: want - got)
                drainLeft -= want - got
                got = want
            }
            chain.process(scratchL, scratchR, got)
            rest -= want
        }
    }

    func read(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) -> Int {
        guard frames > 0 else { return 0 }
        if !primed { prime() }
        var got = inner.read(left: left, right: right, frames: frames)
        if got < frames, drainLeft > 0 {
            let pad = min(frames - got, drainLeft)
            (left + got).update(repeating: 0, count: pad); (right + got).update(repeating: 0, count: pad)
            drainLeft -= pad
            got += pad
        }
        if got > 0 { chain.process(left, right, got) }
        return got
    }
}
