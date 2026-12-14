import Foundation

/// 外部から入ってくるファイル(プロジェクト・復元の写し・字幕・フォント・PSD)の上限と、安全な読み込み。
/// 壊れた・悪意のあるファイルで、クラッシュ・固まり・巨大なメモリ確保が起きないようにする。
public enum InputLimits {
    public static let maxProjectBytes = 64 * 1024 * 1024
    public static let maxRecoveryBytes = 96 * 1024 * 1024
    public static let maxSubtitleBytes = 8 * 1024 * 1024
    public static let maxFontBytes = 64 * 1024 * 1024
    /// 取り込み(他ソフトのファイル)の上限。
    public static let maxPrprojBytes = 256 * 1024 * 1024
    public static let maxFcpXmlBytes = 256 * 1024 * 1024
    public static let maxYmmpBytes = 128 * 1024 * 1024
    public static let maxScriptCSVBytes = 16 * 1024 * 1024
    public static let maxPSDBytes = 2 * 1024 * 1024 * 1024
    /// JSON の入れ子の深さ(複合クリップの入れ子を含めて十分余裕のある値)。
    public static let maxJSONDepth = 64
    public static let maxTracks = 2_000
    public static let maxClips = 100_000

    /// 保存するプロジェクトの JSON が、読み込み側の上限(`maxProjectBytes`)を超えていないか調べる。
    /// 超えたら投げる(保存しても開けないファイルを作らない)。読む側(`Project.decode`)と同じ上限を使う。
    public static func checkProjectSizeForSave(_ data: Data) throws {
        guard data.count <= maxProjectBytes else { throw Failure.tooLarge(what: "プロジェクトファイル", limit: maxProjectBytes) }
    }

    public enum Failure: Error, Equatable, LocalizedError {
        case tooLarge(what: String, limit: Int)
        case tooDeep
        case tooMany(String)
        case notRegularFile
        public var errorDescription: String? {
            switch self {
            case .tooLarge(let what, let limit): return "\(what)が大きすぎます(上限 \(limit / 1_048_576) MB)。"
            case .tooDeep: return "ファイルの入れ子が深すぎるので読み込みません。"
            case .tooMany(let what): return "\(what)が多すぎるので読み込みません。"
            case .notRegularFile: return "通常のファイルではないので読み込みません。"
            }
        }
    }

    /// 通常のファイルで、`limit` バイト以下なら中身を読む。シンボリックリンク・特殊ファイル・大きすぎるものは断る。
    public static func readFile(_ url: URL, limit: Int, what: String, allowSymlink: Bool = true) throws -> Data {
        var st = stat()
        guard (allowSymlink ? stat(url.path, &st) : lstat(url.path, &st)) == 0 else { throw CocoaError(.fileReadNoSuchFile) }
        guard (st.st_mode & S_IFMT) == S_IFREG else { throw Failure.notRegularFile }
        guard st.st_size <= Int64(limit) else { throw Failure.tooLarge(what: what, limit: limit) }
        let data = try Data(contentsOf: url)
        guard data.count <= limit else { throw Failure.tooLarge(what: what, limit: limit) }
        return data
    }

    /// JSON の入れ子の深さが上限以内か(文字列の中の括弧は数えない)。パースする前に調べて、再帰で溢れるのを防ぐ。
    public static func jsonDepthWithinLimit(_ data: Data, limit: Int = maxJSONDepth) -> Bool {
        var depth = 0, inString = false, escaped = false
        for b in data {
            if inString {
                if escaped { escaped = false } else if b == 0x5C { escaped = true } else if b == 0x22 { inString = false }
                continue
            }
            switch b {
            case 0x22: inString = true
            case 0x5B, 0x7B:
                depth += 1
                if depth > limit { return false }
            case 0x5D, 0x7D: depth = max(0, depth - 1)
            default: break
            }
        }
        return true
    }

    /// 有限でなければ `fallback`、範囲外は端に収める。
    static func clamp(_ v: Double, _ range: ClosedRange<Double>, fallback: Double = 0) -> Double {
        guard v.isFinite else { return fallback }
        return min(max(v, range.lowerBound), range.upperBound)
    }
    static func clampOpt(_ v: Double?, _ range: ClosedRange<Double>) -> Double? {
        guard let v else { return nil }
        guard v.isFinite else { return nil }
        return min(max(v, range.lowerBound), range.upperBound)
    }

    /// 時間(秒)の上限: 100 時間。
    public static let maxSeconds: Double = 360_000
    public static let maxPixelSide = 16_384
}

extension Project {
    /// 読み込んだ直後に、常識外れの数値を安全な範囲に収める(正常な値は 1 ビットも変えない)。
    /// 巨大な長さ・大きさによる巨大なメモリ確保や、無限・非数による描画の破綻を防ぐ。
    mutating func sanitizeLoaded() throws {
        if tracks.count > InputLimits.maxTracks { throw InputLimits.Failure.tooMany("レイヤー") }
        var clipCount = 0
        func count(_ ts: [Track]) throws {
            for t in ts {
                clipCount += t.clips.count
                if clipCount > InputLimits.maxClips { throw InputLimits.Failure.tooMany("クリップ") }
                for c in t.clips { if let sub = c.tracks { try count(sub) } }
            }
        }
        try count(tracks)
        // シーンの中身も同じ上限の対象にする(シーン経由で件数の上限を回避できないように)
        for s in scenes { try count(s.tracks) }
        if width < 1 || width > InputLimits.maxPixelSide { width = min(max(width, 1), InputLimits.maxPixelSide) }
        if height < 1 || height > InputLimits.maxPixelSide { height = min(max(height, 1), InputLimits.maxPixelSide) }
        for i in tracks.indices { Self.sanitize(&tracks[i], depth: 0) }
        // シーン内クリップも本体と同じ範囲に収める(シーン内も同じキャンバスで描かれるため)
        for si in scenes.indices {
            for ti in scenes[si].tracks.indices { Self.sanitize(&scenes[si].tracks[ti], depth: 0) }
        }
        // マルチカム(グループ)の角度クリップとずれも、通常クリップと同じ範囲に収める。
        // ここを通らないと、細工したファイルの巨大・非有限な素材時刻が同時プレビューの
        // Int 変換(MulticamAngleStills)に届いて落ちる(夜間第4便・要確認1)。
        for gi in multicams.indices {
            for ai in multicams[gi].angles.indices {
                multicams[gi].angles[ai].syncOffset = InputLimits.clamp(multicams[gi].angles[ai].syncOffset, -InputLimits.maxSeconds...InputLimits.maxSeconds)
                var holder = Track(name: "")
                holder.clips = [multicams[gi].angles[ai].clip]
                Self.sanitize(&holder, depth: 0)
                if let fixedClip = holder.clips.first { multicams[gi].angles[ai].clip = fixedClip }
            }
        }
        for i in markers.indices { markers[i].time = InputLimits.clamp(markers[i].time, -InputLimits.maxSeconds...InputLimits.maxSeconds) }
        // レビューコメント: 件数の上限と時刻の範囲(正常な値は変えない)
        if reviewComments.count > ReviewComment.maxCount { reviewComments = Array(reviewComments.prefix(ReviewComment.maxCount)) }
        for i in reviewComments.indices {
            reviewComments[i].time = InputLimits.clamp(reviewComments[i].time, 0...InputLimits.maxSeconds)
            if let e = reviewComments[i].endTime {
                let ce = InputLimits.clamp(e, 0...InputLimits.maxSeconds)
                reviewComments[i].endTime = ce > reviewComments[i].time ? ce : nil
            }
        }
        rangeIn = InputLimits.clampOpt(rangeIn, -InputLimits.maxSeconds...InputLimits.maxSeconds)
        rangeOut = InputLimits.clampOpt(rangeOut, -InputLimits.maxSeconds...InputLimits.maxSeconds)
        // 位置合わせガイド: 線の本数・位置と枠を安全な形に整える（正常な値は変えない）
        if let g = matchGuide { matchGuide = g.normalized }
        // 素材メタデータとスマートコレクション: 値を安全な形に整え、空の項目は落とす(正常な値は変えない)
        mediaMetadata = mediaMetadata.mapValues { $0.normalized }.filter { !$0.value.isEmpty }
        if smartCollections.count > 200 { smartCollections = Array(smartCollections.prefix(200)) }
        smartCollections = smartCollections.map { var c = $0; c.criteria = c.criteria.normalized; return c }
    }

    private static func sanitize(_ t: inout Track, depth: Int) {
        for i in t.clips.indices {
            var c = t.clips[i]
            let T = -InputLimits.maxSeconds...InputLimits.maxSeconds
            if !(c.start.isFinite && T.contains(c.start)) { c.start = InputLimits.clamp(c.start, T) }
            if !(c.duration.isFinite && T.contains(c.duration)) { c.duration = InputLimits.clamp(c.duration, T) }
            if !(c.offset.isFinite && T.contains(c.offset)) { c.offset = InputLimits.clamp(c.offset, T) }
            func fix(_ v: inout Double?, _ r: ClosedRange<Double>) { if let x = v, !(x.isFinite && r.contains(x)) { v = InputLimits.clampOpt(x, r) } }
            let pos = -1e5...1e5
            fix(&c.srcDuration, T)
            fix(&c.x, pos); fix(&c.y, pos); fix(&c.w, pos); fix(&c.h, pos)
            fix(&c.scale, pos); fix(&c.rotation, -1e6...1e6)
            fix(&c.fontSize, -4000...4000)
            fix(&c.blur, -2000...2000); fix(&c.strength, -2000...2000); fix(&c.mosaicSize, -2000...2000)
            fix(&c.fadeIn, T); fix(&c.fadeOut, T)
            fix(&c.volume, -1000...1000); fix(&c.opacity, -1000...1000); fix(&c.pan, -1000...1000)
            fix(&c.speed, -1000...1000)
            // 打ち切りは JSON の深さ上限(64)と揃える。count は深さ無制限で数えるため、
            // ここが浅いと「件数は数えるのに値は直さない」入れ子が残る
            if depth < 64, var sub = c.tracks {
                for j in sub.indices { sanitize(&sub[j], depth: depth + 1) }
                c.tracks = sub
            }
            // マルチカムクリップ(extra 内)のずれも同じ範囲に収める(読み取れない形は getter が nil を返すので触らない)
            if var info = c.multicam {
                var infoChanged = false
                for ai in info.angles.indices {
                    let v = info.angles[ai].syncOffset
                    let cv = InputLimits.clamp(v, -InputLimits.maxSeconds...InputLimits.maxSeconds)
                    if cv != v { info.angles[ai].syncOffset = cv; infoChanged = true }
                }
                if infoChanged { c.multicam = info }
            }
            if c != t.clips[i] { t.clips[i] = c }
        }
    }
}
