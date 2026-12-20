import Foundation

/// クリップ追従(親子フォロー)。親の動きを子のキーフレームに焼き込む。
/// 再適用のたびに移動量が重ならないよう、最初に適用したときの両方の基準値を持つ。
public struct ClipFollow: Codable, Equatable, Sendable {
    public var sourceClipId: String
    public var followScale: Bool = false
    public var followRotation: Bool = false

    public var baseX: Double
    public var baseY: Double
    public var baseScale: Double
    public var baseRotation: Double

    public var sourceBaseX: Double
    public var sourceBaseY: Double
    public var sourceBaseScale: Double
    public var sourceBaseRotation: Double

    public init(
        sourceClipId: String,
        followScale: Bool = false,
        followRotation: Bool = false,
        baseX: Double,
        baseY: Double,
        baseScale: Double,
        baseRotation: Double,
        sourceBaseX: Double,
        sourceBaseY: Double,
        sourceBaseScale: Double,
        sourceBaseRotation: Double
    ) {
        self.sourceClipId = sourceClipId
        self.followScale = followScale
        self.followRotation = followRotation
        self.baseX = baseX
        self.baseY = baseY
        self.baseScale = baseScale
        self.baseRotation = baseRotation
        self.sourceBaseX = sourceBaseX
        self.sourceBaseY = sourceBaseY
        self.sourceBaseScale = sourceBaseScale
        self.sourceBaseRotation = sourceBaseRotation
    }

    /// 追従先があり、基準値がすべて有限か。
    public var hasValid: Bool {
        !sourceClipId.isEmpty &&
        baseX.isFinite && baseY.isFinite &&
        baseScale.isFinite && baseRotation.isFinite &&
        sourceBaseX.isFinite && sourceBaseY.isFinite &&
        sourceBaseScale.isFinite && sourceBaseRotation.isFinite
    }

    private enum CodingKeys: String, CodingKey {
        case sourceClipId, followScale, followRotation
        case baseX, baseY, baseScale, baseRotation
        case sourceBaseX, sourceBaseY, sourceBaseScale, sourceBaseRotation
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sourceClipId = try c.decodeIfPresent(String.self, forKey: .sourceClipId) ?? ""
        followScale = try c.decodeIfPresent(Bool.self, forKey: .followScale) ?? false
        followRotation = try c.decodeIfPresent(Bool.self, forKey: .followRotation) ?? false

        baseX = try c.decodeIfPresent(Double.self, forKey: .baseX) ?? 0
        baseY = try c.decodeIfPresent(Double.self, forKey: .baseY) ?? 0
        baseScale = try c.decodeIfPresent(Double.self, forKey: .baseScale) ?? 1
        baseRotation = try c.decodeIfPresent(Double.self, forKey: .baseRotation) ?? 0

        sourceBaseX = try c.decodeIfPresent(Double.self, forKey: .sourceBaseX) ?? 0
        sourceBaseY = try c.decodeIfPresent(Double.self, forKey: .sourceBaseY) ?? 0
        sourceBaseScale = try c.decodeIfPresent(Double.self, forKey: .sourceBaseScale) ?? 1
        sourceBaseRotation = try c.decodeIfPresent(Double.self, forKey: .sourceBaseRotation) ?? 0
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(sourceClipId, forKey: .sourceClipId)
        if followScale { try c.encode(true, forKey: .followScale) }
        if followRotation { try c.encode(true, forKey: .followRotation) }

        try c.encode(baseX, forKey: .baseX)
        try c.encode(baseY, forKey: .baseY)
        try c.encode(baseScale, forKey: .baseScale)
        try c.encode(baseRotation, forKey: .baseRotation)

        try c.encode(sourceBaseX, forKey: .sourceBaseX)
        try c.encode(sourceBaseY, forKey: .sourceBaseY)
        try c.encode(sourceBaseScale, forKey: .sourceBaseScale)
        try c.encode(sourceBaseRotation, forKey: .sourceBaseRotation)
    }
}

/// クリップ追従の計算。描画時には通常のキーフレームとして扱えるようにする。
public enum ClipFollowMath {
    /// 位置・大きさ・回転を持つクリップ。ぼかしの位置は範囲の中心なので除く。
    public static func canFollow(_ c: Clip) -> Bool {
        switch c.type {
        case .image, .video, .text, .shape, .tachie, .compound:
            return true
        default:
            return false
        }
    }

    /// 追従で置き換える項目。
    public static func followKeys(of follow: ClipFollow) -> [String] {
        var keys = ["x", "y"]
        if follow.followScale { keys.append("scale") }
        if follow.followRotation { keys.append("rotation") }
        return keys
    }

    /// 子の頭に当たる時刻で、子と親の基準値を取る。
    public static func makeFollow(
        follower: Clip,
        source: Clip,
        followScale: Bool,
        followRotation: Bool
    ) -> ClipFollow {
        let ts = sourceTime(follower.start, in: source)
        return ClipFollow(
            sourceClipId: source.id,
            followScale: followScale,
            followRotation: followRotation,
            baseX: Animation.value(of: "x", in: follower, at: 0),
            baseY: Animation.value(of: "y", in: follower, at: 0),
            baseScale: Animation.value(of: "scale", in: follower, at: 0),
            baseRotation: Animation.value(of: "rotation", in: follower, at: 0),
            sourceBaseX: Animation.value(of: "x", in: source, at: ts),
            sourceBaseY: Animation.value(of: "y", in: source, at: ts),
            sourceBaseScale: Animation.value(of: "scale", in: source, at: ts),
            sourceBaseRotation: Animation.value(of: "rotation", in: source, at: ts)
        )
    }

    /// 親のキーとイージングの補間点を子の頭からの秒に直す。
    /// 子の両端も必ず評価する。
    public static func sampleTimes(
        follower: Clip,
        source: Clip,
        follow: ClipFollow
    ) -> [Double] {
        guard follower.duration.isFinite, follower.duration >= 0,
              follower.start.isFinite, source.start.isFinite else { return [] }

        var times: [Double] = [0, follower.duration]

        // 親ローカル時刻を子ローカル時刻に換算し、子の区間内だけを残す。
        func appendSourceTime(_ sourceLocalTime: Double) {
            let t = source.start + sourceLocalTime - follower.start
            if t.isFinite, t >= 0, t <= follower.duration {
                times.append(t)
            }
        }

        for key in followKeys(of: follow) {
            guard let keys = source.keyframes[key] else { continue }

            let sortedKeys = keys
                .filter { $0.t.isFinite }
                .sorted { $0.t < $1.t }

            // 親の元のキー時刻はすべてサンプル候補に含める。
            for k in sortedKeys {
                appendSourceTime(k.t)
            }

            // 焼き込み後は線形補間になるため、親のイージングに応じて
            // 区間内のサンプルを追加する。
            for (a, b) in zip(sortedKeys, sortedKeys.dropFirst()) {
                guard b.t > a.t else { continue }

                switch a.ease {
                case .linear:
                    break

                case .hold:
                    // 次のキーの直前まで現在の値を保つ。
                    let beforeJump = b.t - 0.001
                    if beforeJump > a.t {
                        appendSourceTime(beforeJump)
                    }

                case .easeIn, .easeOut, .easeInOut, .bezier:
                    // 区間を10等分した内側9点で曲線を近似する。
                    let span = b.t - a.t
                    for i in 1..<10 {
                        let t = a.t + span * Double(i) / 10
                        appendSourceTime(t)
                    }
                }
            }
        }

        times.sort()
        var result: [Double] = []
        for t in times {
            if let last = result.last, t - last <= 1e-9 {
                // 終端とほぼ同じ時刻なら、終端そのものを残す。
                if t == follower.duration, last != 0 {
                    result[result.count - 1] = t
                }
                continue
            }
            result.append(t)
        }
        return result
    }

    /// 親の位置・回転は差、大きさは比で子に移す。
    public static func bake(
        follower: Clip,
        source: Clip,
        follow: ClipFollow
    ) -> [String: [Keyframe]]? {
        guard source.id != follower.id,
              source.id == follow.sourceClipId,
              !follow.sourceClipId.isEmpty,
              canFollow(follower), canFollow(source),
              source.duration.isFinite, source.duration >= 0 else { return nil }

        let times = sampleTimes(follower: follower, source: source, follow: follow)
        guard !times.isEmpty else { return nil }

        let keys = followKeys(of: follow)
        var result: [String: [Keyframe]] = [:]

        for key in keys {
            var frames: [Keyframe] = []
            frames.reserveCapacity(times.count)

            for t in times {
                let ts = sourceTime(follower.start + t, in: source)
                let sv = Animation.value(of: key, in: source, at: ts)
                guard sv.isFinite else { return nil }

                let v: Double
                switch key {
                case "x":
                    v = follow.baseX + (sv - follow.sourceBaseX)
                case "y":
                    v = follow.baseY + (sv - follow.sourceBaseY)
                case "scale":
                    let base = follow.sourceBaseScale
                    let ratio = base.isFinite && base != 0 ? sv / base : 1
                    v = follow.baseScale * ratio
                case "rotation":
                    v = follow.baseRotation + (sv - follow.sourceBaseRotation)
                default:
                    return nil
                }

                guard v.isFinite else { return nil }
                let time = round6(t)
                let value = round6(Animation.clamp(key, v, in: follower))
                guard time.isFinite, value.isFinite else { return nil }

                let frame = Keyframe(t: time, v: value)
                // 丸めで同じ時刻に重なったキーは後の値を残す。
                if frames.last?.t == time {
                    frames[frames.count - 1] = frame
                } else {
                    frames.append(frame)
                }
            }
            result[key] = frames
        }
        return result
    }

    /// 対象のキーだけを置き換える。基準値も一緒に残し、親の編集後に焼き直せるようにする。
    @discardableResult
    public static func apply(
        follow: ClipFollow,
        source: Clip,
        to clip: inout Clip
    ) -> Bool {
        var updated = follow

        // 同じ親への再適用で、新たに追従をオンにした項目だけ基準を取り直す。
        // 追従オフの間に行った子の編集を、子の頭の見た目に反映する。
        if let old = clip.follow, old.sourceClipId == follow.sourceClipId {
            let ts = sourceTime(clip.start, in: source)

            if follow.followScale && !old.followScale {
                updated.baseScale = Animation.value(
                    of: "scale", in: clip, at: 0
                )
                updated.sourceBaseScale = Animation.value(
                    of: "scale", in: source, at: ts
                )
            }

            if follow.followRotation && !old.followRotation {
                updated.baseRotation = Animation.value(
                    of: "rotation", in: clip, at: 0
                )
                updated.sourceBaseRotation = Animation.value(
                    of: "rotation", in: source, at: ts
                )
            }
        }

        guard let baked = bake(follower: clip, source: source, follow: updated)
        else { return false }

        let before = clip

        // 大きさ・回転の追従を外した項目に、以前の焼き込みを残さない。
        if let old = clip.follow {
            freezeAll(
                followKeys(of: old).filter { baked[$0] == nil },
                in: &clip, at: 0
            )
        }

        for (key, frames) in baked {
            clip.keyframes[key] = frames
        }
        // 焼き込み結果は軸別キーなので、経路モードは解除する(仕様 spec-motion-path-draft)
        clip.positionPath = nil
        clip.follow = updated
        return clip != before
    }

    /// 追従を消す。指定時刻の見た目を静的な設定値に戻す。
    /// 位置(x / y)の追従キーを実際に消したときは経路モードも一緒に
    /// 解除する(clearAll と同じ原則: モードだけ残ると、後から足した
    /// キーが意図せず経路として効く)。解除時点で位置キー列が無い/空
    /// なら位置に触らないため、経路モードは残す。
    @discardableResult
    public static func clearFollow(
        from clip: inout Clip,
        at t: Double = 0
    ) -> Bool {
        guard let follow = clip.follow else { return false }
        if freezeAll(followKeys(of: follow), in: &clip, at: t) {
            clip.positionPath = nil
        }
        clip.follow = nil
        return true
    }

    /// プロジェクト時刻を親の頭からの秒に直す。区間外は近い側の端に寄せる。
    private static func sourceTime(_ time: Double, in source: Clip) -> Double {
        min(max(time - source.start, 0), source.duration)
    }

    /// 複数キーをまとめて固定する。固定値は見た目の評価
    /// (Animation.value)基準で、キー列を消す前に全部取り出す:
    /// 経路モードでは x / y の評価が互いのキー列に依存するため、
    /// 消しながら評価すると後のキーの固定値がずれる。
    /// 戻り値は「位置(x / y)のキーを実際に固定したか」。
    @discardableResult
    private static func freezeAll(_ keys: [String], in clip: inout Clip, at t: Double) -> Bool {
        var values: [String: Double] = [:]
        for key in keys where clip.keyframes[key]?.isEmpty == false {
            values[key] = Animation.value(of: key, in: clip, at: t)
        }
        for key in keys {
            guard let frames = clip.keyframes[key] else { continue }
            clip.keyframes[key] = nil
            if !frames.isEmpty, let v = values[key] {
                clip.setStaticValue(Animation.clamp(key, v, in: clip), of: key)
            }
        }
        return values["x"] != nil || values["y"] != nil
    }

    // KeyframeEditing と同じ精度にそろえる。
    private static func round6(_ v: Double) -> Double {
        (v * 1e6).rounded() / 1e6
    }
}
