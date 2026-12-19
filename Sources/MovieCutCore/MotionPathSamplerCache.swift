import Foundation

// MARK: - モーションパス・サンプラーのフレーム跨ぎキャッシュ

/// サンプラーの指紋。キャッシュの正しさはこの等値比較だけで担保する。
///
/// 含めるもの(cache-design 確定構造):
/// - 生の x キー列・生の y キー列(順序込み。近接 1e-9 統合の先勝ちがキー順に依存するため)
/// - 静的な x / y 設定値(キーが無い軸は設定値で評価されるため、設定値の変更も拾う)
/// - positionPath 本体
/// - クリップ種別(評価のクランプに効く入力のため)
///
/// NaN を含むキー列どうしの比較は要素比較では常に不一致(=再構築で安全側)。ただし未変更の
/// 同一バッファどうしは配列 == の高速パスで一致するが、その場合は入力が文字通り同一なので正しい。
/// ハッシュ化はしない。衝突時の誤判定は「古い経路で描く」目に見える不具合になるため、
/// 600 点でも µs 級で済む等値比較を使う。
///
/// 網羅性: 構築側(`Animation.buildMotionPathSampler`)が読む Clip フィールドは
/// keyframes["x"] / keyframes["y"] と staticValue("x") / ("y") のみで、指紋が網羅している
/// (ラウンド7のゲート条件で実コード確認済み)。構築側の入力が増えたら指紋にも足すこと。
struct MotionPathSamplerFingerprint: Equatable {
    var xs: [Keyframe]
    var ys: [Keyframe]
    var staticX: Double
    var staticY: Double
    var positionPath: String?
    var clipType: ClipType

    init(_ clip: Clip) {
        xs = clip.keyframes["x"] ?? []
        ys = clip.keyframes["y"] ?? []
        staticX = clip.staticValue(of: "x")
        staticY = clip.staticValue(of: "y")
        positionPath = clip.positionPath
        clipType = clip.type
    }

    /// 指紋が保持するキー列コピーの概算メモリ(バイト)。総量上限の計上に含める
    /// (編集後はキャッシュ側が配列を単独所有し得るため、実メモリとして数える)。
    var estimatedBytes: Int {
        (xs.count + ys.count) * MemoryLayout<Keyframe>.stride + 64
    }
}

/// 構築済み `MotionPathSampler` のフレーム跨ぎキャッシュ(1段のみ)。
///
/// - スロットはクリップ ID ごとに1つ。指紋が不一致なら中身を置換する
///   (指紋をキーに含めると、ドラッグのたびに大きなエントリが残り続けるため)。
/// - 上限は総量(バイト)+件数の二本立て。既定値は下の定数1か所(暫定 16MB / 32件)。
/// - 退避は最終利用の古い順。正しさは指紋の等値比較で担保されるため、退避順が結果に影響しない。
/// - ロックは取得と挿入だけに掛け、構築中は保持しない(二重構築は許容する。
///   書き出しスレッドがプレビューを止めないため)。sampler は不変なので取得後の並行 sample は安全。
///
/// NSCache は採用しなかった: 退避が不確定で上限の検証ができないことと、
/// 「ID ごとに1スロット+指紋置換」の意味論をそのまま表せないため。
/// 保持はプロジェクトを開いている間のセッション内のみ(ディスクには出さない)。
public final class MotionPathSamplerCache: @unchecked Sendable {
    /// 総量上限の既定値(バイト)。上限値はこの1か所で決める。
    public static let defaultMaxBytes = 16 * 1024 * 1024
    /// 件数上限の既定値。
    public static let defaultMaxCount = 32

    public let maxBytes: Int
    public let maxCount: Int

    private struct Entry {
        var fingerprint: MotionPathSamplerFingerprint
        var sampler: MotionPathSampler
        var bytes: Int
        var lastAccess: UInt64
    }

    private var entries: [String: Entry] = [:]
    private var totalBytes = 0
    private var clock: UInt64 = 0
    private let lock = NSLock()

    public init(maxBytes: Int = MotionPathSamplerCache.defaultMaxBytes,
                maxCount: Int = MotionPathSamplerCache.defaultMaxCount) {
        self.maxBytes = max(0, maxBytes)
        self.maxCount = max(0, maxCount)
    }

    /// クリップのサンプラーを返す。キャッシュに無い・指紋が変わっていれば `build` で構築する。
    /// `build` が nil を返したら(キー列が無い等)スロットも消し、nil を返す。
    public func sampler(for clip: Clip, build: () -> MotionPathSampler?) -> MotionPathSampler? {
        let fingerprint = MotionPathSamplerFingerprint(clip)
        lock.lock()
        if var entry = entries[clip.id], entry.fingerprint == fingerprint {
            clock &+= 1
            entry.lastAccess = clock
            entries[clip.id] = entry
            lock.unlock()
            return entry.sampler
        }
        lock.unlock()

        // 構築中はロックを保持しない
        guard let built = build() else {
            lock.lock()
            if let old = entries.removeValue(forKey: clip.id) { totalBytes -= old.bytes }
            lock.unlock()
            return nil
        }

        let bytes = built.estimatedTableBytes + fingerprint.estimatedBytes
        lock.lock()
        if let old = entries.removeValue(forKey: clip.id) { totalBytes -= old.bytes }
        if bytes <= maxBytes {
            clock &+= 1
            entries[clip.id] = Entry(fingerprint: fingerprint, sampler: built, bytes: bytes, lastAccess: clock)
            totalBytes += bytes
            evictIfNeeded()
        }
        lock.unlock()
        return built
    }

    /// ロック保持中に呼ぶ。上限を超えている間、最終利用が最も古いエントリから捨てる。
    private func evictIfNeeded() {
        while entries.count > maxCount || totalBytes > maxBytes {
            guard let victim = entries.min(by: { $0.value.lastAccess < $1.value.lastAccess }) else { break }
            entries.removeValue(forKey: victim.key)
            totalBytes -= victim.value.bytes
        }
    }

    /// テスト・診断用: 現在保持しているエントリ数。
    public var entryCount: Int {
        lock.lock(); defer { lock.unlock() }
        return entries.count
    }

    /// テスト・診断用: そのクリップ ID のスロットがあるか。
    public func contains(clipId: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return entries[clipId] != nil
    }

    /// 全スロットを捨てる(プロジェクトを閉じるとき用)。
    public func removeAll() {
        lock.lock()
        entries.removeAll()
        totalBytes = 0
        lock.unlock()
    }
}
