import Foundation

/// 置換編集・3点編集・ソースモニター(第7波で追加)。
///
/// 第5波の InsertEditing(挿入・上書き・マッチフレーム)に続く、編集の基本操作の残り:
/// - 置換編集: 再生ヘッドの下にあるクリップを、別の素材で置き換える。
///   置き換え先の範囲(開始・長さ)は元のクリップのまま。素材側は「再生ヘッドの
///   コマに、素材の再生ヘッドのコマが来る」ように頭出しする(他ソフトの Replace Edit)。
/// - 3点編集: 素材のイン・アウトと、タイムラインのイン(またはアウト)の3点で
///   置く範囲を決める。上書き編集として置く。
/// - ソースモニター: 素材を読み込んでイン・アウト・再生ヘッドを持つ置き場の型。
///   上の操作へ渡すクリップをここから作る(UI は別に配線する)。
///
/// どれも Project を受けて新しい Project を返す(InsertEditing と同じ作法)。
/// 速度ランプつきの素材は、対応づけが積分になるため今回は対象外(nil)。
public enum SourceEditing {

    // MARK: 置換編集

    /// `trackIndex` のレイヤーの時刻 `t` にあるクリップを、`source` で置き換える。
    /// 範囲は元のクリップの [start, start+duration) のまま。
    /// 素材の再生ヘッド `sourcePlayhead`(素材内時刻。nil は source.offset)を、
    /// タイムラインの `t` のコマに合わせるよう offset を決める。
    /// 素材が足りない(頭出しで負になる・末尾が素材の長さを超える)ときは nil。
    public static func replace(in project: Project, source: Clip, sourcePlayhead: Double? = nil, trackIndex: Int, at t: Double) -> Project? {
        guard project.tracks.indices.contains(trackIndex),
              !project.tracks[trackIndex].isLocked,
              t.isFinite, t >= 0,
              source.rampPoints == nil else { return nil }
        guard let old = project.tracks[trackIndex].clips.first(where: { $0.start <= t && t < $0.start + $0.duration }) else { return nil }
        let speed = source.speed ?? 1
        guard speed.isFinite, speed > 0 else { return nil }
        let anchor = sourcePlayhead ?? source.offset
        guard anchor.isFinite else { return nil }
        let local = t - old.start
        let span = old.duration
        let offset: Double
        if source.reverse ?? false {
            // 逆再生の素材内時刻は offset + (span - x) * speed。x = local で anchor になるよう解く
            offset = anchor - (span - local) * speed
        } else {
            offset = anchor - local * speed
        }
        guard offset >= -InsertEditing.edgeEpsilon else { return nil }
        let clampedOffset = max(0, offset)
        if let srcDur = source.srcDuration {
            guard clampedOffset + span * speed <= srcDur + InsertEditing.edgeEpsilon else { return nil }
        }
        var placed = source
        placed.offset = clampedOffset
        placed.duration = span
        return InsertEditing.overwrite(in: project, clip: placed, trackIndex: trackIndex, at: old.start)
    }

    // MARK: 3点編集

    /// 素材のイン・アウト＋タイムラインのインで決める3点編集(上書きで置く)。
    /// タイムライン上の長さは (sourceOut - sourceIn) / 速度。
    public static func threePoint(in project: Project, source: Clip, sourceIn: Double, sourceOut: Double, trackIndex: Int, timelineIn: Double) -> Project? {
        guard source.rampPoints == nil else { return nil }
        let speed = source.speed ?? 1
        guard speed.isFinite, speed > 0,
              sourceIn.isFinite, sourceOut.isFinite, sourceOut > sourceIn, sourceIn >= 0 else { return nil }
        if let srcDur = source.srcDuration {
            guard sourceOut <= srcDur + InsertEditing.edgeEpsilon else { return nil }
        }
        var clip = source
        clip.offset = sourceIn
        clip.duration = (sourceOut - sourceIn) / speed
        return InsertEditing.overwrite(in: project, clip: clip, trackIndex: trackIndex, at: timelineIn)
    }

    /// 素材のイン＋タイムラインのイン・アウトで決める3点編集(上書きで置く)。
    /// 素材のアウトは sourceIn + (timelineOut - timelineIn) * 速度 で決まる。
    public static func threePoint(in project: Project, source: Clip, sourceIn: Double, trackIndex: Int, timelineIn: Double, timelineOut: Double) -> Project? {
        guard timelineOut.isFinite, timelineIn.isFinite, timelineOut > timelineIn else { return nil }
        let speed = source.speed ?? 1
        guard speed.isFinite, speed > 0 else { return nil }
        let sourceOut = sourceIn + (timelineOut - timelineIn) * speed
        return threePoint(in: project, source: source, sourceIn: sourceIn, sourceOut: sourceOut, trackIndex: trackIndex, timelineIn: timelineIn)
    }
}

/// ソースモニター: 素材1本を読み込み、イン・アウト・再生ヘッドを保持する型。
/// `sourceClip()` で置くためのクリップを作り、InsertEditing / SourceEditing へ渡す。
public struct SourceMonitor: Equatable {
    public var src: String
    public var kind: ClipType
    /// 素材の長さ(秒)。画像など時間軸が無い素材では表示上の長さとして扱う。
    public var srcDuration: Double
    public var inPoint: Double = 0
    /// nil は素材の終わりまで。
    public var outPoint: Double? = nil
    /// 再生ヘッド(素材内時刻)。置換編集の対応づけに使う。
    public var playhead: Double = 0
    public var speed: Double = 1
    public var reverse: Bool = false

    public init(src: String, kind: ClipType, srcDuration: Double) {
        self.src = src
        self.kind = kind
        self.srcDuration = srcDuration
    }

    /// 実際に使う素材範囲(イン・アウトを素材の長さで丸めたもの)。
    public var effectiveRange: (in: Double, out: Double)? {
        guard srcDuration.isFinite, srcDuration > 0 else { return nil }
        let i = min(max(0, inPoint), srcDuration)
        let o = min(max(i, outPoint ?? srcDuration), srcDuration)
        guard o - i > InsertEditing.edgeEpsilon else { return nil }
        return (i, o)
    }

    /// いまのイン・アウト・速度から、置くためのクリップを作る(start は 0。置くときに決まる)。
    public func sourceClip() -> Clip? {
        guard let range = effectiveRange, speed.isFinite, speed > 0 else { return nil }
        if !ClipEditing.hasSourceTimeline(kind) {
            var c = ClipEditing.makeMediaClip(path: src, kind: kind, duration: range.out - range.in, start: 0)
            c.srcDuration = nil
            return c
        }
        var c = ClipEditing.makeMediaClip(path: src, kind: kind, duration: (range.out - range.in) / speed, start: 0)
        c.srcDuration = srcDuration
        c.offset = range.in
        if speed != 1 { c.speed = speed }
        if reverse { c.reverse = true }
        return c
    }
}
