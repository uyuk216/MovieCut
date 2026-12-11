import Foundation

// MARK: - exo(AviUtl 拡張編集)読み込み
//
// ExoExporter の逆変換。`.exo` は `ExoParser` で ExoDoc 相当まで読み、その先の
// プロジェクト変換をここで新規に行う。意味論は両 OS 共通仕様(moviecut-edlexo/SPEC.md)。
//
// ## 対応範囲
// - 対応: 画像 / 動画 / 音声ファイルとテキストの配置・基本パラメータ
//   (標準描画の位置・拡大率・透明度・回転、標準再生の音量・左右、再生位置・再生速度)。
// - 変換できないもの(図形・カスタムオブジェクト・AviUtl のエフェクト類)は黙って落とさず、
//   レポート(`Report.unsupported`)に 1 件ずつ理由つきで列挙する(既存インポータの作法)。
// - 数値のアニメーション形式(開始値,終了値,移動種別)は先頭の値だけを使い、
//   落とした機能としてレポートに記録する。

/// AviUtl 拡張編集プラグイン(ExEdit)のプロジェクトファイル `.exo` を MovieCut の `Project` へ変換するインポーター。
public enum ExoImporter {

    // MARK: レポート

    /// 変換できなかったオブジェクト / コンポーネント 1 件分。
    public struct Unsupported: Equatable {
        /// 要素の種類名(メインコンポーネントやエフェクトの `_name`)。
        public var element: String
        /// 人が識別するための短いラベル(ファイル名・本文など)。
        public var label: String
        /// 変換できなかった理由。
        public var reason: String
        public init(element: String, label: String, reason: String) {
            self.element = element; self.label = label; self.reason = reason
        }
    }

    /// クリップは取り込んだが、表せず落ちた機能。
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
        /// 種類ごとの変換件数(キーは `ClipType.rawValue`)。
        public var convertedCounts: [String: Int] = [:]
        /// 変換できなかったオブジェクト / コンポーネント。
        public var unsupported: [Unsupported] = []
        /// 取り込んだが落ちた機能。
        public var droppedFeatures: [DroppedFeature] = []
        /// 注記(近似・仕様上の注意など)。
        public var notes: [String] = []
        public init() {}
        public var convertedCount: Int { convertedCounts.values.reduce(0, +) }
        public var hasLoss: Bool { !unsupported.isEmpty || !droppedFeatures.isEmpty }
        public var summaryLines: [String] {
            var lines = [String(format: L10n.t("読み込み: %d 件"), convertedCount)]
            for u in unsupported { lines.append(String(format: L10n.t("読み込めませんでした [%@] %@: %@"), u.element, u.label, L10n.t(u.reason))) }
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
        /// `[exedit]` ヘッダが無く、.exo として読めない。
        case notExo
        public var errorDescription: String? {
            switch self {
            case .notExo: return "AviUtl のプロジェクト(.exo)として読めませんでした"
            }
        }
    }

    // MARK: 入口

    /// `.exo` ファイル(Shift_JIS のバイト列)を読んで変換する。
    public static func read(from url: URL) throws -> Output {
        let data = try InputLimits.readFile(url, limit: InputLimits.maxFcpXmlBytes, what: ".exo ファイル")
        return try parse(data: data)
    }

    /// バイト列(Shift_JIS)から変換する。
    public static func parse(data: Data) throws -> Output {
        guard let doc = ExoParser.parse(data: data) else { throw ImportError.notExo }
        return try convert(doc)
    }

    /// テキストから変換する(テスト・確認用)。
    public static func parse(text: String) throws -> Output {
        guard let doc = ExoParser.parse(text) else { throw ImportError.notExo }
        return try convert(doc)
    }

    // MARK: 値の読み取り

    /// 数値フィールドを読む。アニメーション形式("開始値,終了値,移動種別")は先頭の数値だけを返し、
    /// `animated` を立てる(呼び出し側が落とした機能として記録する)。
    static func animatedNumber(_ raw: String?) -> (value: Double?, animated: Bool) {
        guard let raw, !raw.isEmpty else { return (nil, false) }
        if raw.contains(",") {
            let first = raw.split(separator: ",", omittingEmptySubsequences: false).first.map(String.init) ?? ""
            return (Double(first), true)
        }
        return (Double(raw), false)
    }

    /// exo の色(0xRRGGBB の 16 進 6 桁) → MovieCut の `#rrggbb`。不正な値は nil。
    static func importColor(_ s: String?) -> String? {
        guard let hex = s?.trimmingCharacters(in: .whitespaces), hex.count == 6, hex.allSatisfy({ $0.isHexDigit }) else { return nil }
        return "#" + hex.lowercased()
    }

    // MARK: 変換の本体

    static func convert(_ doc: ExoParser.Document) throws -> Output {
        var conv = Converter(doc: doc)
        return try conv.convert()
    }

    private struct Converter {
        var doc: ExoParser.Document
        var report = Report()
        var clipsByLayer: [Int: [Clip]] = [:]
        var pool: [String] = []
        var maxLayer = 0

        var width: Int {
            let raw = Int(doc.header["width"] ?? "") ?? 0
            return raw > 0 ? min(max(raw, 16), 16384) : 1920
        }
        var height: Int {
            let raw = Int(doc.header["height"] ?? "") ?? 0
            return raw > 0 ? min(max(raw, 16), 16384) : 1080
        }
        var fps: Double {
            let rate = Double(doc.header["rate"] ?? "") ?? 0
            let scale = Double(doc.header["scale"] ?? "") ?? 0
            return FrameRate.from(rate > 0 && scale > 0 ? rate / scale : 30.0).value
        }

        mutating func convert() throws -> Output {
            for obj in doc.objects {
                guard let clip = convertObject(obj) else { continue }
                if let src = clip.src, !pool.contains(src) { pool.append(src) }
                let layer = max(1, obj.layer)
                clipsByLayer[layer, default: []].append(clip)
                if layer > maxLayer { maxLayer = layer }
                report.convertedCounts[clip.type.rawValue, default: 0] += 1
            }

            var project = Project()
            project.width = width
            project.height = height
            project.fps = FrameRate.canonical(fps)
            if maxLayer > 0 {
                // 変換できたオブジェクトの最大レイヤーまでトラックを作る(空レイヤーは空トラックとして残し、番号をずらさない)。
                project.tracks = (1...maxLayer).map { n in
                    var t = Track(name: "レイヤー\(n)")
                    t.clips = (clipsByLayer[n] ?? []).sorted { $0.start < $1.start }
                    return t
                }
            } else {
                report.notes.append("クリップがありませんでした")
            }
            project.mediaPool = pool
            try project.sanitizeLoaded()
            project.fps = FrameRate.clamp(project.fps)
            return Output(project: project, report: report)
        }

        mutating func noteAnimated(label: String, component: String, key: String) {
            report.droppedFeatures.append(DroppedFeature(label: label, feature: "アニメーション（値の変化）",
                                                         reason: "\(component)の「\(key)」は先頭の値だけを使いました"))
        }

        /// 数値フィールド(アニメーション形式なら注記つきで先頭値)。
        mutating func field(_ sec: [String: String], _ key: String, label: String, component: String) -> Double? {
            let r = ExoImporter.animatedNumber(sec[key])
            if r.animated { noteAnimated(label: label, component: component, key: key) }
            return r.value
        }

        /// オブジェクト 1 件 → クリップ。対応できないものはレポートに積んで nil。
        mutating func convertObject(_ obj: ExoParser.Object) -> Clip? {
            let mainKey = "\(obj.index).0"
            let main = obj.sections[mainKey]
            let mainName = main?["_name"] ?? ""

            // レポート用のラベル: 本文 > ファイル名 > 種類名。
            let label: String = {
                if mainName == "テキスト", let hex = main?["テキスト"], let s = ExoExporter.decodeHexText(hex), !s.isEmpty {
                    return String(s.prefix(24))
                }
                if let f = main?["file"], !f.isEmpty {
                    return (f.replacingOccurrences(of: "\\", with: "/") as NSString).lastPathComponent
                }
                return mainName.isEmpty ? "オブジェクト\(obj.index)" : mainName
            }()

            // ファイル由来の値は任意の Int。範囲外は `end - start` / `start - 1` のオーバーフローを避けるため弾く。
            let frameRange = -Int(Int32.max)...Int(Int32.max)
            guard frameRange.contains(obj.start), frameRange.contains(obj.end) else {
                report.unsupported.append(Unsupported(element: mainName, label: label, reason: "フレーム番号が不正なため"))
                return nil
            }
            let durationFrames = obj.end - obj.start + 1
            guard durationFrames > 0 else {
                report.unsupported.append(Unsupported(element: mainName, label: label, reason: "長さが 0 以下のため"))
                return nil
            }
            guard obj.layer <= 100 else {
                report.unsupported.append(Unsupported(element: mainName, label: label, reason: "レイヤー数が上限を超えるため"))
                return nil
            }

            var clip = Clip()
            clip.start = Double(obj.start - 1) / fps
            clip.duration = Double(durationFrames) / fps

            switch mainName {
            case "画像ファイル", "動画ファイル", "音声ファイル":
                guard let file = main?["file"], !file.isEmpty else {
                    report.unsupported.append(Unsupported(element: mainName, label: label, reason: "素材パス(file)が無いため"))
                    return nil
                }
                clip.src = file
                switch mainName {
                case "画像ファイル":
                    clip.type = .image
                case "動画ファイル":
                    clip.type = .video
                    // 動画の再生位置はフレーム単位。
                    if let v = field(main ?? [:], "再生位置", label: label, component: mainName) { clip.offset = v / fps }
                    if let v = field(main ?? [:], "再生速度", label: label, component: mainName), v != 100 { clip.speed = v / 100 }
                default:
                    clip.type = .audio
                    // 音声の再生位置は秒単位(書き出し側・AviUtl 実仕様とも秒)。
                    if let v = field(main ?? [:], "再生位置", label: label, component: mainName) { clip.offset = v }
                    if let v = field(main ?? [:], "再生速度", label: label, component: mainName), v != 100 { clip.speed = v / 100 }
                }
            case "テキスト":
                guard let hex = main?["テキスト"], let s = ExoExporter.decodeHexText(hex) else {
                    report.unsupported.append(Unsupported(element: mainName, label: label, reason: "テキストを復号できないため"))
                    return nil
                }
                clip.type = .text
                clip.text = s
                if let v = field(main ?? [:], "サイズ", label: label, component: mainName) { clip.fontSize = v }
                if let font = main?["font"], !font.isEmpty { clip.font = font }
                if let color = ExoImporter.importColor(main?["color"]) { clip.color = color }
                // B/I: 書き出し側は「textStyle の bold が true のときだけ B=1」と書くため、
                // B=0 は「装飾なし」として扱い、未設定のままにする(既定の描画と一致させる)。
                let bold = main?["B"] == "1"
                let italic = main?["I"] == "1"
                if bold || italic {
                    var ts = TextStyle()
                    if bold { ts.bold = true }
                    if italic { ts.italic = true }
                    clip.textStyle = ts
                }
            case "図形":
                report.unsupported.append(Unsupported(element: mainName, label: label, reason: "図形オブジェクトは変換未対応のため"))
                return nil
            default:
                report.unsupported.append(Unsupported(element: mainName, label: label, reason: "対応するクリップの種類が無いため"))
                return nil
            }

            // メイン以外のコンポーネント: 標準描画・標準再生を取り込み、それ以外は変換できない項目として列挙する。
            let subKeys = obj.sections.keys.filter { $0.hasPrefix("\(obj.index).") }.sorted {
                (Int($0.split(separator: ".").last ?? "") ?? 0) < (Int($1.split(separator: ".").last ?? "") ?? 0)
            }
            for key in subKeys where key != mainKey {
                let sec = obj.sections[key] ?? [:]
                let name = sec["_name"] ?? ""
                if name == "標準描画" {
                    if let v = field(sec, "X", label: label, component: name) { clip.x = 0.5 + v / Double(width) }
                    if let v = field(sec, "Y", label: label, component: name) { clip.y = 0.5 - v / Double(height) }
                    if let v = field(sec, "拡大率", label: label, component: name) { clip.scale = v / 100 }
                    if let v = field(sec, "透明度", label: label, component: name) { clip.opacity = 1 - v / 100 }
                    if let v = field(sec, "回転", label: label, component: name) { clip.rotation = v }
                    if let blend = Double(sec["blend"] ?? ""), blend != 0 {
                        report.droppedFeatures.append(DroppedFeature(label: label, feature: "ブレンドモード",
                                                                     reason: "exo のブレンドモードは変換できないため"))
                    }
                } else if name == "標準再生" {
                    if let v = field(sec, "音量", label: label, component: name) { clip.volume = v / 100 }
                    if let v = field(sec, "左右", label: label, component: name) { clip.pan = v / 100 }
                } else {
                    report.unsupported.append(Unsupported(element: name, label: label, reason: "AviUtl のエフェクトは変換できないため"))
                }
            }
            if obj.sections["\(obj.index)"]?["camera"] == "1" {
                report.notes.append("「\(label)」はカメラ対象のため通常の描画として取り込みました")
            }
            return clip
        }
    }
}
