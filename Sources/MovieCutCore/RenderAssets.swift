import Foundation
import CoreGraphics
import ImageIO
import AVFoundation

/// 描画に使う素材のキャッシュ(画像・動画フレーム・口パク用の音量エンベロープ)。
/// 読めないファイルは nil を返すだけで、クラッシュしない。スレッドセーフ。
public final class RenderAssets {
    private let lock = NSLock()
    private var images: [String: CGImage] = [:]
    private var missingImages: Set<String> = []
    /// パス → アニメーション画像のタイミング(nil = アニメーション無し。静止画・読めないファイルも覚えて毎回開かない)。
    private var animationTimings: [String: AnimatedImageTiming?] = [:]
    private var envelopes: [String: [Float]] = [:]
    private var mouthStateCache: [String: [Bool]] = [:]
    private var visemeCache: [String: [Viseme]?] = [:]
    private var missingEnvelopes: Set<String> = []
    private var generators: [String: AVAssetImageGenerator] = [:]
    /// AVAssetImageGenerator の使用を直列化する専用ロック。同じ generator へ複数スレッドから同時に
    /// `copyCGImage` を呼ぶと FigSemaphoreWait のまま返らなくなる(実測で再現: 共有 generator への
    /// 8 スレッド同時呼び出しが phone.mp4 / video.mp4 とも 30 秒で終わらない)。
    /// 生成・コピー・再試行はすべてこのロックの中で行う(素材の読み自体は呼び出しスレッドで行い、
    /// メインスレッドからは `videoNaturalSize` 経由の大きさ取得だけが使われる)。
    private let generatorLock = NSLock()
    /// 直前に取得に成功したコマと、そのときのファイルの指紋(パスごと。最大 4 件まで古い順に捨てる)。
    /// 停止コマの取得に失敗したとき、真っ黒にせずこのコマを返すための受け皿(書き出し経路では使わない)。
    /// 指紋が変わっていたら素材が差し替わったということなので返さない(「素材なし」の側に倒す)。
    private var lastGoodFrames: [String: (img: CGImage, signature: String)] = [:]
    private var lastGoodOrder: [String] = []
    /// 動画の自然な大きさ(向き補正後)のキャッシュ。コマをデコードせず大きさだけを返すため。
    private var naturalSizes: [String: CGSize] = [:]
    /// 大きさが取れなかった動画 → そのときのファイルの指紋。同じ指紋のあいだは再ロードしない
    /// (読めない素材が選択されている間、メインスレッドで毎回 AVURLAsset を開き直さないため)。
    private var naturalSizeFailures: [String: String] = [:]
    /// 読めなかった動画 → そのときのファイルの指紋(更新日時+大きさ。無ければ空)。同じ指紋のあいだだけ「見つからない」扱いにし、
    /// 差し替え・再リンクで中身が変わったら読み直す(恒久的に黒にしない)。
    private var missingVideos: [String: String] = [:]
    /// パス → 最初のコマが出る時刻(映像が遅れて始まるファイルの先頭クランプ用)。
    private var firstFrameTimes: [String: Double] = [:]
    private var exportMode = false
    private var sequentials: [String: SequentialVideoFrames] = [:]
    private var reversers: [String: ReverseVideoFrames] = [:]
    private var videoSizes: [String: CGSize] = [:]
    /// 合成音声の音量エンベロープ(直前の 1 件だけ)。キーは音に関わる内容の指紋。
    private var mixEnvelopeKey: String?
    private var mixEnvelopeValue: [Float]?
    /// 音声クリップ 1 つを入力にしたビジュアライザの音量エンベロープ・スペクトル(少数だけ覚える)。キーはその 1 クリップの指紋(+帯の数)。
    private var vizEnvelopes: [String: [Float]] = [:]
    private var vizSpectra: [String: [Float]] = [:]
    /// プロキシ編集: プレビューの映像だけ、プロキシのファイルを読む(書き出しは読まない)。
    private var useProxies = false
    private var proxyLookup: ((String) -> String?)?
    /// 元のパス → プロキシのパス(nil = プロキシなし)。設定や作成のあとに `setPreviewProxies` で作り直す。
    private var proxyCache: [String: String?] = [:]
    /// 今の順次読みがプレビューの再生か(書き出しの順次読みと区別する)。
    private var previewSession = false
    /// プレビュー再生の動画フレームの縮小率(0 < scale ≤ 1、既定 1)。`beginExportMode(preview: true)` で `sessionVideoScale` に確定する。
    private var previewVideoScale = 1.0
    private var sessionVideoScale = 1.0
    /// メモリ予算マネージャ(nil なら従来どおり無制限)。設定時だけデータキャッシュを登録する。
    private var budget: CacheBudgetManager?
    /// このインスタンス専用の名前空間。予算マネージャは全書類で 1 つを共有するので、素材パスが同じでも書類どうしでキーが衝突しないようにする。
    private let budgetNamespace = UUID().uuidString

    /// オプティカルフロー補間のフロー(素材のコマの組ごと。プレビューと書き出しで同じ組を何度も描くので、求めた動きを覚えておく)。
    public let flowCache = FlowCache()
    /// パーツ式立ち絵の合成のキャッシュ(プレビューと書き出しで同じ道)。
    public let rigCache = RigFrameCache()

    public init() {}

    /// 予算マネージャのキー: `"<名前空間>|<種類>:<対象>"`。登録・touch・削除はすべてこのメソッドを通す。
    func budgetKey(_ kind: String, _ id: String) -> String {
        "\(budgetNamespace)|\(kind):\(id)"
    }

    /// メモリ予算マネージャを設定する(nil で解除)。設定後に読んだ画像・エンベロープなどが予算の対象になる。
    public func setBudgetManager(_ manager: CacheBudgetManager?) {
        lock.lock(); budget = manager; lock.unlock()
    }

    /// VST3 音声プロバイダ(再生/書き出し配線)。合成音声の解析(ビジュアライザ・口パク)が
    /// 書き出しと同じ音になるよう、`computeMix` のミックスへ渡す。未設定(nil)なら従来どおり。
    /// 注意: 読み書きは共有の `lock` ではなく専用の `vst3Lock` で守る。`computeMix` は
    /// `mixEnvelope` などが `lock` を握ったまま呼ぶため、getter が `lock` を取ると
    /// 非再帰ロックで自己デッドロックする(実際に KitchenSink の描画テストが止まった)。
    private var vst3Provider: (any AudioEffectProviding)?
    private let vst3Lock = NSLock()
    /// VST3 プロバイダを設定する(nil で解除)。
    public func setVST3Provider(_ provider: (any AudioEffectProviding)?) {
        vst3Lock.lock(); vst3Provider = provider; vst3Lock.unlock()
    }
    /// 設定中の VST3 プロバイダ(`computeMix` 用)。
    var currentVST3Provider: (any AudioEffectProviding)? {
        vst3Lock.lock(); defer { vst3Lock.unlock() }; return vst3Provider
    }

    /// プレビュー再生の動画フレームの縮小率。0 < scale ≤ 1 にそろえる。次の `beginExportMode(preview: true)` から効く。
    public func setPreviewVideoScale(_ scale: Double) {
        lock.lock(); previewVideoScale = Self.clampedVideoScale(scale); lock.unlock()
    }

    static func clampedVideoScale(_ scale: Double) -> Double {
        guard scale.isFinite, scale > 0 else { return 1 }
        return min(1, scale)
    }

    /// 縮小後の大きさ(generator の `maximumSize` 用)。各辺は最小 1px。
    static func scaledPixelSize(_ size: CGSize, scale: Double) -> CGSize {
        let s = clampedVideoScale(scale)
        return CGSize(width: max(1, (size.width * s).rounded()), height: max(1, (size.height * s).rounded()))
    }

    /// 予算マネージャへ登録する。**`lock` を解放してから呼ぶこと**(登録で他エントリの onEvict が走り、それが `lock` を取る)。
    private func registerBudget(_ manager: CacheBudgetManager?, key: String, cost: Int, evict: @escaping (RenderAssets) -> Void) {
        guard let manager else { return }
        manager.register(key: key, cost: Int64(cost)) { [weak self] in
            guard let self else { return }
            self.lock.lock(); evict(self); self.lock.unlock()
        }
    }

    /// プレビューのプロキシを使うか。`lookup` は元のパスからプロキシのパスを返す(無ければ nil)。
    /// 書き出しで使う `RenderAssets` には呼ばない(既定はオフ)。
    public func setPreviewProxies(_ on: Bool, lookup: ((String) -> String?)? = nil) {
        lock.lock(); defer { lock.unlock() }
        useProxies = on
        proxyLookup = lookup
        proxyCache = [:]
    }

    /// 読むファイル: プレビューで、設定がオンでプロキシがあるときだけプロキシ。書き出しは常に元の素材。
    /// ロックを持って呼ぶこと。
    func sourcePathLocked(_ path: String) -> String {
        guard useProxies, !exportMode || previewSession, let lookup = proxyLookup else { return path }
        if let c = proxyCache[path] { return c ?? path }
        let p = lookup(path)
        proxyCache[path] = .some(p)
        return p ?? path
    }

    /// テスト・検証用: 今この素材を読むときのファイル(プロキシがあればそれ)。
    public func sourcePath(for path: String) -> String {
        lock.lock(); defer { lock.unlock() }
        return sourcePathLocked(path)
    }

    /// 画像(ImageIO)。パスをキーにキャッシュする。
    public func image(at path: String) -> CGImage? {
        lock.lock()
        if let i = images[path] { budget?.touch(budgetKey("image", path)); lock.unlock(); return i }
        if missingImages.contains(path) { lock.unlock(); return nil }
        let url = URL(fileURLWithPath: path)
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            missingImages.insert(path)
            lock.unlock()
            return nil
        }
        images[path] = img
        let mgr = budget
        lock.unlock()
        let cost = img.bytesPerRow > 0 ? img.bytesPerRow * img.height : img.width * img.height * 4
        registerBudget(mgr, key: budgetKey("image", path), cost: cost) { $0.images[path] = nil }
        return img
    }

    /// アニメーション画像のタイミング。静止画(1 コマ)・読めないファイルは nil(結果もキャッシュして毎回開かない)。
    public func animationTiming(at path: String) -> AnimatedImageTiming? {
        lock.lock()
        if let t = animationTimings[path] { lock.unlock(); return t }
        lock.unlock()
        let t = AnimatedImage.timing(atPath: path)
        lock.lock(); animationTimings[path] = .some(t); lock.unlock()
        return t
    }

    /// アニメーション画像の `frameIndex` コマ目。0 コマ目は `image(at:)` と同じ結果・同じキャッシュ(静止画の経路は変えない)。
    /// 範囲外の番号は nil。コマごとに覚え、メモリ予算にも載せる。
    public func image(at path: String, frameIndex: Int) -> CGImage? {
        if frameIndex <= 0 { return image(at: path) }
        let key = "\(path)\u{1e}frame\(frameIndex)"
        lock.lock()
        if let i = images[key] { budget?.touch(budgetKey("image", key)); lock.unlock(); return i }
        if missingImages.contains(key) { lock.unlock(); return nil }
        let url = URL(fileURLWithPath: path)
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              frameIndex < CGImageSourceGetCount(src),
              let img = CGImageSourceCreateImageAtIndex(src, frameIndex, nil) else {
            missingImages.insert(key)
            lock.unlock()
            return nil
        }
        images[key] = img
        let mgr = budget
        lock.unlock()
        let cost = img.bytesPerRow > 0 ? img.bytesPerRow * img.height : img.width * img.height * 4
        registerBudget(mgr, key: budgetKey("image", key), cost: cost) { $0.images[key] = nil }
        return img
    }

    /// アニメーション画像用(連番画像を取り込んだ APNG など): クリップ内時刻 `elapsed`(秒)にそのパスが出すコマの画像。
    /// 中身は `tachieImage(at:elapsed:)` と同じ(立ち絵と汎用の両方から使う)。
    public func animatedImage(at path: String, elapsed: Double) -> CGImage? {
        tachieImage(at: path, elapsed: elapsed)
    }

    /// 立ち絵用: クリップ内時刻 `elapsed`(秒)にそのパスが出すコマの画像。静止画は `image(at:)` と同じ。
    public func tachieImage(at path: String, elapsed: Double) -> CGImage? {
        guard let timing = animationTiming(at: path) else { return image(at: path) }
        return image(at: path, frameIndex: timing.frameIndex(at: elapsed))
    }

    /// 口パク用のエンベロープ: チャンネル 0 の 1/60 秒ごとの RMS(renderer.js getBuffer と同じ)。
    public func mouthEnvelope(for path: String) -> [Float]? {
        lock.lock()
        if let e = envelopes[path] { budget?.touch(budgetKey("envelope", path)); lock.unlock(); return e }
        if missingEnvelopes.contains(path) { lock.unlock(); return nil }
        guard let env = Self.computeEnvelope(path) else {
            missingEnvelopes.insert(path)
            lock.unlock()
            return nil
        }
        envelopes[path] = env
        let mgr = budget
        lock.unlock()
        registerBudget(mgr, key: budgetKey("envelope", path), cost: env.count * 4) { $0.envelopes[path] = nil }
        return env
    }

    /// 口の開閉(`MouthGate` のヒステリシス)を 1/60 秒ごとに。エンベロープから決まるので、結果も素材ごとにキャッシュする。
    public func mouthStates(for path: String) -> [Bool]? {
        guard let env = mouthEnvelope(for: path) else { return nil }
        lock.lock()
        if let s = mouthStateCache[path] { budget?.touch(budgetKey("mouth", path)); lock.unlock(); return s }
        let s = MouthGate.states(env)
        mouthStateCache[path] = s
        let mgr = budget
        lock.unlock()
        registerBudget(mgr, key: budgetKey("mouth", path), cost: s.count) { $0.mouthStateCache[path] = nil }
        return s
    }

    /// あいうえお口パク: コマ(1/60 秒)ごとの口の形。セリフの文字・音声・使う範囲が同じならキャッシュを返す。作れなければ nil。
    public func visemes(src: String, text: String, offset: Double, duration: Double) -> [Viseme]? {
        // サイドカー(VOICEVOX のモーラタイミング)があれば優先。更新時刻をキーに含め、有無・差し替えがキャッシュへ反映される
        let sidecar = VoicevoxMora.sidecarURL(forWav: src)
        let stamp = (try? FileManager.default.attributesOfItem(atPath: sidecar.path)[.modificationDate] as? Date)?.timeIntervalSince1970
        // スタンプは text より前の独立フィールドにする(text の末尾へ連結すると "|vv<mtime>" を含む text とキーが衝突し得る)
        let key = "\(src)\u{1f}\(offset)\u{1f}\(duration)\u{1f}\(stamp.map { String($0) } ?? "-")\u{1f}\(text)"
        lock.lock()
        if let c = visemeCache[key] { budget?.touch(budgetKey("viseme", key)); lock.unlock(); return c }
        lock.unlock()
        var result: [Viseme]? = nil
        if let env = mouthEnvelope(for: src) {
            let lo = Int(floor(offset * LipSync.envelopeRate)), hi = Int(ceil((offset + duration) * LipSync.envelopeRate))
            if stamp != nil, let data = try? Data(contentsOf: sidecar), let segs = VoicevoxMora.decodeSidecar(data) {
                let clo = max(0, lo), chi = min(env.count, max(lo, hi))
                if clo < chi {
                    var frames = LipSync.timedFrames(segments: segs, frameCount: env.count)
                    for k in 0..<env.count where k < clo || k >= chi { frames[k] = .closed }
                    result = frames
                }
            } else {
                result = LipSync.frames(moras: LipSync.moras(of: text), envelope: env, range: lo..<max(lo, hi))
            }
        }
        lock.lock(); visemeCache[key] = .some(result); let mgr = budget; lock.unlock()
        registerBudget(mgr, key: budgetKey("viseme", key), cost: (result?.count ?? 0) * 64) { $0.visemeCache[key] = nil }
        return result
    }

    /// プロジェクトの合成音声(書き出しと同じミックス)の 1/60 秒ごとの RMS(プロジェクトの時刻 0 から)。
    /// ビジュアライザが使う。音に関わる内容が同じならキャッシュを返す。作れなければ nil。
    public func mixEnvelope(for project: Project) -> [Float]? {
        let key = Self.mixKey(project)
        lock.lock(); defer { lock.unlock() }
        if key == mixEnvelopeKey, let v = mixEnvelopeValue { return v }
        guard let env = Self.computeMix(project, assets: self, wantMono: false)?.env else { return nil }
        mixEnvelopeKey = key
        mixEnvelopeValue = env
        return env
    }

    /// ビジュアライザの入力にする音声だけを残したプロジェクト。`source` が nil か、見つからない・音の無いクリップなら nil(合成音声全体を使う)。
    public static func vizSourceProject(_ project: Project, source: String?) -> Project? {
        guard let id = source, let c = project.allClips.first(where: { $0.id == id }),
              [ClipType.audio, .voice, .video].contains(c.type) else { return nil }
        var p = project
        var tr = Track()
        tr.clips = [c]
        p.tracks = [tr]
        return p
    }

    /// ビジュアライザの音量エンベロープ。`source` があればそのクリップだけの音(クリップの位置・速度・エフェクトを含む)。
    public func vizEnvelope(for project: Project, source: String?) -> [Float]? {
        guard let sp = Self.vizSourceProject(project, source: source) else { return mixEnvelope(for: project) }
        let key = Self.mixKey(sp)
        lock.lock()
        if let v = vizEnvelopes[key] { budget?.touch(budgetKey("vizEnv", key)); lock.unlock(); return v }
        guard let env = Self.computeMix(sp, assets: self, wantMono: false)?.env else { lock.unlock(); return nil }
        let mgr = budget
        let dropped = vizEnvelopes.count >= 8 ? Array(vizEnvelopes.keys) : []
        if !dropped.isEmpty { vizEnvelopes.removeAll() }
        vizEnvelopes[key] = env
        lock.unlock()
        dropped.forEach { mgr?.remove(budgetKey("vizEnv", $0), callEvict: false) }
        registerBudget(mgr, key: budgetKey("vizEnv", key), cost: env.count * 4) { $0.vizEnvelopes[key] = nil }
        return env
    }

    /// ビジュアライザのスペクトル(コマ k・帯 b は `[k * count + b]`、1/60 秒ごと、0〜1、平滑化済み)。作れなければ nil。
    public func vizSpectrum(for project: Project, source: String?, count: Int) -> [Float]? {
        let sp = Self.vizSourceProject(project, source: source) ?? project
        let key = Self.mixKey(sp) + "|\(count)"
        lock.lock()
        if let v = vizSpectra[key] { budget?.touch(budgetKey("vizSpec", key)); lock.unlock(); return v }
        guard let mix = Self.computeMix(sp, assets: self, wantMono: true), let mono = mix.mono else { lock.unlock(); return nil }
        let out = SpectrumAnalyzer.analyze(mono: mono, sampleRate: mix.sampleRate, count: count, frames: mix.env.count)
        let mgr = budget
        let dropped = vizSpectra.count >= 8 ? Array(vizSpectra.keys) : []
        if !dropped.isEmpty { vizSpectra.removeAll() }
        vizSpectra[key] = out
        lock.unlock()
        dropped.forEach { mgr?.remove(budgetKey("vizSpec", $0), callEvict: false) }
        registerBudget(mgr, key: budgetKey("vizSpec", key), cost: out.count * 4) { $0.vizSpectra[key] = nil }
        return out
    }

    /// プロジェクト中のビジュアライザが使う解析を先に作っておく(再生の最初のコマで待たされないように)。
    public func prepareVisualizers(for project: Project) {
        for c in project.allClips where c.type == .visualizer {
            let vz = c.visualizerOrDefault
            if vz.isSpectrum { _ = vizSpectrum(for: project, source: vz.source, count: vz.countOrDefault) }
            else { _ = vizEnvelope(for: project, source: vz.source) }
        }
    }

    /// 音に関わる部分の指紋。実際のミックス(`AudioMixer`)が使う平坦化した音のクリップと、
    /// レイヤーから掛かるゲインで作る(複合・シーンの中身の変更でも変わる)。映像・文字だけの変更では変わらない。
    static func mixKey(_ project: Project) -> String {
        struct Entry: Encodable { let clip: Clip; let l: Float; let r: Float }
        let parts = CompoundEditing.audibleClipsWithTrackMix(in: project)
            .filter { [ClipType.audio, .voice, .video].contains($0.clip.type) }
            .map { Entry(clip: $0.clip, l: $0.mix.l, r: $0.mix.r) }
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        guard let data = try? enc.encode(parts) else { return UUID().uuidString }
        return String(decoding: data, as: UTF8.self)
    }

    struct MixAnalysis { var env: [Float]; var mono: [Float]?; var sampleRate: Double }

    static func computeMix(_ project: Project, assets: RenderAssets, wantMono: Bool) -> MixAnalysis? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mc-viz-mix-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: url) }
        guard let dur = try? AudioMixer.mixdown(project: project, assets: assets, to: url, vst3Provider: assets.currentVST3Provider) else { return nil }
        // 音が 1 つも無いときは書かれないことがある。その場合は無音の長さ分の 0
        guard FileManager.default.fileExists(atPath: url.path),
              let file = try? AVAudioFile(forReading: url) else {
            let n = Int((dur * 60).rounded(.up))
            return MixAnalysis(env: [Float](repeating: 0, count: n), mono: wantMono ? [] : nil, sampleRate: 48000)
        }
        let frames = AVAudioFrameCount(file.length)
        guard frames > 0,
              let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames),
              (try? file.read(into: buf)) != nil,
              let ch = buf.floatChannelData else { return MixAnalysis(env: [], mono: wantMono ? [] : nil, sampleRate: 48000) }
        let n = Int(buf.frameLength)
        let nch = Int(file.processingFormat.channelCount)
        let step = max(1, Int(file.processingFormat.sampleRate / 60))
        var env = [Float](repeating: 0, count: (n + step - 1) / step)
        for i in 0..<env.count {
            let s = i * step, e = min(n, s + step)
            var sum: Float = 0
            for c in 0..<nch {
                let data = ch[c]
                var j = s
                while j < e { sum += data[j] * data[j]; j += 1 }
            }
            env[i] = (sum / Float(max(1, (e - s) * nch))).squareRoot()
        }
        var mono: [Float]? = nil
        if wantMono {
            var m = [Float](repeating: 0, count: n)
            for c in 0..<nch { for j in 0..<n { m[j] += ch[c][j] } }
            if nch > 1 { let k = 1 / Float(nch); for j in 0..<n { m[j] *= k } }
            mono = m
        }
        return MixAnalysis(env: env, mono: mono, sampleRate: file.processingFormat.sampleRate)
    }

    static func computeEnvelope(_ path: String) -> [Float]? {
        guard let file = try? AVAudioFile(forReading: URL(fileURLWithPath: path)) else { return nil }
        let frames = AVAudioFrameCount(file.length)
        guard frames > 0,
              let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames),
              (try? file.read(into: buf)) != nil,
              let ch = buf.floatChannelData else { return nil }
        let n = Int(buf.frameLength)
        let step = max(1, Int(file.processingFormat.sampleRate / 60))
        let data = ch[0]
        var env = [Float](repeating: 0, count: (n + step - 1) / step)
        for i in 0..<env.count {
            var sum: Float = 0
            let s = i * step, e = min(n, s + step)
            var j = s
            while j < e { sum += data[j] * data[j]; j += 1 }
            env[i] = (sum / Float(step)).squareRoot()
        }
        return env
    }

    /// 書き出しモード: 動画フレームを AVAssetReader で前から順に読む(時刻が戻ったときだけ generator)。
    /// `preview: true` はプレビューの再生(順次読み)。プロキシが使えるのはこの場合だけ(書き出しは preview を付けない)。
    public func beginExportMode(preview: Bool = false) {
        lock.lock()
        exportMode = true
        previewSession = preview
        sessionVideoScale = preview ? previewVideoScale : 1   // 書き出しは常に等倍
        lock.unlock()
    }

    /// 書き出しモードを終えて、読み取り用のリソースを手放す。
    public func endExportMode() {
        lock.lock()
        exportMode = false
        previewSession = false
        sessionVideoScale = 1
        let seqs = sequentials
        let revs = reversers
        sequentials = [:]
        reversers = [:]
        lock.unlock()
        seqs.values.forEach { $0.close() }
        revs.values.forEach { $0.close() }
    }

    /// 動画の time 秒のフレーム。通常はパスごとに generator、書き出しモードでは順次読み。
    /// - `reverse`: 逆再生のクリップ。書き出しモードでは、後ろから読んだ区間をメモリの束に置いて返す(`ReverseVideoFrames`)。
    /// - `exact`: 速度が変わる・逆再生・フリーズのクリップ。generator の許容幅を 0 にして「その時刻に出ているコマ」を返す
    ///   (書き出しの順次読みと同じコマになる)。速度 1 の順再生は従来どおり(許容幅 1/120 秒)。
    /// - `fallbackToLastGood`: 停止中のプレビュー描画だけが true にする。取得に失敗したとき、
    ///   広許容幅の再試行と直前の正常コマで受ける(真っ黒にしない)。
    ///   書き出し・静止画・サムネイルなどファイルに書く経路は false のまま
    ///   (別時刻のコマを黙って書かないため)。
    public func videoFrame(path: String, time: Double, reverse: Bool = false, exact: Bool = false, fallbackToLastGood: Bool = false) -> CGImage? {
        let img = videoFrameUncounted(path: path, time: time, reverse: reverse, exact: exact, fallbackToLastGood: fallbackToLastGood)
        if let img {
            lock.lock()
            if videoSizes[path] == nil {
                // プロキシのコマは小さいので、大きさは元の素材から取る(プレビューの取っ手・配置の計算に使う)
                // プレビュー縮小のコマも同じ(配置・取っ手が縮小に引きずられないように)
                let proxied = sourcePathLocked(path) != path || (previewSession && sessionVideoScale < 1)
                lock.unlock()
                let size = proxied ? Self.naturalSize(ofVideo: path) ?? CGSize(width: img.width, height: img.height) : CGSize(width: img.width, height: img.height)
                lock.lock()
                if videoSizes[path] == nil { videoSizes[path] = size }
            }
            lock.unlock()
        }
        return img
    }

    /// 一度でもフレームを読んだ動画の大きさ(プレビューの取っ手用)。まだなら nil。
    public func knownVideoSize(path: String) -> CGSize? {
        lock.lock(); defer { lock.unlock() }
        return videoSizes[path]
    }

    /// 動画の自然な大きさ(向き補正後)。コマはデコードしない(トラックのメタデータだけ)ので、
    /// メインスレッドのレイアウト計算(`Renderer.objectSize`)から呼んでもコマ取得で固まらない。
    /// 読めなければ nil。結果はキャッシュする(素材が差し替わったら `isMissingVideoLocked` 側で消える)。
    public func videoNaturalSize(path: String) -> CGSize? {
        lock.lock()
        if let s = naturalSizes[path] { lock.unlock(); return s }
        lock.unlock()
        let sig = Self.fileSignature(path)
        lock.lock()
        if naturalSizeFailures[path] == sig { lock.unlock(); return nil }
        lock.unlock()
        let s = Self.naturalSize(ofVideo: path)
        lock.lock()
        if let s { naturalSizes[path] = s; naturalSizeFailures[path] = nil }
        else { naturalSizeFailures[path] = sig }
        lock.unlock()
        return s
    }

    /// 元の素材の大きさ(向きを直した後)。読めなければ nil。
    static func naturalSize(ofVideo path: String) -> CGSize? {
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        guard let t = asset.tracks(withMediaType: .video).first else { return nil }
        let r = CGRect(origin: .zero, size: t.naturalSize).applying(t.preferredTransform)
        return CGSize(width: abs(r.width), height: abs(r.height))
    }

    private func videoFrameUncounted(path: String, time: Double, reverse: Bool, exact: Bool, fallbackToLastGood: Bool) -> CGImage? {
        lock.lock()
        let src = sourcePathLocked(path)     // プロキシを読むのはプレビューだけ
        if exportMode, reverse {   // 読めない記録があっても束は作る(読み側が失敗を自分で判断する。記録で止めると1回の失敗で以後全コマが黒くなる)
            var rev = reversers[src]
            if rev == nil {
                rev = ReverseVideoFrames(url: URL(fileURLWithPath: src)) { [unowned self] t in self.generatorFrame(path: src, time: t, exact: true) }
                reversers[src] = rev
            }
            lock.unlock()
            return rev?.frame(at: time)
        }
        if exportMode {   // 同上(順次読み)
            // 鍵に exact を含める(フォールバックの取り方がクロージャに固定されるので、違う exact のクリップと使い回さない)
            let seqKey = "\(src)|exact:\(exact)"
            var seq = sequentials[seqKey]
            if seq == nil {
                let scale = previewSession ? sessionVideoScale : 1
                seq = SequentialVideoFrames(url: URL(fileURLWithPath: src), scale: scale) { [unowned self] t in self.generatorFrame(path: src, time: t, exact: exact) }
                sequentials[seqKey] = seq
            }
            lock.unlock()
            return seq?.frame(at: time)
        }
        lock.unlock()
        // 呼び出し側が明示したときだけ、取得失敗を再試行と直前の正常コマで受ける
        return generatorFrame(path: src, time: time, exact: exact || reverse, fallbackToLastGood: fallbackToLastGood)
    }

    private static func fileSignature(_ path: String) -> String {
        guard let a = try? FileManager.default.attributesOfItem(atPath: path) else { return "" }
        let m = (a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(m)/\((a[.size] as? NSNumber)?.int64Value ?? -1)"
    }

    /// lock を持った状態で呼ぶ。読めなかった記録があり、ファイルが記録時から変わっていなければ true。変わっていたら記録を消して false。
    private func isMissingVideoLocked(_ path: String) -> Bool {
        guard let sig = missingVideos[path] else { return false }
        if Self.fileSignature(path) == sig { return true }
        missingVideos[path] = nil
        // 読めなかったときの generator(古い asset を抱えている)も捨てて、作り直す
        for k in generators.keys where k == path || k.hasPrefix(path + "\u{0}") { generators[k] = nil }
        firstFrameTimes[path] = nil
        naturalSizes[path] = nil
        naturalSizeFailures[path] = nil
        lastGoodFrames[path] = nil
        lastGoodOrder.removeAll { $0 == path }
        return false
    }

    /// 素材の色タグが BT.601 かどうか(形式記述の拡張から読む)。M-1 の付け替え判定用。
    /// タグが両方とも無い素材は、デコーダがピクセルバッファへ付ける既定と揃えるため
    /// 解像度で決める。既定の境界は実測で「長辺が 720 以上なら 709、それ未満は 601」
    /// (720×480 や 854×480 も 709)。バッファ側の判定と食い違うと、書き出しと
    /// プレビューで色がずれる(OpticalFlowTests の書き出し比較で実測)。
    /// 寸法が取れないときは付け替えない側(false)に倒す。
    static func assetTaggedBT601(_ asset: AVAsset) -> Bool {
        guard let track = asset.tracks(withMediaType: .video).first else { return false }
        var matrix: String?, primaries: String?
        if let fd = track.formatDescriptions.first,
           let ext = CMFormatDescriptionGetExtensions(fd as! CMFormatDescription) as? [String: Any] {
            matrix = ext[kCVImageBufferYCbCrMatrixKey as String] as? String
            primaries = ext[kCVImageBufferColorPrimariesKey as String] as? String
        }
        if matrix == nil && primaries == nil {
            let size = track.naturalSize
            guard size.width > 0, size.height > 0 else { return false }
            return max(size.width, size.height) < 720
        }
        return FrameColorSpace.isBT601(matrix: matrix, primaries: primaries)
    }

    /// AVAssetImageGenerator で任意時刻のフレームを取る(正確・低速)。
    /// generator の使用は `generatorLock` で直列化する(同時使用で固まるため)。
    /// `fallbackToLastGood` は停止中のプレビュー経路専用(書き出し経路からは false で呼ぶこと)：
    /// 通常の取得に失敗したら許容幅を広げた新規 generator で 1 回だけ取り直し
    /// (セグメント連結 mp4 等で、狭い許容幅では失敗する時刻があるため)、
    /// それでも取れなければ直前の正常コマを返す(真っ黒にしない)。
    /// 書き出し経路では再試行も直前コマも使わない(違う時刻のコマを黙って書き出さないため)。
    /// 素材自体が読めない記録(missingVideos)があるときは直前コマも返さない
    /// (「素材なし」の札を出す側に倒す)。
    func generatorFrame(path: String, time: Double, exact: Bool = false, fallbackToLastGood: Bool = false) -> CGImage? {
        generatorLock.lock()
        defer { generatorLock.unlock() }
        if let img = generatorFrameLocked(path: path, time: time, exact: exact) {
            if fallbackToLastGood { rememberLastGood(img, path: path) }
            return img
        }
        guard fallbackToLastGood else { return nil }
        if let img = generatorFrameWideRetry(path: path, time: time) {
            rememberLastGood(img, path: path)
            return img
        }
        lock.lock(); defer { lock.unlock() }
        if missingVideos[path] != nil { return nil }
        guard let good = lastGoodFrames[path], good.signature == Self.fileSignature(path) else { return nil }
        return good.img
    }

    /// 直前の正常コマを覚える(縮小コマは大きさが違うので対象外)。`generatorLock` を持って呼ぶこと。
    private func rememberLastGood(_ img: CGImage, path: String) {
        lock.lock(); defer { lock.unlock() }
        let scale = previewSession ? sessionVideoScale : 1
        guard scale >= 1 else { return }
        if lastGoodFrames[path] == nil { lastGoodOrder.append(path) }
        lastGoodFrames[path] = (img, Self.fileSignature(path))
        while lastGoodOrder.count > 4 {
            let old = lastGoodOrder.removeFirst()
            lastGoodFrames[old] = nil
        }
    }

    /// 許容幅を無制限にした新規 generator で最も近いコマを取る。`generatorLock` を持って呼ぶこと。
    private func generatorFrameWideRetry(path: String, time: Double) -> CGImage? {
        lock.lock()
        if isMissingVideoLocked(path) { lock.unlock(); return nil }
        let scale = previewSession ? sessionVideoScale : 1
        lock.unlock()
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: path)))
        g.appliesPreferredTrackTransform = true
        g.requestedTimeToleranceBefore = .positiveInfinity
        g.requestedTimeToleranceAfter = .positiveInfinity
        if scale < 1, let nat = Self.naturalSize(ofVideo: path) {
            g.maximumSize = Self.scaledPixelSize(nat, scale: scale)
        }
        let t = CMTime(seconds: max(0, time), preferredTimescale: 600)
        return try? g.copyCGImage(at: t, actualTime: nil)
    }

    /// `generatorFrame` の本体。`generatorLock` を持って呼ぶこと。
    private func generatorFrameLocked(path: String, time: Double, exact: Bool = false) -> CGImage? {
        lock.lock()
        if isMissingVideoLocked(path) { lock.unlock(); return nil }
        // プレビュー再生中だけ縮小。キーに印を足して、等倍・exact の generator と混ざらないようにする
        let scale = previewSession ? sessionVideoScale : 1
        let shrink = scale < 1
        var key = shrink ? path + "\u{0}scale\(scale)" : path
        if exact { key += "\u{0}exact" }
        var gen = generators[key]
        if gen == nil {
            let g = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: path)))
            g.appliesPreferredTrackTransform = true
            if shrink, let nat = Self.naturalSize(ofVideo: path) {
                g.maximumSize = Self.scaledPixelSize(nat, scale: scale)
            }
            let tol = exact ? CMTime.zero : CMTime(value: 1, timescale: 120)
            g.requestedTimeToleranceBefore = tol
            g.requestedTimeToleranceAfter = tol
            generators[key] = g
            gen = g
        }
        lock.unlock()
        guard let g = gen else { return nil }
        // exact は「その時刻に出ているコマ」。計算の誤差で 1 コマ手前にならないよう 1 ms 足す(順次読みの許容と同じ)
        // 素材の終わりを越えた時刻は最後のコマ(書き出しの順次読み `SequentialVideoFrames` と同じ)。
        // 越えた時刻を失敗扱いにすると、その素材が「見つからない」として記録され、以後のコマが全部黒になる。
        let total = g.asset.tracks(withMediaType: .video).first?.timeRange.end.seconds ?? g.asset.duration.seconds   // 終わりの基準は映像トラック(音声のほうが長い素材で、映像の無い時刻を要求して失敗しないように)
        let wanted = max(0, time + (exact ? 0.001 : 0))
        var clamped = total.isFinite && total > 0 ? min(wanted, max(0, total - 0.002)) : wanted
        // 逆に、最初のコマより前の時刻は、そのコマに寄せる。映像トラックが遅れて始まるファイル
        // (例: 最初のコマが約 0.023 秒の位置にある mp4)では、0 秒の要求が許容幅の外になって失敗し、
        // 終わり側と同じく「見つからない」に記録されて以後のコマが全部黒になるため。
        let first = firstFrameTime(path: path, asset: g.asset)
        if first > 0 { clamped = max(clamped, first + 0.001) }
        let t = CMTime(seconds: clamped, preferredTimescale: 600)
        if let img = try? g.copyCGImage(at: t, actualTime: nil) {
            return FrameColorSpace.normalized(img, sourceTaggedBT601: Self.assetTaggedBT601(g.asset))   // M-1
        }
        // 「読めない」記録は映像トラック自体が無い(開けない)ときだけ。特定の時刻の失敗でファイル全体を
        // 記録すると、書き出しの順次読みまで止まって以後全コマが黒くなる
        if g.asset.tracks(withMediaType: .video).isEmpty {
            lock.lock(); missingVideos[path] = Self.fileSignature(path); lock.unlock()
        }
        return nil
    }

    /// 最初のコマが出る時刻(素材の時間軸)。映像トラックの先頭に空の区間があるファイルでは 0 より
    /// 大きくなる(空でない最初の区間の開始)。トラックや区間が読めなければ 0(= 先頭から映像がある)。
    private func firstFrameTime(path: String, asset: AVAsset) -> Double {
        lock.lock()
        if let v = firstFrameTimes[path] { lock.unlock(); return v }
        lock.unlock()
        let start = asset.tracks(withMediaType: .video).first
            .flatMap { tr in tr.segments.first(where: { !$0.isEmpty })?.timeMapping.target.start.seconds } ?? 0
        let v = start.isFinite && start > 0 ? start : 0
        lock.lock(); firstFrameTimes[path] = v; lock.unlock()
        return v
    }
}
