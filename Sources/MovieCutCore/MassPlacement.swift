import Foundation

/// 音MAD 向け(T3): 短い素材の量産配置の純粋な計算。UI にも Undo にも依存しない。
/// - 等間隔配置(`intervalPlan`): 1 つのクリップを、一定の間隔で N 個。`PitchLayout` の計画(`PitchStep`)にして `PitchLayout.apply` で反映する。
/// - 複数素材の一括配置(`sequence`): 選んだ複数のクリップを、順番どおり／種つきのランダム順に、元のクリップはそのままで複製して並べる。
///   「つなげて並べる」(`TimelineAlignment.concatenate`)は選んだクリップ自身を動かすだけで、複製・固定長・ランダム・等間隔はできない。
public enum MassPlacement {
    /// 並べる個数の上限。`PitchLayout.maxCount`(音階・ビート)と同じ。超える指定は黙って上限に抑える。
    public static let maxCount = PitchLayout.maxCount
    /// 間隔・固定長の下限(秒)。これ未満はほぼ同じ位置に積み重なるので並べない。
    public static let minSeconds = 0.01

    // MARK: 等間隔配置

    /// 間隔の単位。
    public enum IntervalUnit: String, CaseIterable, Equatable, Sendable {
        case seconds, frames, markers

        public var title: String {
            switch self {
            case .seconds: return "秒"
            case .frames: return "コマ"
            case .markers: return "マーカー（拍）おき"
            }
        }
    }

    /// 間隔(秒)。`seconds` はそのまま、`frames` はプロジェクトのコマ数で秒に直す。`markers` は秒を持たないので nil。
    /// 0 以下・数でない・`minSeconds` 未満は nil(並べない)。
    public static func intervalSeconds(_ value: Double, unit: IntervalUnit, fps: Double) -> Double? {
        guard value.isFinite else { return nil }
        let s: Double
        switch unit {
        case .seconds: s = value
        case .frames:
            guard fps.isFinite, fps > 0 else { return nil }
            s = value / fps
        case .markers: return nil
        }
        return s >= minSeconds ? s : nil
    }

    /// 等間隔に並べる計画。1 つ目は、`seconds`/`frames` ならクリップの今の位置、`markers` ならクリップの頭以降の最初のマーカー(拍の位置に合わせる)。個数は `maxCount` までに抑える。
    /// `seconds`/`frames`: 開始から `value` 秒(コマ)ごと。`markers`: クリップの位置以降のマーカーを `value` 個おき(1 = 毎拍)に使う。
    /// 各クリップの長さは次との間隔を超えない(重ならない)。最後は元の長さ。音程は 1 つごとに `pitchStep` 半音(±24 を超えたら後ろは作らない)。
    public static func intervalPlan(clip c: Clip, in project: Project, value: Double, unit: IntervalUnit, count: Int,
                                    beatsOnly: Bool = false, pitchStep: Double = 0) -> (steps: [PitchStep], truncated: Int) {
        let n = min(max(count, 0), maxCount)
        guard n > 0, c.duration > 0 else { return ([], 0) }
        var times: [Double] = []
        switch unit {
        case .markers:
            guard value.isFinite, value >= 1 else { return ([], 0) }
            let k = Int(min(value.rounded(), 1e6))
            let all = PitchLayout.markerTimes(in: project, from: c.start, beatsOnly: beatsOnly)
            times = stride(from: 0, to: all.count, by: k).prefix(n).map { all[$0] }
        case .seconds, .frames:
            guard let gap = intervalSeconds(value, unit: unit, fps: project.fps) else { return ([], 0) }
            times = (0..<n).map { c.start + Double($0) * gap }
        }
        return PitchLayout.beatPlan(clip: c, times: times, pitchStep: pitchStep, limit: n)
    }

    /// 等間隔の計画を反映する。元のクリップが 1 つ目で、合計が計画の個数。
    /// 元のレイヤーが塞がっていて別レイヤーに逃がすときは、元のクリップごと空きレイヤーへ移し、計画の 1 つ目(位置・長さ・音程)に合わせる。複製は 2 つ目から(1 つ目が二重にならない)。
    public static func applyInterval(in project: Project, clipId: String, plan: (steps: [PitchStep], truncated: Int)) -> PitchLayout.Result? {
        PitchLayout.apply(in: project, clipId: clipId, steps: plan.steps, truncated: plan.truncated, keepOriginalOnMove: true)
    }

    // MARK: 複数素材

    /// 並べる順。
    public enum Order: Equatable, Sendable {
        /// 選んだクリップの時間順(開始 → レイヤー → レイヤー内の順。「つなげて並べる」と同じ)。素材が足りなければ頭から繰り返す。
        case selection
        /// 1 周ごとに全素材を 1 回ずつ、種(`seed`)から決まる順で。同じ種・同じ素材なら必ず同じ並び。
        case random(seed: UInt64)
    }

    public struct SequenceOptions: Equatable, Sendable {
        public var order: Order = .selection
        /// 並べる個数(`maxCount` まで)。素材より多ければ繰り返す。
        public var count: Int
        /// 各クリップの長さ(秒)をそろえる。nil なら素材そのまま。素材より長く伸ばせないぶんは素材の残りまで。
        public var length: Double?
        /// 開始から次の開始までの間隔(秒)。nil なら間隔なし(前の終わりに次が続く)。間隔より長いぶんは短くなる(重ならない)。
        public var step: Double?
        public init(order: Order = .selection, count: Int, length: Double? = nil, step: Double? = nil) {
            self.order = order; self.count = count; self.length = length; self.step = step
        }
    }

    public struct SequenceResult {
        public var project: Project
        /// 追加したクリップの id(元のクリップは含まない)。並べた順。
        public var newIds: [String]
        /// 元のレイヤーが塞がっていて別のレイヤー(無ければ新しいレイヤー)に置いた数。
        public var movedToOtherLayer: Int
    }

    /// 素材にできるクリップ(ロックされていない・長さがある・ボイスでない)だけを、時間順に。
    /// ボイスは対象外: ボイス入りのレイヤーは塞がり扱い(`ClipEditing.isFree`)なので、複製が 1 個ごとに新しいレイヤーへ逃げてしまう。
    public static func materials(in project: Project, clipIds: Set<String>) -> [Clip] {
        let ids = LayerEditing.editableIds(clipIds, in: project)
        var order: [(c: Clip, track: Int, index: Int)] = []
        for (ti, tr) in project.tracks.enumerated() {
            for (ci, c) in tr.clips.enumerated() where ids.contains(c.id) && c.duration > 0 && c.type != .voice { order.append((c, ti, ci)) }
        }
        order.sort { a, b in
            if a.c.start != b.c.start { return a.c.start < b.c.start }
            if a.track != b.track { return a.track < b.track }
            return a.index < b.index
        }
        return order.map(\.c)
    }

    /// 選んだもののうち、ボイスなので素材から外れたクリップの数(ステータスで知らせる用)。
    public static func excludedVoiceCount(in project: Project, clipIds: Set<String>) -> Int {
        let ids = LayerEditing.editableIds(clipIds, in: project)
        return project.allClips.filter { ids.contains($0.id) && $0.duration > 0 && $0.type == .voice }.count
    }

    /// 並べる素材の順(個数ぶん)。`count` は `maxCount` までに抑える。
    public static func order(of materials: [Clip], options: SequenceOptions) -> [Clip] {
        let n = min(max(options.count, 0), maxCount)
        guard n > 0, !materials.isEmpty else { return [] }
        var out: [Clip] = []
        var rng = SplitMix64(seed: { if case .random(let s) = options.order { return s }; return 0 }())
        while out.count < n {
            var cycle = materials
            if case .random = options.order {
                // Fisher-Yates(後ろから)。乱数は 0..<1 を添字に直すだけなので、同じ種なら同じ結果
                for i in stride(from: cycle.count - 1, to: 0, by: -1) {
                    let j = min(i, Int(rng.nextUnit() * Double(i + 1)))
                    cycle.swapAt(i, j)
                }
            }
            out.append(contentsOf: cycle.prefix(n - out.count))
        }
        return out
    }

    /// 固定長にそろえた長さ。素材の元の長さを超えて伸ばさない(時間の流れを変えていない素材のみ。速度・逆再生・フリーズ付きは上限なしで指定どおり)。
    static func fittedDuration(_ c: Clip, length: Double?) -> Double {
        guard let length, length.isFinite, length >= minSeconds else { return c.duration }
        if let src = c.srcDuration, !c.hasTimeRemap { return max(minSeconds, min(length, src - c.offset)) }
        return length
    }

    /// 選んだクリップを複製して、`start` から並べる。元のクリップは動かさない。
    /// 置き先は素材の元のレイヤー。そこが塞がっていれば空いているレイヤー、無ければ一番上に新しいレイヤー。
    /// 素材が無い・個数 0・何も変わらないなら nil。
    public static func sequence(in project: Project, clipIds: Set<String>, start: Double, options: SequenceOptions) -> SequenceResult? {
        guard start.isFinite else { return nil }
        let picked = order(of: materials(in: project, clipIds: clipIds), options: options)
        guard !picked.isEmpty else { return nil }
        if let st = options.step, !(st.isFinite && st >= minSeconds) { return nil }
        var p = project
        var cursor = max(0, start)
        var newIds: [String] = []
        var moved = 0
        for src in picked {
            var k = CompoundEditing.freshIds(src, dropScriptLink: true)
            k.group = nil   // 複製は元のグループに入れない(元をクリックして複製全員が選ばれるのを防ぐ)
            var dur = fittedDuration(src, length: options.length)
            if let st = options.step { dur = min(dur, st) }
            k.start = cursor
            k.duration = dur
            let home = project.tracks.firstIndex { $0.clips.contains { $0.id == src.id } }
            if let h = home, ClipEditing.isFree(p, track: h, start: k.start, duration: k.duration) {
                CompoundEditing.insertByStart(k, into: &p.tracks[h].clips)
            } else {
                moved += 1
                if let ti = ClipEditing.freeTrack(in: p, start: k.start, duration: k.duration) {
                    CompoundEditing.insertByStart(k, into: &p.tracks[ti].clips)
                } else {
                    var t = Track(name: "レイヤー\(p.tracks.count + 1)")
                    t.clips = [k]
                    p.tracks.append(t)
                }
            }
            newIds.append(k.id)
            cursor += options.step ?? dur
        }
        guard p != project else { return nil }
        return SequenceResult(project: p, newIds: newIds, movedToOtherLayer: moved)
    }
}
