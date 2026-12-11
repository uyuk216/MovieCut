import Foundation

// MARK: - EDL(CMX 3600)読み込み
//
// EdlExporter の逆変換。形式の根拠は EdlExport.swift 冒頭のコメント(公開資料で確認済み)と
// 両 OS 共通仕様(moviecut-edlexo/SPEC.md)。
//
// ## 対応範囲
// - 映像は 1 トラック(V)、音声はチャンネルごと(A / A2 / A3 / A4…)に 1 トラック。
// - fps は EDL に記録されていないため、呼び出し側のヒント > ドロップフレームの証拠
//   (FCM: DROP FRAME / タイムコードの `;` 区切り)で 30000/1001 > 既定 30 の順で決める。
//   自動で決めた場合は注記に残す。
// - 変換できないイベント(長さ 0 以下・逆再生相当・素材の長さ 0・対応するチャンネルが無い)は
//   黙って落とさず、レポートに理由つきで列挙する(既存インポータの作法)。
// - トランジションが C 以外のイベントはクリップとして取り込み、落とした機能として記録する。

/// CMX 3600 形式の EDL を MovieCut の `Project` へ変換するインポーター。
public enum EdlImporter {

    // MARK: レポート

    /// クリップとして取り込めなかったイベント。
    public struct Dropped: Equatable {
        public var label: String
        public var reason: String
        public init(label: String, reason: String) { self.label = label; self.reason = reason }
    }

    /// クリップは取り込んだが、EDL からは表せず落ちた機能。
    public struct DroppedFeature: Equatable {
        public var label: String
        public var feature: String
        public var reason: String
        public init(label: String, feature: String, reason: String) {
            self.label = label; self.feature = feature; self.reason = reason
        }
    }

    /// 読み込みレポート。何が読めて、何が落ちたかを呼び出し側が利用者に見せるためのもの。
    public struct Report: Equatable {
        /// 種類ごとの変換件数(キーは "video" / "audio")。
        public var convertedCounts: [String: Int] = [:]
        /// 取り込めなかったイベント。
        public var dropped: [Dropped] = []
        /// 取り込んだが落ちた機能。
        public var droppedFeatures: [DroppedFeature] = []
        /// 注記(近似・仕様上の注意など)。
        public var notes: [String] = []
        public init() {}
        public var convertedCount: Int { convertedCounts.values.reduce(0, +) }
        public var hasLoss: Bool { !dropped.isEmpty || !droppedFeatures.isEmpty }
        public var summaryLines: [String] {
            var lines = [String(format: L10n.t("読み込み: %d 件"), convertedCount)]
            for d in dropped { lines.append(String(format: L10n.t("読み込めませんでした %@: %@"), d.label, L10n.t(d.reason))) }
            for d in droppedFeatures { lines.append(String(format: L10n.t("一部のみ読み込み %@: %@(%@)"), d.label, L10n.t(d.feature), L10n.t(d.reason))) }
            for n in notes { lines.append(String(format: L10n.t("注記: %@"), L10n.t(n))) }
            return lines
        }
    }

    /// 読み込み結果(プロジェクトとレポート)。
    public struct Output {
        public var project: Project
        public var report: Report
        public init(project: Project, report: Report) { self.project = project; self.report = report }
    }

    public enum ImportError: Error, LocalizedError {
        /// EDL らしいヘッダもイベントも無い(別形式のファイルなど)。
        case notEdl
        public var errorDescription: String? {
            switch self {
            case .notEdl: return "EDL(CMX 3600)として読める内容がありませんでした"
            }
        }
    }

    // MARK: タイムコード

    /// タイムコード文字列 → (時, 分, 秒, フレーム)。区切りは `:` と `;`(ドロップフレーム)の両対応。
    static func parseTimecode(_ s: String) -> (hh: Int, mm: Int, ss: Int, ff: Int)? {
        let parts = s.split(whereSeparator: { $0 == ":" || $0 == ";" })
        guard parts.count == 4, let hh = Int(parts[0]), let mm = Int(parts[1]),
              let ss = Int(parts[2]), let ff = Int(parts[3]),
              hh >= 0, mm >= 0, ss >= 0, ff >= 0 else { return nil }
        // 巨大な値は `frames(timecode:)` の掛け算で Int がオーバーフローしてトラップするので、ここで弾く。
        let limit = 100_000
        guard hh < limit, mm < limit, ss < limit, ff < limit else { return nil }
        return (hh, mm, ss, ff)
    }

    /// タイムコード → フレーム番号(`EdlExporter.timecode` の逆変換)。
    /// ドロップフレームは、10 分の倍数を除く各分の先頭で読み飛ばした分を差し引く。
    static func frames(timecode tc: (hh: Int, mm: Int, ss: Int, ff: Int), nominal: Int, drop: Bool) -> Int {
        let total = (tc.hh * 3600 + tc.mm * 60 + tc.ss) * nominal + tc.ff
        guard drop else { return total }
        let dropCount = nominal == 60 ? 4 : 2
        let totalMinutes = tc.hh * 60 + tc.mm
        return total - dropCount * (totalMinutes - totalMinutes / 10)
    }

    // MARK: 入口

    /// `.edl` ファイルを読んで変換する。`fpsHint` があれば fps の決定に使う(nil は自動決定)。
    public static func read(from url: URL, fpsHint: Double? = nil) throws -> Output {
        let data = try InputLimits.readFile(url, limit: InputLimits.maxFcpXmlBytes, what: "EDL")
        let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? String(decoding: data, as: UTF8.self)
        return try parse(text: text, fpsHint: fpsHint)
    }

    /// EDL テキストを変換する。元のプロジェクトは変更しない。
    public static func parse(text: String, fpsHint: Double? = nil) throws -> Output {
        typealias TC = (hh: Int, mm: Int, ss: Int, ff: Int)
        struct Event {
            var reel: String
            var channel: String
            var transition: String
            var srcIn: TC
            var srcOut: TC
            var recIn: TC
            var recOut: TC
            var clipName: String? = nil
            var sourceFile: String? = nil
        }

        var fcmDrop = false
        var sawHeader = false
        var sawSemicolon = false
        var events: [Event] = []
        var unreadable = 0

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            let upper = line.uppercased()
            if upper.hasPrefix("TITLE:") { sawHeader = true; continue }
            if upper.hasPrefix("FCM:") {
                sawHeader = true
                if upper.contains("NON-DROP") { fcmDrop = false }
                else if upper.contains("DROP") { fcmDrop = true }
                continue
            }
            if line.hasPrefix("*") {
                // コメント行は直前のイベントに付く(Premiere 等の再リンク用の慣例)。
                let body = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
                let bodyUpper = body.uppercased()
                if bodyUpper.hasPrefix("FROM CLIP NAME:") {
                    if !events.isEmpty {
                        events[events.count - 1].clipName = String(body.dropFirst("FROM CLIP NAME:".count)).trimmingCharacters(in: .whitespaces)
                    }
                } else if bodyUpper.hasPrefix("SOURCE FILE:") {
                    if !events.isEmpty {
                        events[events.count - 1].sourceFile = String(body.dropFirst("SOURCE FILE:".count)).trimmingCharacters(in: .whitespaces)
                    }
                }
                continue
            }
            if upper.hasPrefix("M2") { continue }  // モーション行は無視する(速度は素材/記録の長さの差から求める)
            // イベント行: 番号 リール名 チャンネル トランジション (D/W のとき長さ) 素材IN 素材OUT 記録IN 記録OUT
            let tokens = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard tokens.count == 8 || tokens.count == 9, Int(tokens[0]) != nil else { unreadable += 1; continue }
            let tcTokens = tokens.count == 9 ? Array(tokens[5...8]) : Array(tokens[4...7])
            var tcs: [TC] = []
            var ok = true
            for t in tcTokens {
                if t.contains(";") { sawSemicolon = true }
                if let tc = parseTimecode(t) { tcs.append(tc) } else { ok = false; break }
            }
            guard ok, tcs.count == 4 else { unreadable += 1; continue }
            events.append(Event(reel: tokens[1], channel: tokens[2].uppercased(), transition: tokens[3].uppercased(),
                                srcIn: tcs[0], srcOut: tcs[1], recIn: tcs[2], recOut: tcs[3]))
        }

        guard !events.isEmpty || sawHeader else { throw ImportError.notEdl }

        // fps の決定(EDL には記録されていない)。
        let hint = fpsHint.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        var drop = fcmDrop || sawSemicolon
        let nominal: Int
        let effectiveFps: Double
        var report = Report()
        if let hint {
            let info = EdlExporter.rateInfo(fps: hint)
            nominal = info.nominal
            if info.drop { drop = true }
            effectiveFps = FrameRate.from(hint).value
        } else {
            nominal = 30
            effectiveFps = drop ? 30000.0 / 1001.0 : 30.0
            report.notes.append("フレームレートは EDL に記録されていないため \(FrameRate.label(effectiveFps))fps と仮定しました")
        }
        if unreadable > 0 {
            report.notes.append("イベントとして読めなかった行が \(unreadable) 件ありました")
        }

        func toFrames(_ tc: TC) -> Int { frames(timecode: tc, nominal: nominal, drop: drop) }

        var videoClips: [Clip] = []
        var audioClips: [String: [Clip]] = [:]
        var audioOrder: [String] = []
        var pool: [String] = []
        var reelOnlyNoted = false

        for e in events {
            let label = e.clipName.flatMap { $0.isEmpty ? nil : $0 } ?? e.reel
            let isVideo = e.channel.hasPrefix("V")
            let isAudio = e.channel.hasPrefix("A")
            guard isVideo || isAudio else {
                report.dropped.append(Dropped(label: label, reason: "対応するチャンネルが無いため"))
                continue
            }
            let srcInF = toFrames(e.srcIn)
            let srcOutF = toFrames(e.srcOut)
            let recInF = toFrames(e.recIn)
            let recOutF = toFrames(e.recOut)
            let recDur = recOutF - recInF
            let srcDur = srcOutF - srcInF
            if recDur <= 0 {
                report.dropped.append(Dropped(label: label, reason: "長さが 0 以下のため"))
                continue
            }
            if srcDur < 0 {
                report.dropped.append(Dropped(label: label, reason: "逆再生は EDL からは取り込めないため"))
                continue
            }
            if srcDur == 0 {
                report.dropped.append(Dropped(label: label, reason: "素材の長さが 0 のため"))
                continue
            }
            var clip = Clip()
            clip.type = isVideo ? .video : .audio
            let src: String
            if let f = e.sourceFile, !f.isEmpty {
                src = f
            } else {
                src = e.reel
                if !reelOnlyNoted {
                    report.notes.append("リール名だけでは素材を特定できないため、素材の探し直しが必要なクリップがあります")
                    reelOnlyNoted = true
                }
            }
            clip.src = src
            clip.start = Double(recInF) / effectiveFps
            clip.duration = Double(recDur) / effectiveFps
            clip.offset = Double(srcInF) / effectiveFps
            if srcDur != recDur {
                var speed = Double(srcDur) / Double(recDur)
                let clamped = min(max(speed, 0.25), 4)
                if clamped != speed {
                    report.notes.append("クリップ「\(label)」の速度 \(XmemlText.num(speed)) は 0.25〜4 の範囲外のため \(XmemlText.num(clamped)) に丸めました")
                    speed = clamped
                }
                clip.speed = speed
            }
            if e.transition != "C" {
                report.droppedFeatures.append(DroppedFeature(label: label, feature: "トランジション",
                                                             reason: "EDL のトランジション(\(e.transition))はクリップ間のトランジションへ変換できないため"))
            }
            if !pool.contains(src) { pool.append(src) }
            if isVideo {
                videoClips.append(clip)
                report.convertedCounts["video", default: 0] += 1
            } else {
                if audioClips[e.channel] == nil { audioOrder.append(e.channel) }
                audioClips[e.channel, default: []].append(clip)
                report.convertedCounts["audio", default: 0] += 1
            }
        }

        // トラックは V、A、A2…の順(未知の音声チャンネルは出現順で後ろ)。
        let knownOrder = ["A", "A2", "A3", "A4"]
        let sortedAudio = audioOrder.sorted { a, b in
            let ia = knownOrder.firstIndex(of: a) ?? Int.max
            let ib = knownOrder.firstIndex(of: b) ?? Int.max
            if ia != ib { return ia < ib }
            return (audioOrder.firstIndex(of: a) ?? 0) < (audioOrder.firstIndex(of: b) ?? 0)
        }
        var tracks: [Track] = []
        var layer = 1
        if !videoClips.isEmpty {
            var t = Track(name: "レイヤー\(layer)")
            layer += 1
            t.clips = videoClips.sorted { $0.start < $1.start }
            tracks.append(t)
        }
        for ch in sortedAudio {
            var t = Track(name: "レイヤー\(layer)")
            layer += 1
            t.clips = (audioClips[ch] ?? []).sorted { $0.start < $1.start }
            tracks.append(t)
        }

        var project = Project()
        project.width = 1920  // EDL に寸法は無い
        project.height = 1080
        project.fps = FrameRate.canonical(effectiveFps)
        if tracks.isEmpty {
            report.notes.append("クリップがありませんでした")
        } else {
            project.tracks = tracks
        }
        project.mediaPool = pool
        try project.sanitizeLoaded()
        project.fps = FrameRate.clamp(project.fps)
        return Output(project: project, report: report)
    }
}
