import Foundation
import AVFoundation

/// タイムライン編集の純粋な計算(UI にも Undo にも依存しない)。renderer.js の snapTime / startDrag /
/// splitAtPlayhead / deleteSelected / addMedia / btn-text / btn-blur と同じ振る舞いを、Project の値として扱う。
///
/// ドラッグ系(move / trimLeft / trimRight)は「ドラッグ開始時のプロジェクト(スナップショット)」を受け取り、
/// そこから dt だけ動かした新しいプロジェクトを返す。毎回スナップショットから作り直すので、
/// 動かして戻すとぴったり元に戻り、途中経過が積み重なって誤差が出ることもない。
public enum ClipEditing {
    /// これより短いクリップにはしない(秒)。
    public static let minDuration = 0.05
    /// 吸着が効く距離(ビューの pt)。
    public static let snapThresholdPoints = 8.0
    /// 画像を置くときの長さ(秒)。測れなかったときの長さにも使う。
    public static let defaultMediaDuration = 5.0

    /// 編集結果。`guides` は吸着が効いた時刻(吸着の案内線の位置)。
    public struct Result: Equatable {
        public var project: Project
        public var guides: [Double]
        public init(project: Project, guides: [Double]) { self.project = project; self.guides = guides }
    }

    // MARK: 吸着

    /// 吸着の候補: 0、再生ヘッド、`excluding` 以外の全クリップの頭と終わり、マーカー、範囲の印(in / out)。
    static func snapCandidates(excluding id: String?, project: Project, playhead: Double) -> [Double] {
        var pts = [0, playhead]
        for c in project.allClips where c.id != id { pts.append(c.start); pts.append(c.start + c.duration) }
        for m in project.markers { pts.append(m.time) }
        if let r = project.rangeIn { pts.append(r) }
        if let r = project.rangeOut { pts.append(r) }
        return pts
    }

    /// `time` の近く(8pt 以内)にある一番近い候補。無ければ nil。
    public static func snapPoint(_ time: Double, excluding id: String?, project: Project, playhead: Double, pps: Double, enabled: Bool) -> Double? {
        guard enabled, pps > 0 else { return nil }
        var best: Double?
        var bestDist = Double.infinity
        for p in snapCandidates(excluding: id, project: project, playhead: playhead) {
            let d = abs(p - time)
            if d * pps < snapThresholdPoints && d < bestDist { best = p; bestDist = d }
        }
        return best
    }

    /// 吸着した時刻(吸着しなければそのまま)。
    public static func snapTime(_ time: Double, excluding id: String?, project: Project, playhead: Double, pps: Double, enabled: Bool) -> Double {
        snapPoint(time, excluding: id, project: project, playhead: playhead, pps: pps, enabled: enabled) ?? time
    }

    // MARK: ドラッグ

    /// クリップの場所(レイヤー番号とその中の番号)。
    public static func locate(_ clipId: String, in project: Project) -> (track: Int, index: Int)? {
        for (ti, tr) in project.tracks.enumerated() {
            if let ci = tr.clips.firstIndex(where: { $0.id == clipId }) { return (ti, ci) }
        }
        return nil
    }

    /// 素材の時間軸を持つクリップか(トリムで offset が動く / 右端が素材の長さで止まる)。
    public static func hasSourceTimeline(_ type: ClipType) -> Bool {
        type == .video || type == .audio || type == .voice
    }

    /// トリム・分割で offset を動かす(素材の時間が流れる)クリップか。フリーズ(1コマで止まる)は動かさない。
    /// 複合クリップも、中身の時刻(offset)で頭・分割の位置を持つ(描画・音声が offset を読む)。
    /// シーンも同じ(offset がシーン内部の時刻を指す)ので、分割・左トリムで offset を進める。
    static func movesSource(_ clip: Clip) -> Bool { (hasSourceTimeline(clip.type) || clip.type == .compound || clip.type == .scene) && !clip.isFreeze }

    /// 本体のドラッグ: 頭と終わりの両方を吸着させる(startDrag と同じ: 頭を吸着 → 終わりを吸着したら終わりに合わせて戻す)。
    /// `targetTrackIndex` が別のレイヤーなら、そこへ移す(元のレイヤーから外して、行き先の末尾に足す)。nil / 範囲外 / 同じなら動かさない。
    // MARK: 同じレイヤーでの重なりの規則(移動)

    /// クロスフェードとして重なってよい上限(秒): 相手の長さの半分と 5 秒(Transition の上限)の小さい方。
    /// 同じレイヤーの重なりは、この形(後ろのクリップの頭が前のクリップの尻に重なる組み合わせ)だけを許す。
    /// 配置・貼り付け・末尾への追加は以前からこの規則で、ドラッグ移動も 2026-12-09 の修正で合わせた
    /// (それまでは移動だけが無制限に重ねられた。ユーザーの実機報告「レイヤーの真上に置ける」)。
    static func crossfadeOverlapCap(_ duration: Double) -> Double { min(duration / 2, Transition.maxDuration) }

    /// 長さ `dur` のクリップの開始位置として、相手 `b` に対して置けない区間 [lo, hi]。
    /// 重なる開始位置の範囲から、両端の「クロスフェード形」の部分を除いた真ん中が置けない。
    static func forbiddenStartRange(blocker b: Clip, duration dur: Double) -> (lo: Double, hi: Double) {
        let xs = b.start, xe = b.start + b.duration
        let lo = min(xs + crossfadeOverlapCap(b.duration) - dur, xe - dur, xs)
        let hi = max(xe - crossfadeOverlapCap(dur), xe - dur, xs)
        return (lo, hi)
    }

    /// 開始位置 `s`・長さ `dur` が、同じレイヤーの相手全員に対して置けるか(重ならないか、クロスフェード形か)。
    static func canPlaceOnTrack(start s: Double, duration dur: Double, blockers: [Clip]) -> Bool {
        blockers.allSatisfy { b in
            if s + dur <= b.start + timeEpsilon || s >= b.start + b.duration - timeEpsilon { return true }
            // 頭が同じ位置はクロスフェード形を作れないので、重なるなら常に置けない
            // (trimRightMaxEnd の「頭が同じ相手とは重なり自体を許さない」と同じ規則。
            // forbiddenStartRange の lo が xs で頭打ちになる場合に s == xs がすり抜けていた)
            if abs(s - b.start) <= timeEpsilon { return false }
            let f = forbiddenStartRange(blocker: b, duration: dur)
            return s <= f.lo + timeEpsilon || s >= f.hi - timeEpsilon
        }
    }

    /// `from` から `to` へ動かすとき、置けない区間に入らない一番近い開始位置。
    /// 置けない区間では、動いてきた側の端(クロスフェード形の限界)で止まる。元の位置より向こうへは行かない。
    static func projectedStart(from: Double, to: Double, duration dur: Double, blockers: [Clip]) -> Double {
        var s = to
        for _ in 0...blockers.count {
            var pulled = false
            for b in blockers {
                if s + dur <= b.start + timeEpsilon || s >= b.start + b.duration - timeEpsilon { continue }
                let f = forbiddenStartRange(blocker: b, duration: dur)
                if s > f.lo + timeEpsilon && s < f.hi - timeEpsilon {
                    s = to >= from ? f.lo : f.hi
                    pulled = true
                }
                // 頭合わせ(s == b.start)はクロスフェード形にならないのに、置けない区間の
                // 内側判定(開区間)を通り抜ける。来た側の限界で止め直す。
                // 止める位置は canPlaceOnTrack の頭合わせ拒否帯(|s - xs| <= eps)の外側
                // (eps ちょうどだと丸め次第で拒否側に入るため 2*eps 手前)
                if abs(s - b.start) <= timeEpsilon, dur <= crossfadeOverlapCap(b.duration) + timeEpsilon {
                    s = to >= from ? b.start - 2 * timeEpsilon : f.hi
                    pulled = true
                }
            }
            if !pulled { break }
        }
        if to >= from { s = min(max(s, from), to) } else { s = max(min(s, from), to) }
        return max(0, s)
    }

    // MARK: トリムでの重なりの限界(移動と同じ規則)

    /// 右端を伸ばすときの終わりの上限。右にある相手とは「自分の頭が相手の頭より前、相手の尻が
    /// 自分の新しい尻より後ろ、重なりは相手の長さの cap まで」のクロスフェード形だけを許す。
    /// 頭が同じ相手とは形を作れないので重なり自体を許さない。
    /// すでに上限を超えた位置にある場合(読み込んだプロジェクト等)は、伸ばそうとしても縮めないよう
    /// 現在の終わりを下限にする。
    static func trimRightMaxEnd(_ clip: Clip, blockers: [Clip]) -> Double {
        var maxEnd = Double.infinity
        for b in blockers {
            if b.start > clip.start + timeEpsilon {
                maxEnd = min(maxEnd, b.start + crossfadeOverlapCap(b.duration))
            } else if b.start >= clip.start - timeEpsilon {
                maxEnd = min(maxEnd, b.start)
            }
        }
        return max(maxEnd, clip.start + clip.duration)
    }

    /// 右端トリム / 長さ変更で、長さ `desired` をクロスフェード形の限界に丸める。縮める方向はそのまま。
    static func clampedTrimRightDuration(_ clip: Clip, desired: Double, blockers: [Clip]) -> Double {
        guard desired > clip.duration else { return desired }
        return min(desired, trimRightMaxEnd(clip, blockers: blockers) - clip.start)
    }

    /// 左端を伸ばす(頭を前へ動かす)ときの頭の下限。前にある相手とは「相手の頭が自分の頭より前、
    /// 自分の尻が相手の尻より後ろ、重なりは自分の新しい長さの cap まで」のクロスフェード形だけを許す。
    /// 重なり = 相手の尻 - s、自分の新しい長さ = 自分の尻 - s として、重なり <= min(長さ / 2, 5 秒) を
    /// s について解くと s >= max(2 * 相手の尻 - 自分の尻, 相手の尻 - 5 秒)。
    /// その下限が相手の頭以下になる場合は、相手の頭より後ろでないと形にならない(頭が同じ・すっぽり含む形は不可)。
    /// 自分をすっぽり含む相手がいる場合は、重なり自体を解く位置までしか行けない。
    /// すでに下限より前にある場合は、伸ばそうとしても頭を後ろへは動かさないよう現在の頭を上限にする。
    static func trimLeftMinStart(_ clip: Clip, blockers: [Clip]) -> Double {
        let end = clip.start + clip.duration
        var floor = -Double.infinity
        for b in blockers where b.start < clip.start - timeEpsilon {
            let bEnd = b.start + b.duration
            if bEnd >= end - timeEpsilon {
                floor = max(floor, bEnd)
            } else {
                var cand = max(2 * bEnd - end, bEnd - Transition.maxDuration)
                if cand <= b.start + timeEpsilon { cand = b.start + timeEpsilon }
                floor = max(floor, cand)
            }
        }
        return min(floor, clip.start)
    }

    /// 左端トリムで、頭 `desired` をクロスフェード形の限界に丸める。縮める方向(頭を後ろへ)はそのまま。
    static func clampedTrimLeftStart(_ clip: Clip, desired: Double, blockers: [Clip]) -> Double {
        guard desired < clip.start else { return desired }
        return max(desired, trimLeftMinStart(clip, blockers: blockers))
    }

    /// 同じレイヤーの相手(自分以外)。
    static func sameTrackBlockers(in project: Project, track: Int, excluding id: String) -> [Clip] {
        project.tracks[track].clips.filter { $0.id != id }
    }

    public static func move(in project: Project, clipId: String, deltaT: Double, targetTrackIndex: Int?, playhead: Double, pps: Double, snapEnabled: Bool) -> Result {
        guard let loc = locate(clipId, in: project) else { return Result(project: project, guides: []) }
        var p = project
        var clip = p.tracks[loc.track].clips[loc.index]
        let dur = clip.duration
        func snap(_ t: Double) -> Double? { snapPoint(t, excluding: clipId, project: project, playhead: playhead, pps: pps, enabled: snapEnabled) }

        var ns = max(0, clip.start + deltaT)
        let sp = snap(ns)
        if let sp { ns = sp }
        let ep = snap(ns + dur)
        if let ep, ep != ns + dur { ns = ep - dur }
        ns = max(0, ns)

        // 行き先のレイヤー: 置けない(重なる)ときは元のレイヤーのまま時刻だけ動く(複数移動と同じ)。
        // ただし行き先がロックされているときは重なりでもそのまま移す: ロック宛の編集は呼び出し側の
        // ガード(LayerEditing.violatesLock)がドラッグごと却下する作法で、ここで弾いて時刻だけ動かすと
        // ガードをすり抜けてしまう(複数移動は Core 側で弾く従来どおり)。
        var dest = loc.track
        if let to = targetTrackIndex, to != loc.track, p.tracks.indices.contains(to),
           p.tracks[to].isLocked || canPlaceOnTrack(start: ns, duration: dur, blockers: p.tracks[to].clips) {
            dest = to
        }
        if dest == loc.track {
            // 同じレイヤー内では、置けない区間に入らない所まで
            ns = projectedStart(from: clip.start, to: ns, duration: dur,
                                blockers: p.tracks[loc.track].clips.filter { $0.id != clipId })
        }
        clip.start = ns
        let end = ns + dur
        let guides = [sp, ep].compactMap { $0 }.filter { abs($0 - ns) < 1e-9 || abs($0 - end) < 1e-9 }

        if dest != loc.track {
            p.tracks[loc.track].clips.remove(at: loc.index)
            p.tracks[dest].clips.append(clip)
        } else {
            p.tracks[loc.track].clips[loc.index] = clip
        }
        return Result(project: p, guides: dedup(guides))
    }

    /// 右端のトリム: duration = max(0.05, 吸着した終わり − 頭)。素材の時間軸があるクリップは (srcDuration − offset) ÷ 速度 も超えない。
    /// 逆再生は右端が素材の頭側なので、縮めると offset が進み、延ばすと offset が戻る(0 まで)。
    public static func trimRight(in project: Project, clipId: String, deltaT: Double, playhead: Double, pps: Double, snapEnabled: Bool) -> Result {
        trimRightImpl(in: project, clipId: clipId, deltaT: deltaT, playhead: playhead, pps: pps, snapEnabled: snapEnabled, limitOverlap: true)
    }

    /// ロール / スライド / リップルトリムの内部用: 途中経過では隣のクリップと重なるが、最終形は
    /// 呼び出し側が保証する(隣り合ったままになる / 後ろのクリップを同じ量ずらしてから重なりを検査する)ので、
    /// 重なりの限界をかけない版。単独のトリムはこちらではなく公開版を使うこと。
    static func trimRightIgnoringOverlapLimit(in project: Project, clipId: String, deltaT: Double, playhead: Double, pps: Double, snapEnabled: Bool) -> Result {
        trimRightImpl(in: project, clipId: clipId, deltaT: deltaT, playhead: playhead, pps: pps, snapEnabled: snapEnabled, limitOverlap: false)
    }

    private static func trimRightImpl(in project: Project, clipId: String, deltaT: Double, playhead: Double, pps: Double, snapEnabled: Bool, limitOverlap: Bool) -> Result {
        guard let loc = locate(clipId, in: project) else { return Result(project: project, guides: []) }
        var p = project
        var clip = p.tracks[loc.track].clips[loc.index]
        // もともと最短より短いクリップ(分割でできた断片など)は、縮める操作で勝手に伸ばさない
        // (左トリムの minD と同じ扱い)。
        let minD = min(minDuration, clip.duration)
        let raw = clip.start + max(minD, clip.duration + deltaT)
        let sp = snapPoint(raw, excluding: clipId, project: project, playhead: playhead, pps: pps, enabled: snapEnabled)
        let ne = sp ?? raw
        var d = max(minD, ne - clip.start)
        // 伸ばす方向だけ、同じレイヤーの重なりがクロスフェード形の限界で止まる(縮める方向は自由)
        if limitOverlap {
            d = clampedTrimRightDuration(clip, desired: d, blockers: sameTrackBlockers(in: project, track: loc.track, excluding: clipId))
        }
        if movesSource(clip) {
            let rate = clip.effectiveSpeed
            if let ramp = clip.rampPoints {
                // 速度ランプ: 右端の素材の時刻は積分で決まる。素材の終わりを越えない
                if let src = clip.srcDuration {
                    d = max(minD, min(d, SpeedRamp.time(ramp, forIntegral: src - clip.offset)))
                }
                clip.speedRamp = SpeedRamp.fit(ramp, to: d)
            } else if clip.effectiveReverse {
                // 逆再生は右端が素材の頭側(offset)。素材の頭より前へは延ばせない。縮めた分は offset が進む(見えているコマは動かない)
                let dur0 = clip.duration
                d = max(minD, min(d, dur0 + clip.offset / rate))
                clip.offset = max(0, clip.offset - (d - dur0) * rate)
            } else if let src = clip.srcDuration {
                d = max(minD, min(d, (src - clip.offset) / rate))
            }
        }
        clip.duration = d
        p.tracks[loc.track].clips[loc.index] = clip
        let end = clip.start + d
        let guides = [sp].compactMap { $0 }.filter { abs($0 - end) < 1e-9 }
        return Result(project: p, guides: guides)
    }

    /// 左端のトリム: 新しい頭 = clamp(吸着(頭 + dt), 0, 終わり − 0.05)。d = 新しい頭 − 頭。duration −= d。
    /// 素材の時間軸があるクリップ(video / audio / voice)だけ offset += d × 速度 とし、素材の頭より左へは広げない(d ≥ −offset ÷ 速度)。逆再生は offset を動かさない。
    /// 画像・文字・ぼかしは offset に触らない(Electron 版は全種類に足していたが、意味がないので変えた)。
    public static func trimLeft(in project: Project, clipId: String, deltaT: Double, playhead: Double, pps: Double, snapEnabled: Bool) -> Result {
        trimLeftImpl(in: project, clipId: clipId, deltaT: deltaT, playhead: playhead, pps: pps, snapEnabled: snapEnabled, limitOverlap: true)
    }

    /// ロール / スライドの内部用(trimRightIgnoringOverlapLimit と同じ理由で限界をかけない版)。
    static func trimLeftIgnoringOverlapLimit(in project: Project, clipId: String, deltaT: Double, playhead: Double, pps: Double, snapEnabled: Bool) -> Result {
        trimLeftImpl(in: project, clipId: clipId, deltaT: deltaT, playhead: playhead, pps: pps, snapEnabled: snapEnabled, limitOverlap: false)
    }

    private static func trimLeftImpl(in project: Project, clipId: String, deltaT: Double, playhead: Double, pps: Double, snapEnabled: Bool, limitOverlap: Bool) -> Result {
        guard let loc = locate(clipId, in: project) else { return Result(project: project, guides: []) }
        var p = project
        var clip = p.tracks[loc.track].clips[loc.index]
        let start0 = clip.start, dur0 = clip.duration, end = start0 + dur0
        // もともと 0.05 秒より短いクリップは、それ以上縮めない(勝手に伸ばさない)
        let minD = min(minDuration, dur0)
        let maxStart = max(start0, end - minD)
        let raw = min(max(0, start0 + deltaT), maxStart)
        let sp = snapPoint(raw, excluding: clipId, project: project, playhead: playhead, pps: pps, enabled: snapEnabled)
        let ns = min(max(0, sp ?? raw), maxStart)
        var d = ns - start0
        let moves = movesSource(clip)
        let ramp = clip.rampPoints
        // 速度ランプの頭の側は、頭の最初の速度で決まる(頭を前へ延ばすときも同じ速さで足す)
        let rate = ramp?.first?.v ?? clip.effectiveSpeed
        let rev = clip.effectiveReverse
        if moves && !rev { d = max(d, -clip.offset / rate) }
        else if moves && rev, let src = clip.srcDuration {
            // 逆再生は左端が素材の終わり側。素材の終わりを越えて延ばせない
            d = max(d, -max(0, src - clip.offset - dur0 * rate) / rate)
        }
        d = max(d, -start0)
        d = min(d, dur0 - minD)
        // 伸ばす方向(頭を前へ)だけ、同じレイヤーの重なりがクロスフェード形の限界で止まる(縮める方向は自由)
        if limitOverlap {
            d = clampedTrimLeftStart(clip, desired: start0 + d, blockers: sameTrackBlockers(in: project, track: loc.track, excluding: clipId)) - start0
        }
        clip.start = start0 + d
        clip.duration = dur0 - d
        // 順再生は頭の側(offset)が進む。逆再生の頭は素材の終わりなので、offset は動かない
        if moves && !rev {
            if let ramp {
                // 頭を d 進めた分の素材の長さは積分(前へ延ばすときは最初の速度のまま)。ランプの点も同じだけ詰める/足す
                clip.offset += d > 0 ? SpeedRamp.integral(ramp, upTo: d) : d * rate
                clip.speedRamp = d > 0 ? SpeedRamp.split(ramp, at: d).right : SpeedRamp.extendedHead(ramp, by: -d)
            } else {
                clip.offset = clip.offset + d * rate
            }
        }
        // キーフレームは絵に付いたまま(頭が d 進んだら、頭からの時刻は −d)
        if clip.hasKeyframes { clip.keyframes = Animation.shifted(clip.keyframes, by: -d) }
        // オブジェクトマスクと追跡も頭基準の時刻を持つので同じくずらす(全体精査 領域10 B1)
        if let om = clip.objectMask { clip.objectMask = om.shiftedByHead(d) }
        if let tr = clip.tracking { clip.tracking = tr.shiftedByHead(d) }
        if let pc = clip.pseudoCamera { clip.pseudoCamera = pc.shiftedByHead(d) }
        if let pt = clip.planarTrack { clip.planarTrack = pt.shiftedByHead(d) }
        if let st = clip.screenText { clip.screenText = st.shiftedByHead(d) }
        // 当てはめの形キーフレームも頭基準の時刻を持つので同じくずらす
        if let regions = clip.screenFitRegions { clip.screenFitRegions = regions.map { $0.shiftedByHead(d) } }
        p.tracks[loc.track].clips[loc.index] = clip
        let guides = [sp].compactMap { $0 }.filter { abs($0 - clip.start) < 1e-9 }
        return Result(project: p, guides: guides)
    }

    private static func dedup(_ v: [Double]) -> [Double] {
        var out: [Double] = []
        for x in v where !out.contains(where: { abs($0 - x) < 1e-9 }) { out.append(x) }
        return out
    }

    // MARK: 分割 / 削除

    /// `t` が頭と終わりの間(端は含まない)のときだけ (左, 右) を返す。右は新しい id・start = t・duration = 終わり − t。
    /// 素材の時間軸があるクリップだけ右の offset に切った長さを足す。
    public static func split(_ clip: Clip, at t: Double) -> (left: Clip, right: Clip)? {
        let end = clip.start + clip.duration
        guard t > clip.start, t < end else { return nil }
        let cut = t - clip.start
        var left = clip
        left.duration = cut
        var right = clip
        right.id = newId()
        right.start = t
        right.duration = end - t
        if movesSource(clip) {
            let sp = clip.effectiveSpeed
            if let ramp = clip.rampPoints {
                // 速度ランプ: 左は [0, cut]、右は [cut, 終わり] の点。右の素材の頭は積分で決まる
                let parts = SpeedRamp.split(ramp, at: cut)
                left.speedRamp = parts.left
                right.speedRamp = parts.right
                right.offset = clip.offset + SpeedRamp.integral(ramp, upTo: cut)
            } else if clip.effectiveReverse {
                // 逆再生は、左の断片が素材の終わり側。右の断片の offset は元のまま
                left.offset = clip.offset + (clip.duration - cut) * sp
            } else {
                right.offset = clip.offset + cut * sp
            }
        }
        // トランジション・音声フェード: 頭の効果は左、終わりの効果は右(切れ目に新しい効果は付けない)
        left.transitionOut = nil; left.fadeOut = nil
        right.transitionIn = nil; right.fadeIn = nil
        // キーフレームは切れ目で振り分ける(両側に境目のキーを足して、値が途切れないようにする)
        if clip.hasKeyframes {
            var parts = Animation.split(clip.keyframes, at: cut)
            // 経路モード(positionPath == "spline")では、境目キーの値を軸別補間ではなく
            // 経路評価値(Animation.position)から作る。軸別補間だと経路評価と食い違い、
            // 区間途中の分割で境目が最大約295px飛んだ(C6・ラウンド6実測)。
            // Animation.split はキー列だけを見る層なので変えず、モードを知っている
            // この層で境目だけを差し替える/補う。
            if clip.positionPath == "spline" {
                parts = Self.pathBoundarySplit(parts, clip: clip, cut: cut)
            }
            left.keyframes = parts.left
            right.keyframes = parts.right
        }
        // オブジェクトマスクと追跡も、時刻がクリップの頭基準なので同じく振り分ける(全体精査 領域10 B1)
        if let om = clip.objectMask {
            let parts = om.split(at: cut)
            left.objectMask = parts.left
            right.objectMask = parts.right
        }
        if let tr = clip.tracking {
            let parts = tr.split(at: cut)
            left.tracking = parts.left
            right.tracking = parts.right
        }
        // 顔キャプチャの軌跡も、サンプル時刻がクリップの頭基準なので同じく振り分ける
        if let fc = clip.faceCapture {
            let parts = fc.split(at: cut)
            left.faceCapture = parts.left
            right.faceCapture = parts.right
        }
        // クリップ追従: 基準は元の頭に固定なので、右半分はリンクだけ外す(焼き込み済みキーは残る)
        right.follow = nil
        // 物理演算: 適用前の控えは元のクリップ全体に対するものなので、右半分は適用情報だけ外す(焼き込み済みキーは残る)
        right.physics = nil
        // カメラアンカー: 控えは元のクリップ全体に対するものなので、右半分は適用情報だけ外す(物理と同じ。焼き込み済みキーは残る)
        right.cameraAnchor = nil
        // 擬似カメラロールのカメラキーフレームも頭基準の時刻なので同じく振り分ける
        if let pc = clip.pseudoCamera {
            let parts = pc.split(at: cut)
            left.pseudoCamera = parts.left
            right.pseudoCamera = parts.right
        }
        // 平面トラッキングと画面内文字も頭基準の時刻を持つので同じく振り分ける(BC4-01／BC4-02)
        if let pt = clip.planarTrack {
            let parts = pt.split(at: cut)
            left.planarTrack = parts.left
            right.planarTrack = parts.right
        }
        if let st = clip.screenText {
            let parts = st.split(at: cut)
            left.screenText = parts.left
            right.screenText = parts.right
        }
        // 当てはめの形キーフレームも頭基準の時刻を持つので同じく振り分ける
        if let regions = clip.screenFitRegions {
            let parts = regions.map { $0.split(at: cut) }
            left.screenFitRegions = parts.map { $0.left }
            right.screenFitRegions = parts.map { $0.right }
        }
        return (left, right)
    }

    /// 経路モード分割の境目キー差し替え。`Animation.split` の結果(left/right)について、
    /// x/y の境目キーの値を元のクリップの経路評価値 `Animation.position(in:at:)`(cut 時点)へ揃える。
    ///
    /// 境目は制御点の和集合の時刻に立つため、キー列を持つ軸については両軸とも境目が必要になる:
    /// - 片軸のキーが cut より前にしか無いクリップでも、その軸に境目キーが経路評価値で生える。
    ///   補わないと境目の制御点でその軸が端値になり経路評価と食い違う。生えた境目キーは
    ///   モードを後からオフにすると軸キーとして残り、見た目が変わりうる点を仕様として明記する
    ///   (ラウンド6 pending-items §3)。
    /// - 丸ごとキー無しの軸には境目キーを足さない(ゲート条件Aの実測で決定。理由は実装側に記載)。
    /// - 片軸のキーが cut より前にしか無い場合でも、もう片軸が境目を作るなら境目キーを補う
    ///   (補わないと、左/右クリップのサンプラーが境目の制御点のその軸を軸別補間(端値)で
    ///   作ってしまい、経路評価値と食い違う)。
    /// Ease は現行の作法を踏襲する: 左の新規境目キーは既定(.linear)、右の新規境目キーは
    /// 元区間の Ease(その軸で cut より前にある最後のキーの Ease。軸に無ければもう片軸の
    /// 区間の Ease、それも無ければ .linear)。既存キー/既存境目キーの Ease は変えない。
    /// そのうえで、cut が制御点区間の内側にあるときは Ease の部分区間化(C6 案 A・
    /// ラウンド9)を追加で適用する: 区間開始キー(サンプラーが区間の Ease として読む
    /// キー。x 優先)の Ease を左部分ベジェに、右の境目キー(同じく x 優先)の Ease を
    /// 右部分ベジェに差し替え、分割前後で区間内の時間の進み方を厳密に一致させる。
    /// 退化ケース(部分区間化が nil)ではこの追加適用だけを行わない。
    private static func pathBoundarySplit(
        _ parts: (left: [String: [Keyframe]], right: [String: [Keyframe]]),
        clip: Clip, cut: Double
    ) -> (left: [String: [Keyframe]], right: [String: [Keyframe]]) {
        let eps = 1e-9
        let xs = Animation.normalized(clip.keyframes["x"] ?? [])
        let ys = Animation.normalized(clip.keyframes["y"] ?? [])
        guard !xs.isEmpty || !ys.isEmpty else { return parts }
        let p = Animation.position(in: clip, at: cut)
        // 左に境目が立つのは、どちらかの軸に cut より後のキーがあるとき(Animation.split の作法と同じ)。
        let hasAfter = (xs + ys).contains { $0.t > cut + eps }
        var left = parts.left
        var right = parts.right
        for (axis, list, other, value) in [("x", xs, ys, p.x), ("y", ys, xs, p.y)] as [(String, [Keyframe], [Keyframe], Double)] {
            // 丸ごとキー無しの軸には境目キーを足さない(ゲート条件Aで実測して決定):
            // サンプラーはキー無し軸の制御点を常に設定値で作るため、境目キーは経路評価に
            // 影響しない(45ケース再測定で全値不変を確認)。足すと「キーで固定」への変化と
            // 結合時の空リスト残りだけが生じる。キー列が空でない軸(前にしか無い場合を含む)
            // には両軸とも境目が必要、というのが正確な規則。
            if list.isEmpty { continue }
            // 左: cut にキーがあれば値を経路評価値へ差し替え(制御点上では一致するはずだが統一する)。
            // 無く、境目が立つ条件なら新規に足す(Ease は既定)。
            if var l = left[axis], let i = l.firstIndex(where: { abs($0.t - cut) < eps }) {
                l[i] = Keyframe(t: l[i].t, v: value, ease: l[i].ease)
                left[axis] = l
            } else if hasAfter {
                var l = left[axis] ?? []
                l.append(Keyframe(t: cut, v: value))
                left[axis] = Animation.normalized(l)
            }
            // 右: 0 にキーがあれば値を差し替え。無ければ先頭に境目を足す
            // (右はキー列が空でも、もう片軸にキーがあれば境目が必要)。
            if var r = right[axis], let i = r.firstIndex(where: { abs($0.t) < eps }) {
                r[i] = Keyframe(t: r[i].t, v: value, ease: r[i].ease)
                right[axis] = r
            } else {
                let segEase = list.last(where: { $0.t < cut - eps })?.ease
                    ?? other.last(where: { $0.t < cut - eps })?.ease ?? .linear
                var r = right[axis] ?? []
                r.insert(Keyframe(t: 0, v: value, ease: segEase), at: 0)
                right[axis] = Animation.normalized(r)
            }
        }
        // Ease の部分区間化(C6 案 A)。cut を内側に含む制御点区間 [t0, t1] が
        // あるときだけ。区間の Ease はサンプラーと同じ規則(制御点時刻にキーが
        // ある軸のもの、x を先に見る)で決める。
        var times: [Double] = []
        for t in (xs + ys).map({ $0.t }).sorted() {
            if let last = times.last, abs(last - t) < eps { continue }
            times.append(t)
        }
        // cut が制御点そのものに重なる場合は区間の内側ではないので対象外
        // (制御点上の分割では Ease を分割しない。ラウンド7の逆検証の前提)。
        if !times.contains(where: { abs($0 - cut) < eps }),
           let t0 = times.last(where: { $0 < cut - eps }),
           let t1 = times.first(where: { $0 > cut + eps }),
           let segKey = xs.first(where: { abs($0.t - t0) < eps })
               ?? ys.first(where: { abs($0.t - t0) < eps }),
           let sub = segKey.ease.subdivided(at: (cut - t0) / (t1 - t0)) {
            // 左片: 区間開始キーの Ease を左部分ベジェへ(キーは左に残っている)。
            let supplyAxis = xs.contains(where: { abs($0.t - t0) < eps }) ? "x" : "y"
            if var l = left[supplyAxis],
               let i = l.firstIndex(where: { abs($0.t - t0) < eps }) {
                l[i] = Keyframe(t: l[i].t, v: l[i].v, ease: sub.left)
                left[supplyAxis] = l
            }
            // 右片: 境目キー(t = 0)の Ease を右部分ベジェへ。サンプラーが読むのは
            // x の境目キーがあればそれ、無ければ y の境目キー。
            let rightAxis = (right["x"] ?? []).contains(where: { abs($0.t) < eps }) ? "x" : "y"
            if var r = right[rightAxis],
               let i = r.firstIndex(where: { abs($0.t) < eps }) {
                r[i] = Keyframe(t: r[i].t, v: r[i].v, ease: sub.right)
                right[rightAxis] = r
            }
        }
        return (left, right)
    }

    /// プロジェクトの中のクリップを分割する。右のクリップは左のすぐ後ろに入れる。分割できなければ nil。
    public static func split(in project: Project, clipId: String, at t: Double) -> (project: Project, rightId: String)? {
        guard let loc = locate(clipId, in: project),
              let (l, r) = split(project.tracks[loc.track].clips[loc.index], at: t) else { return nil }
        var p = project
        p.tracks[loc.track].clips[loc.index] = l
        p.tracks[loc.track].clips.insert(r, at: loc.index + 1)
        return (p, r.id)
    }

    /// クリップを消す。無ければ nil。
    public static func delete(in project: Project, clipId: String) -> Project? {
        guard let loc = locate(clipId, in: project) else { return nil }
        var p = project
        p.tracks[loc.track].clips.remove(at: loc.index)
        return p
    }

    // MARK: 素材の追加

    public static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp"]
    public static let audioExtensions: Set<String> = ["mp3", "wav", "m4a", "aac", "ogg"]
    public static let videoExtensions: Set<String> = ["mp4", "mov", "webm", "m4v"]
    /// 「素材を追加」と ドラッグ&ドロップで受ける拡張子。
    public static var mediaExtensions: [String] { Array(imageExtensions.union(audioExtensions).union(videoExtensions)).sorted() }

    /// 拡張子から種類を決める(画像 / 音声 以外は動画)。
    public static func kindOf(path: String) -> ClipType {
        let ext = (path as NSString).pathExtension.lowercased()
        if imageExtensions.contains(ext) { return .image }
        if audioExtensions.contains(ext) { return .audio }
        return .video
    }

    public static func isSupportedMedia(path: String) -> Bool {
        mediaExtensions.contains((path as NSString).pathExtension.lowercased())
    }

    /// 素材の長さ(秒)。画像は 5 秒。音声・動画は AVURLAsset で測り、測れなければ 5 秒。
    public static func probeDuration(url: URL, kind: ClipType) async -> Double {
        if kind == .image { return defaultMediaDuration }
        let asset = AVURLAsset(url: url)
        guard let d = try? await asset.load(.duration) else { return defaultMediaDuration }
        let s = d.seconds
        return (s.isFinite && s > 0) ? s : defaultMediaDuration
    }

    /// 置き先のレイヤー: [t, t+dur) に重なるクリップがなく、ボイスもないレイヤーのうち最初のもの。無ければ 0 番。
    public static func placementTrack(in project: Project, start t: Double, duration dur: Double) -> Int {
        let i = project.tracks.firstIndex { tr in
            !tr.isLocked && tr.clips.allSatisfy { c in c.type != .voice && (c.start >= t + dur || c.start + c.duration <= t) }
        }
        return i ?? (project.tracks.firstIndex { !$0.isLocked } ?? 0)
    }

    /// Electron 版 addMedia が作るクリップ(x .5, y .5, scale 1, opacity 1, volume 1, offset 0。画像以外は srcDuration つき)。
    public static func makeMediaClip(path: String, kind: ClipType, duration: Double, start: Double) -> Clip {
        var c = Clip()
        c.type = kind
        c.src = path
        c.start = start
        c.duration = duration
        c.srcDuration = kind == .image ? nil : duration
        c.offset = 0
        c.x = 0.5; c.y = 0.5; c.scale = 1; c.opacity = 1; c.volume = 1
        return c
    }

    /// レイヤー `track` が [t, t+dur) で空いているか(存在し、ロックでもボイス入りでもなく、重なるクリップがない)。
    static func isFree(_ project: Project, track: Int, start t: Double, duration dur: Double) -> Bool {
        guard project.tracks.indices.contains(track) else { return false }
        let tr = project.tracks[track]
        return !tr.isLocked && tr.clips.allSatisfy { c in c.type != .voice && (c.start >= t + dur || c.start + c.duration <= t) }
    }

    /// [t, t+dur) が空いている、ロックでもボイス入りでもない最初のレイヤー。無ければ nil(重ねない)。
    public static func freeTrack(in project: Project, start t: Double, duration dur: Double) -> Int? {
        project.tracks.firstIndex { tr in
            !tr.isLocked && tr.clips.allSatisfy { c in c.type != .voice && (c.start >= t + dur || c.start + c.duration <= t) }
        }
    }

    /// 素材を `start` から順に置く: 最初は `start`、2 つ目以降は直前のクリップの終わりに。
    /// 置き先は、その区間が空いている最初のレイヤー(ロック・ボイス入りは除く)。空きが無ければ新しいレイヤーを足す。
    /// 同じレイヤーのクリップは重ならない(2026-11-02 修正: 以前は全部 `start` に置いて、満杯だと 0 番に重ねていた)。
    /// 置いたクリップの id を順に返す。
    /// `preferredTrack` があり、その区間が空いていれば(ロック・ボイス入りでなければ)そのレイヤーを先に使う(ドロップ先のレイヤー)。
    public static func place(media: [(path: String, kind: ClipType, duration: Double)], at start: Double, preferredTrack: Int? = nil, in project: inout Project) -> [String] {
        var ids: [String] = []
        if project.tracks.isEmpty { project.tracks.append(Track(name: "レイヤー1")) }
        var cursor = start
        for m in media {
            let ti: Int
            if let pref = preferredTrack, isFree(project, track: pref, start: cursor, duration: m.duration) {
                ti = pref
            } else if let f = freeTrack(in: project, start: cursor, duration: m.duration) {
                ti = f
            } else {
                project.tracks.append(Track(name: "レイヤー\(project.tracks.count + 1)"))
                ti = project.tracks.count - 1
            }
            let c = makeMediaClip(path: m.path, kind: m.kind, duration: m.duration, start: cursor)
            project.tracks[ti].clips.append(c)
            ids.append(c.id)
            cursor += m.duration
        }
        return ids
    }

    // MARK: テキスト / ぼかし範囲

    /// 解像度に合わせた大きさの係数(renderer.js resK)。
    public static func resK(_ project: Project) -> Double {
        (Double(project.width) * Double(project.height) / (1920.0 * 1080.0)).squareRoot()
    }

    /// テキストクリップ(3 秒、x .5、y .15、文字 96 × resK(最小 8)、白、縁 #000000、既定フォント)。
    public static func makeTextClip(at t: Double, project: Project) -> Clip {
        var c = Clip()
        c.type = .text
        c.text = "テキスト"
        c.start = t
        c.duration = 3
        c.x = 0.5; c.y = 0.15
        c.fontSize = max(8, (96 * resK(project)).rounded())
        c.color = "#ffffff"
        c.outline = "#000000"
        c.font = defaultFonts[0]
        c.opacity = 1
        return c
    }

    /// ぼかし範囲(3 秒、x .5、y .5、w .3、h .3、強さ 24 × resK、四角)。
    public static func makeBlurClip(at t: Double, project: Project) -> Clip {
        var c = Clip()
        c.type = .blur
        c.start = t
        c.duration = 3
        c.x = 0.5; c.y = 0.5; c.w = 0.3; c.h = 0.3
        c.strength = (24 * resK(project)).rounded()
        c.shape = "rect"
        return c
    }

    /// 調整レイヤー(3 秒・エフェクトなし。エフェクトは後から足す。素材を持たない)。
    public static func makeAdjustmentClip(at t: Double, project: Project) -> Clip {
        var c = Clip()
        c.type = .adjustment
        c.start = t
        c.duration = 3
        return c
    }

    /// 音声ビジュアライザ(3 秒・画面の下に横長の枠・白の棒 32 本。見た目は既定のまま `visualizer` を置かない)。
    public static func makeVisualizerClip(at t: Double, project: Project) -> Clip {
        var c = Clip()
        c.type = .visualizer
        c.start = t
        c.duration = 3
        c.x = 0.5; c.y = 0.85; c.w = 0.6; c.h = 0.2
        return c
    }

    /// 図形(3 秒・画面の中央・種類ごとの既定の大きさ)。見た目は既定のまま、種類だけ `figure` に書く(四角形は書かない)。
    public static func makeShapeClip(_ kind: FigureKind, at t: Double, project: Project) -> Clip {
        var c = Clip()
        c.type = .shape
        c.start = t
        c.duration = 3
        c.x = 0.5; c.y = 0.5
        c.w = kind.defaultSize.w; c.h = kind.defaultSize.h
        c.figure = Figure(kind: kind.rawValue).normalized
        return c
    }

    /// 一番上のレイヤー(配列の最後)の末尾に足す。ただし [start, end) が一番上で空いていて、ロックされていないときだけ。
    /// 塞がっている・ロックされているときは、ロックされていない新しいレイヤーを一番上に足して、そこへ置く(レイヤーが無ければ作る)。
    /// 同じレイヤーで重ならない(2026-11-02 修正: 以前は重なりを見ずに末尾へ足していた)。
    /// `useTarget` が true で、トラックターゲットのレイヤーに置けるなら(ロックでなく、重ならない)そこへ置く。
    public static func appendToTopLayer(_ clip: Clip, in project: inout Project, useTarget: Bool = false) {
        if project.tracks.isEmpty { project.tracks.append(Track(name: "レイヤー1")) }
        if useTarget, let ti = TrackTarget.usableIndex(in: project, start: clip.start, duration: clip.duration) {
            project.tracks[ti].clips.append(clip)
            return
        }
        let end = clip.start + clip.duration
        let top = project.tracks.count - 1
        let free = !project.tracks[top].isLocked && project.tracks[top].clips.allSatisfy { c in
            c.start >= end - timeEpsilon || c.start + c.duration <= clip.start + timeEpsilon
        }
        if !free {
            project.tracks.append(Track(name: "レイヤー\(project.tracks.count + 1)"))
        }
        project.tracks[project.tracks.count - 1].clips.append(clip)
    }
}
