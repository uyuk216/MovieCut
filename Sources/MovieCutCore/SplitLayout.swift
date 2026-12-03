import Foundation

/// 音MAD向け V6 画面分割(クリップ ▸ 画面分割)。複数の映像・画像クリップを格子状のセルに「全面表示(cover)」で並べる。
/// 既存の x・y・scale・crop だけを書く(描画・保存の仕組みは変えない)。
public enum SplitPreset: String, CaseIterable, Sendable {
    case twoSide, twoStack, threeRow, threeColumn, grid2x2, grid3x2, grid3x3

    public var columns: Int {
        switch self {
        case .twoSide, .grid2x2: return 2
        case .twoStack, .threeColumn: return 1
        case .threeRow, .grid3x2, .grid3x3: return 3
        }
    }

    public var rows: Int {
        switch self {
        case .twoSide, .threeRow: return 1
        case .twoStack, .grid2x2, .grid3x2: return 2
        case .threeColumn, .grid3x3: return 3
        }
    }

    public var cellCount: Int { columns * rows }

    public var label: String {
        switch self {
        case .twoSide: return "2分割（左右）"
        case .twoStack: return "2分割（上下）"
        case .threeRow: return "3分割（横一列）"
        case .threeColumn: return "3分割（縦一列）"
        case .grid2x2: return "4分割（2×2）"
        case .grid3x2: return "6分割（3×2）"
        case .grid3x3: return "9分割（3×3）"
        }
    }
}

public enum SplitLayout {
    /// セル(キャンバスに対する割合。原点は左上、y は下向き)。
    public struct Cell: Equatable, Sendable {
        public var x: Double, y: Double, w: Double, h: Double
        public init(x: Double, y: Double, w: Double, h: Double) { self.x = x; self.y = y; self.w = w; self.h = h }
        public var midX: Double { x + w / 2 }
        public var midY: Double { y + h / 2 }
    }

    /// 「余白あり」のすき間(キャンバスの高さに対する割合。横方向は同じ見た目の幅になるよう縦横比で割る)。外周の余白は付けない。
    public static let gap = 0.01
    /// 拡大の範囲(インスペクターと同じ)。
    static let scaleRange: ClosedRange<Double> = 0.05...20

    /// 位置・拡大・切り抜きの結果。x・y はキャンバス比の中心(0〜1、y は下向き)。
    public struct Pose: Equatable, Sendable {
        public var x: Double, y: Double, scale: Double, crop: Crop
    }

    /// 行 → 列の順(左上から右へ、次の段へ)のセル。`gap` が 0 ならキャンバスをちょうど均等に割る。
    /// 余白ありのときは、セル間のすき間(`gap`)を引いた残りを均等に割る(外周は空けない)。
    public static func cells(_ preset: SplitPreset, gap: Double = 0, canvasAspect: Double = 16.0 / 9) -> [Cell] {
        let A = canvasAspect > 0 ? canvasAspect : 16.0 / 9
        let gy = max(gap, 0), gx = max(gap, 0) / A
        let cols = preset.columns, rows = preset.rows
        let w = (1 - Double(cols - 1) * gx) / Double(cols)
        let h = (1 - Double(rows - 1) * gy) / Double(rows)
        var out: [Cell] = []
        for r in 0..<rows {
            for c in 0..<cols {
                out.append(Cell(x: Double(c) * (w + gx), y: Double(r) * (h + gy), w: w, h: h))
            }
        }
        return out
    }

    /// 素材 `sourceAspect`(幅/高さ)をキャンバス `canvasAspect` のセルに全面表示(cover)する位置・拡大・切り抜き。
    /// 描画は「素材をキャンバスにフィット(min(W/w0, H/h0))→ scale 倍 → 切り抜き(中心は x・y)」なので、
    /// セルを覆える最小の scale を求め、はみ出す分を左右(または上下)に均等に切る。
    /// 切り抜きは 1 辺 0.95・向かい合う辺の和 0.99 まで(`Crop`)。極端に細長い素材ではセルを埋めきれないことがある。
    public static func pose(cell: Cell, sourceAspect: Double, canvasAspect: Double) -> Pose {
        let a = sourceAspect > 0 ? sourceAspect : 16.0 / 9
        let A = canvasAspect > 0 ? canvasAspect : 16.0 / 9
        // 高さ 1 の単位。フィット(scale 1)の素材は fit0 × (a × 1)。
        let fit0 = min(A / a, 1)
        let cw = cell.w * A, ch = cell.h
        var s = max(cw / (a * fit0), ch / fit0)
        s = min(max(s, scaleRange.lowerBound), scaleRange.upperBound)
        let fullW = a * fit0 * s, fullH = fit0 * s
        let cropX = max(0, (fullW - cw) / fullW) / 2
        let cropY = max(0, (fullH - ch) / fullH) / 2
        let crop = Crop(l: cropX, t: cropY, r: cropX, b: cropY).normalized
        return Pose(x: cell.midX, y: cell.midY, scale: s, crop: crop)
    }

    /// 描画が出す表示矩形(キャンバス比)。クリップの静的な x・y・scale・crop から、描画と同じ式で解く(検証用)。
    public static func displayRect(x: Double, y: Double, scale: Double, crop: Crop, sourceAspect: Double, canvasAspect: Double) -> Cell {
        let a = sourceAspect > 0 ? sourceAspect : 16.0 / 9
        let A = canvasAspect > 0 ? canvasAspect : 16.0 / 9
        let fit = min(A / a, 1) * scale
        let w = a * crop.keptWidth * fit / A, h = crop.keptHeight * fit
        return Cell(x: x - w / 2, y: y - h / 2, w: w, h: h)
    }

    /// 対象にできるクリップ(映像・画像)。音声・文字・図形などは対象外。
    public static func supports(_ type: ClipType) -> Bool { type == .video || type == .image }

    /// 割り当ての順: レイヤー(トラック)番号順 → 開始時刻順 → ID(コピーの並べ方と同じ作法)。選んだ集合から、対象外を除いて並べる。
    public static func orderedTargets(in project: Project, clipIds: Set<String>) -> [String] {
        var items: [(track: Int, start: Double, id: String)] = []
        for (ti, tr) in project.tracks.enumerated() {
            for c in tr.clips where clipIds.contains(c.id) && supports(c.type) { items.append((ti, c.start, c.id)) }
        }
        items.sort { a, b in a.track != b.track ? a.track < b.track : (a.start != b.start ? a.start < b.start : a.id < b.id) }
        return items.map(\.id)
    }

    public struct Result: Equatable, Sendable {
        public var project: Project
        /// セルに置いたクリップの数。
        public var placed: Int
        /// セルが足りず置かなかった数。
        public var skipped: Int
        /// 位置・拡大・切り抜きにキーフレームがあり、書いた静的な値より キーが優先されるクリップの数。
        public var keyframed: Int
    }

    /// 選んだクリップを先頭のセルから詰めて置く。対象が無いときは nil。セルより多いクリップは先頭 N 個だけ置き、残りはそのまま。
    /// `sourceAspects`: クリップ ID → 素材の縦横比(読めなければキャンバスと同じ比として扱う)。
    public static func apply(_ preset: SplitPreset, gap: Double = 0, to project: Project, clipIds: Set<String>, sourceAspects: [String: Double] = [:]) -> Result? {
        let ids = orderedTargets(in: project, clipIds: clipIds)
        guard !ids.isEmpty else { return nil }
        let A = Double(project.width) / Double(max(project.height, 1))
        let cs = cells(preset, gap: gap, canvasAspect: A)
        var p = project
        var placed = 0, keyframed = 0
        for (i, id) in ids.prefix(cs.count).enumerated() {
            let pose = pose(cell: cs[i], sourceAspect: sourceAspects[id] ?? A, canvasAspect: A)
            for ti in p.tracks.indices {
                guard let ci = p.tracks[ti].clips.firstIndex(where: { $0.id == id }) else { continue }
                var c = p.tracks[ti].clips[ci]
                // 既定値(中心・等倍・切り抜きなし)は項目を書かない(任意項目の規則)
                c.x = abs(pose.x - 0.5) < 1e-12 ? nil : pose.x
                c.y = abs(pose.y - 0.5) < 1e-12 ? nil : pose.y
                c.scale = abs(pose.scale - 1) < 1e-12 ? nil : pose.scale
                c.crop = pose.crop.isEmpty ? nil : pose.crop
                if ["x", "y", "scale"].contains(where: { Animation.isAnimated($0, in: c) }) { keyframed += 1 }
                p.tracks[ti].clips[ci] = c
                placed += 1
            }
        }
        return Result(project: p, placed: placed, skipped: max(0, ids.count - cs.count), keyframed: keyframed)
    }
}
