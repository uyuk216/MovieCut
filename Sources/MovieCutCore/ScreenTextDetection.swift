import Foundation

// 画面内文字検出(OCR)(第7波 項目6の仮コード。統括作成・Claude 精査待ち)。
// - 棚卸し: 画面内の文字検出は無かった(VNRecognizeText の使用なし。字幕・文字起こしは音声が対象)。
//   Vision は顔・物体・マスク・追跡で使われている。
// - 考え方: 検出結果はクリップに持たせる(行ごとに文字列・確信度・矩形・時刻)。検出そのものは
//   Vision の VNRecognizeText を使う(実走は Claude の統合時に行う)。このファイルは結果の型・
//   保存形式と、検出後の純粋な処理(確信度での絞り込み・読む順への並べ替え・検索)を置く。
// - 座標は TrackRect と同じ正規化座標(0〜1・左上原点)。時刻はクリップの頭からの秒。
// - 文字まわりには触らない(ここで扱うのは検出した文字列のデータであって、文字の描画ではない)。

/// 検出した文字の 1 行。
public struct ScreenTextLine: Codable, Equatable, Sendable {
    /// 検出した文字列。
    public var text: String
    /// 確信度(0〜1)。
    public var confidence: Double
    /// 文字の矩形(正規化座標 0〜1・左上原点)。
    public var rect: TrackRect
    /// クリップの頭からの秒。
    public var t: Double

    public init(text: String, confidence: Double, rect: TrackRect, t: Double) {
        self.text = text
        self.confidence = confidence
        self.rect = rect
        self.t = t
    }

    /// 確信度(0〜1 に丸める。有限でない値は 0)。
    public var confidenceOrDefault: Double {
        guard confidence.isFinite else { return 0 }
        return min(max(confidence, 0), 1)
    }
}

/// クリップの画面内文字の検出結果。
public struct ScreenTextResult: Codable, Equatable, Sendable {
    /// 検出した行(時刻順とは限らない。読む順は `ScreenTextDetection.sortedForReading` で整える)。
    public var lines: [ScreenTextLine] = []
    /// 検出に使った言語("ja" 等)。未設定は書かない。
    public var language: String? = nil
    public var extra: [String: JSONValue] = [:]

    static let knownKeys: Set<String> = ["lines", "language"]

    public init() {}
    public init(lines: [ScreenTextLine] = [], language: String? = nil) {
        self.lines = lines
        self.language = language
    }

    /// 行があるか。
    public var hasLines: Bool { !lines.isEmpty }

    /// 分割(BC4-02): 行の時刻はクリップ頭基準なので、追跡系と同じ規則で振り分ける。
    /// 境目の行は両側に残す。行が無い側は nil。
    public func split(at cut: Double) -> (left: ScreenTextResult?, right: ScreenTextResult?) {
        var l = self
        l.lines = lines.filter { $0.t <= cut }
        var r = self
        r.lines = lines.filter { $0.t >= cut }.map { var line = $0; line.t = $0.t - cut; return line }
        return (l.lines.isEmpty ? nil : l, r.lines.isEmpty ? nil : r)
    }

    /// 頭トリム(頭が d 進む): 行の時刻を -d し、頭より前の行は落とす。
    public func shiftedByHead(_ d: Double) -> ScreenTextResult {
        var o = self
        o.lines = lines.map { var line = $0; line.t = $0.t - d; return line }.filter { $0.t >= 0 }
        return o
    }

    /// 保存された生の値が「何も入っていない結果」か(行が空・無し、キーは lines と language だけ)。
    /// 行が読めなかった・未知のキーがあるものは false(読み込み側が退避して書き戻す)。
    static func isTrivialEmpty(_ raw: JSONValue) -> Bool {
        guard case .object(let o) = raw else { return false }
        if let ls = o["lines"], ls != .array([]) { return false }
        return o.keys.allSatisfy { $0 == "lines" || $0 == "language" }
    }

    public init(from decoder: Decoder) throws {
        let l = Lenient(c: try decoder.container(keyedBy: AnyKey.self), known: Self.knownKeys)
        lines = l.value("lines") ?? []
        language = l.string("language")
        extra = l.extra()
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: AnyKey.self)
        for (k, v) in extra { try c.encode(v, forKey: AnyKey(k)) }
        try c.encode(lines, forKey: AnyKey("lines"))
        try c.encodeIfPresent(language, forKey: AnyKey("language"))
    }
}

/// 画面内文字の検出後の処理。純粋関数で、画像に触れない。
public enum ScreenTextDetection {
    /// 同じ行とみなす上下の許容幅(正規化座標)。
    public static let rowTolerance = 0.02
    /// 検出結果を残す確信度の既定の閾値(Vision の .accurate で誤検出が混じり始める目安)。
    public static let defaultMinConfidence = 0.5

    /// 確信度が低い行を落とす。
    public static func filter(_ lines: [ScreenTextLine], minConfidence: Double = defaultMinConfidence) -> [ScreenTextLine] {
        lines.filter { $0.confidenceOrDefault >= minConfidence }
    }

    /// 読む順に並べる。横書きは上から下へ・同じ行は左から右へ、`vertical` なら右の列から左へ・
    /// 同じ列は上から下へ。複数列の段組みは行ごとに左から右へ並ぶ(列ごとのまとまりにはしない)。
    /// 時刻の違う行が混ざる場合は、呼び出し側で時刻ごとに分けてから渡す。
    public static func sortedForReading(_ lines: [ScreenTextLine], vertical: Bool = false) -> [ScreenTextLine] {
        if vertical {
            func cx(_ l: ScreenTextLine) -> Double { l.rect.x + l.rect.w / 2 }
            let byX = lines.sorted { cx($0) > cx($1) }
            var cols: [[ScreenTextLine]] = []
            for line in byX {
                if let first = cols.last?.first, abs(cx(line) - cx(first)) <= rowTolerance {
                    cols[cols.count - 1].append(line)
                } else {
                    cols.append([line])
                }
            }
            return cols.flatMap { $0.sorted { $0.rect.y < $1.rect.y } }
        }
        // 上端で並べ、上下が rowTolerance 以内なら同じ行として左から右へ並べる
        let byY = lines.sorted { $0.rect.y < $1.rect.y }
        var rows: [[ScreenTextLine]] = []
        for line in byY {
            if let last = rows.last, let first = last.first, abs(line.rect.y - first.rect.y) <= rowTolerance {
                rows[rows.count - 1].append(line)
            } else {
                rows.append([line])
            }
        }
        return rows.flatMap { $0.sorted { $0.rect.x < $1.rect.x } }
    }

    /// 全文(読む順に並べてつなぐ)。
    public static func joinedText(_ lines: [ScreenTextLine], separator: String = "\n", vertical: Bool = false) -> String {
        sortedForReading(lines, vertical: vertical).map { $0.text }.joined(separator: separator)
    }

    /// 文字列を含む行を探す(大文字・小文字を区別しない部分一致)。時刻順に返す。
    public static func find(_ query: String, in lines: [ScreenTextLine]) -> [ScreenTextLine] {
        guard !query.isEmpty else { return [] }
        let q = query.lowercased()
        return lines.filter { $0.text.lowercased().contains(q) }.sorted { $0.t < $1.t }
    }
}

// MARK: - Vision での実走(第7波 配線)

import CoreGraphics
import Vision

extension ScreenTextDetection {
    /// 1 枚の絵から文字を検出する(`VNRecognizeTextRequest`・.accurate)。
    /// 返す矩形は正規化座標(0〜1・左上原点。Vision は左下原点なので y を反転する)。確信度の閾値で絞る(既定 0.5)。
    /// 読む順の並べ替えは呼び出し側(`sortedForReading`)。`t` はクリップの頭からの秒。
    public static func detect(in image: CGImage, t: Double, languages: [String] = ["ja-JP", "en-US"],
                              minConfidence: Double = defaultMinConfidence) -> [ScreenTextLine] {
        guard image.width > 0, image.height > 0 else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        // 日本語は revision 3 以降で認識できる。指定できない言語は Vision 側が無視する
        request.recognitionLanguages = languages
        guard (try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])) != nil else { return [] }
        var out: [ScreenTextLine] = []
        for obs in request.results ?? [] {
            guard let cand = obs.topCandidates(1).first, !cand.string.isEmpty else { continue }
            let b = obs.boundingBox
            let rect = TrackRect(x: Double(b.minX), y: 1 - Double(b.maxY), w: Double(b.width), h: Double(b.height))
            out.append(ScreenTextLine(text: cand.string, confidence: Double(cand.confidence), rect: rect, t: t))
        }
        return filter(out, minConfidence: minConfidence)
    }
}
