import Foundation

/// カメラアンカー(3D カメラ フェーズ2-B)の適用情報。3D トラックの復元点(ワールド座標)を
/// 対象クリップに固定し、カメラの動きに合わせて対象の位置・大きさ・回転を焼き込む。
/// アンカー座標は適用時点のコピーを保持する(出典 ID は情報のみで、再適用でも出典を
/// 引き直さない。設計 round19/design-3d-camera-phase2.md §5)。
/// 結果は `keyframes` にも焼き込まれている(再適用・解除の基準として保持する)。
public struct ClipCameraAnchor: Codable, Equatable, Sendable {
    /// アンカー点のワールド座標 [x, y, z](適用時点のコピー)
    public var anchor: [Double]
    /// 出典の復元点の ID(情報のみ)
    public var sourcePointId: String?
    /// 出典クリップ(3D トラックの持ち主)の ID(情報のみ)
    public var sourceClipId: String
    /// 大きさ(奥行き比)も焼くか
    public var withScale: Bool
    /// 回転(ロール変化分)も焼くか
    public var withRotation: Bool
    /// 焼いた区間(対象クリップのローカル時刻)
    public var bakedFrom: Double
    public var bakedTo: Double
    /// 適用前の控え(再適用・解除で完全に戻すため)
    public var previousXKeys: [Keyframe]?
    public var previousYKeys: [Keyframe]?
    public var previousScaleKeys: [Keyframe]?
    public var previousRotationKeys: [Keyframe]?
    public var previousStaticX: Double?
    public var previousStaticY: Double?
    public var previousStaticScale: Double?
    public var previousStaticRotation: Double?
    public var previousPositionPath: String?

    public init(
        anchor: [Double] = [0, 0, 0],
        sourcePointId: String? = nil,
        sourceClipId: String = "",
        withScale: Bool = false,
        withRotation: Bool = false,
        bakedFrom: Double = 0,
        bakedTo: Double = 0,
        previousXKeys: [Keyframe]? = nil,
        previousYKeys: [Keyframe]? = nil,
        previousScaleKeys: [Keyframe]? = nil,
        previousRotationKeys: [Keyframe]? = nil,
        previousStaticX: Double? = nil,
        previousStaticY: Double? = nil,
        previousStaticScale: Double? = nil,
        previousStaticRotation: Double? = nil,
        previousPositionPath: String? = nil
    ) {
        self.anchor = anchor
        self.sourcePointId = sourcePointId
        self.sourceClipId = sourceClipId
        self.withScale = withScale
        self.withRotation = withRotation
        self.bakedFrom = bakedFrom
        self.bakedTo = bakedTo
        self.previousXKeys = previousXKeys
        self.previousYKeys = previousYKeys
        self.previousScaleKeys = previousScaleKeys
        self.previousRotationKeys = previousRotationKeys
        self.previousStaticX = previousStaticX
        self.previousStaticY = previousStaticY
        self.previousStaticScale = previousStaticScale
        self.previousStaticRotation = previousStaticRotation
        self.previousPositionPath = previousPositionPath
    }

    public var hasValid: Bool {
        guard anchor.count == 3, anchor.allSatisfy(\.isFinite) else { return false }
        guard !sourceClipId.isEmpty else { return false }
        guard bakedFrom.isFinite, bakedTo.isFinite, bakedFrom >= 0, bakedTo >= bakedFrom else { return false }
        let statics = [previousStaticX, previousStaticY, previousStaticScale, previousStaticRotation]
        guard statics.allSatisfy({ $0?.isFinite ?? true }) else { return false }
        let keySets = [previousXKeys, previousYKeys, previousScaleKeys, previousRotationKeys]
        return keySets.allSatisfy { keys in
            keys?.allSatisfy { $0.t.isFinite && $0.v.isFinite } ?? true
        }
    }

    public var normalized: ClipCameraAnchor {
        var a = self
        if !a.bakedFrom.isFinite || a.bakedFrom < 0 { a.bakedFrom = 0 }
        if !a.bakedTo.isFinite || a.bakedTo < a.bakedFrom { a.bakedTo = a.bakedFrom }
        // 非有限の控えは明示的な値に変えず、未設定を表す nil に戻す(physics と同じ作法)
        func normalizedStatic(_ value: Double?) -> Double? {
            guard let value else { return nil }
            return value.isFinite ? value : nil
        }
        a.previousStaticX = normalizedStatic(previousStaticX)
        a.previousStaticY = normalizedStatic(previousStaticY)
        a.previousStaticScale = normalizedStatic(previousStaticScale)
        a.previousStaticRotation = normalizedStatic(previousStaticRotation)
        return a
    }

    private enum CodingKeys: String, CodingKey {
        case anchor, sourcePointId, sourceClipId
        case withScale, withRotation
        case bakedFrom, bakedTo
        case previousXKeys, previousYKeys, previousScaleKeys, previousRotationKeys
        case previousStaticX, previousStaticY, previousStaticScale, previousStaticRotation
        case previousPositionPath
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        anchor = try c.decodeIfPresent([Double].self, forKey: .anchor) ?? [0, 0, 0]
        sourcePointId = try c.decodeIfPresent(String.self, forKey: .sourcePointId)
        sourceClipId = try c.decodeIfPresent(String.self, forKey: .sourceClipId) ?? ""
        withScale = try c.decodeIfPresent(Bool.self, forKey: .withScale) ?? false
        withRotation = try c.decodeIfPresent(Bool.self, forKey: .withRotation) ?? false
        bakedFrom = try c.decodeIfPresent(Double.self, forKey: .bakedFrom) ?? 0
        bakedTo = try c.decodeIfPresent(Double.self, forKey: .bakedTo) ?? 0
        previousXKeys = try c.decodeIfPresent([Keyframe].self, forKey: .previousXKeys)
        previousYKeys = try c.decodeIfPresent([Keyframe].self, forKey: .previousYKeys)
        previousScaleKeys = try c.decodeIfPresent([Keyframe].self, forKey: .previousScaleKeys)
        previousRotationKeys = try c.decodeIfPresent([Keyframe].self, forKey: .previousRotationKeys)
        previousStaticX = try c.decodeIfPresent(Double.self, forKey: .previousStaticX)
        previousStaticY = try c.decodeIfPresent(Double.self, forKey: .previousStaticY)
        previousStaticScale = try c.decodeIfPresent(Double.self, forKey: .previousStaticScale)
        previousStaticRotation = try c.decodeIfPresent(Double.self, forKey: .previousStaticRotation)
        previousPositionPath = try c.decodeIfPresent(String.self, forKey: .previousPositionPath)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(anchor, forKey: .anchor)
        try c.encodeIfPresent(sourcePointId, forKey: .sourcePointId)
        try c.encode(sourceClipId, forKey: .sourceClipId)
        try c.encode(withScale, forKey: .withScale)
        try c.encode(withRotation, forKey: .withRotation)
        try c.encode(bakedFrom, forKey: .bakedFrom)
        try c.encode(bakedTo, forKey: .bakedTo)
        try c.encodeIfPresent(previousXKeys, forKey: .previousXKeys)
        try c.encodeIfPresent(previousYKeys, forKey: .previousYKeys)
        try c.encodeIfPresent(previousScaleKeys, forKey: .previousScaleKeys)
        try c.encodeIfPresent(previousRotationKeys, forKey: .previousRotationKeys)
        try c.encodeIfPresent(previousStaticX, forKey: .previousStaticX)
        try c.encodeIfPresent(previousStaticY, forKey: .previousStaticY)
        try c.encodeIfPresent(previousStaticScale, forKey: .previousStaticScale)
        try c.encodeIfPresent(previousStaticRotation, forKey: .previousStaticRotation)
        try c.encodeIfPresent(previousPositionPath, forKey: .previousPositionPath)
    }
}

/// カメラアンカーの焼き込み・解除。作法は `ClipPhysicsMath` / `ClipFollowMath` に揃える
/// (控えの保持、round6 丸め + `Animation.clamp`、同一時刻は後勝ち、経路モード解除)。
public enum CameraAnchorMath {
    /// 焼き込みのサンプル間隔(1/30 秒)と上限(物理と同じ 7,200)。
    public static let sampleInterval: Double = 1.0 / 30.0
    public static let maxSamples = 7200
    /// 可視区間の最小長(これ未満は適用しない)。
    public static let minVisibleDuration: Double = 0.25

    public static func canApply(_ clip: Clip) -> Bool {
        ClipFollowMath.canFollow(clip)
    }

    /// 対象ローカル時刻 local における投影可否(姿勢が引けて、アンカーがカメラの前方にある)。
    private static func projectable(track: CameraTrack3D, anchor: Vec3, sourceStart: Double, targetStart: Double, local: Double) -> Bool {
        guard let pose = track.pose(at: targetStart + local - sourceStart) else { return false }
        return pose.project(anchor, intrinsics: track.intrinsics) != nil
    }

    /// 基準ローカル時刻を含む連続した投影可能区間(対象ローカル時刻)。
    /// 基準時刻で投影できない、または区間が最小長未満なら nil。
    public static func visibleRange(track: CameraTrack3D, anchor: [Double], sourceStart: Double, target: Clip, referenceLocal: Double) -> (start: Double, end: Double)? {
        guard track.hasValidSamples, anchor.count == 3, anchor.allSatisfy(\.isFinite) else { return nil }
        guard target.duration.isFinite, target.duration > 0 else { return nil }
        let point = Vec3(x: anchor[0], y: anchor[1], z: anchor[2])
        let ref = min(max(referenceLocal, 0), target.duration)
        guard projectable(track: track, anchor: point, sourceStart: sourceStart, targetStart: target.start, local: ref) else { return nil }
        var start = ref
        while start > 0 {
            let next = max(start - sampleInterval, 0)
            guard projectable(track: track, anchor: point, sourceStart: sourceStart, targetStart: target.start, local: next) else { break }
            start = next
            if next == 0 { break }
        }
        var end = ref
        while end < target.duration {
            let next = min(end + sampleInterval, target.duration)
            guard projectable(track: track, anchor: point, sourceStart: sourceStart, targetStart: target.start, local: next) else { break }
            end = next
            if next == target.duration { break }
        }
        guard end - start >= minVisibleDuration else { return nil }
        return (start, end)
    }

    /// アンカーを焼き込む。適用済みなら控えを復元してから焼き直す(再適用)。
    /// トラックは出典クリップの現在のものを渡すが、アンカー座標は適用情報のコピーを使う。
    @discardableResult
    public static func apply(anchor info: ClipCameraAnchor, track: CameraTrack3D, sourceStart: Double, to clip: inout Clip) -> Bool {
        guard canApply(clip), clip.duration.isFinite, clip.duration > 0 else { return false }
        var info = info.normalized
        guard info.hasValid, track.hasValidSamples else { return false }

        // 再適用は、まず控えを復元した姿で評価・焼き込みする(適用済みの姿を開始姿と取り違えない)
        var work = clip
        if work.cameraAnchor != nil { _ = clearAnchor(from: &work) }

        guard let range = visibleRange(track: track, anchor: info.anchor, sourceStart: sourceStart, target: work, referenceLocal: info.bakedFrom) else { return false }
        info.bakedFrom = range.start
        info.bakedTo = range.end
        // 控えは復元後の姿(= 適用前の姿)から取る
        info.previousXKeys = work.keyframes["x"]
        info.previousYKeys = work.keyframes["y"]
        info.previousScaleKeys = work.keyframes["scale"]
        info.previousRotationKeys = work.keyframes["rotation"]
        info.previousStaticX = work.x
        info.previousStaticY = work.y
        info.previousStaticScale = work.scale
        info.previousStaticRotation = work.rotation
        info.previousPositionPath = work.positionPath

        let point = Vec3(x: info.anchor[0], y: info.anchor[1], z: info.anchor[2])
        guard let refPose = track.pose(at: work.start + range.start - sourceStart) else { return false }
        // 奥行きと画面上の上向きの基準は、可視区間の開始時点の姿勢で取る
        let depthRef = refPose.toCameraSpace(point).z
        guard depthRef > 0, depthRef.isFinite else { return false }
        let re = refPose.rotation.elements
        let upRef = Vec3(x: -re[1], y: -re[4], z: -re[7])
        let baseScale = Animation.value(of: "scale", in: work, at: range.start)
        let baseRotation = Animation.value(of: "rotation", in: work, at: range.start)

        let span = range.end - range.start
        let interval = max(sampleInterval, span / Double(maxSamples - 1))
        var xs: [Keyframe] = []
        var ys: [Keyframe] = []
        var ss: [Keyframe] = []
        var rs: [Keyframe] = []
        func append(_ list: inout [Keyframe], t: Double, v: Double) {
            // 丸めで同じ時刻になったら後の値を残す
            if list.last?.t == t { list.removeLast() }
            list.append(Keyframe(t: t, v: v))
        }
        var i = 0
        while true {
            let local = i == 0 ? range.start : min(range.start + Double(i) * interval, range.end)
            guard let pose = track.pose(at: work.start + local - sourceStart),
                  let projected = pose.project(point, intrinsics: track.intrinsics) else { return false }
            let t = round6(local)
            let valueX = round6(Animation.clamp("x", projected.x, in: work))
            let valueY = round6(Animation.clamp("y", projected.y, in: work))
            guard valueX.isFinite, valueY.isFinite else { return false }
            append(&xs, t: t, v: valueX)
            append(&ys, t: t, v: valueY)
            if info.withScale {
                let depth = pose.toCameraSpace(point).z
                guard depth > 0, depth.isFinite else { return false }
                let v = round6(Animation.clamp("scale", baseScale * depthRef / depth, in: work))
                guard v.isFinite else { return false }
                append(&ss, t: t, v: v)
            }
            if info.withRotation {
                // 基準の画面上の上向きを現在のカメラ座標で見たときの回転(時計回りが正)。
                // 列との内積が転置を掛けた成分になる。対象の回転は見かけの回転と同じ向きに足す。
                let ce = pose.rotation.elements
                let ux = upRef.x * ce[0] + upRef.y * ce[3] + upRef.z * ce[6]
                let uy = upRef.x * ce[1] + upRef.y * ce[4] + upRef.z * ce[7]
                let phi = atan2(ux, -uy) * 180 / .pi
                let v = round6(Animation.clamp("rotation", baseRotation + phi, in: work))
                guard v.isFinite else { return false }
                append(&rs, t: t, v: v)
            }
            if local >= range.end { break }
            i += 1
        }

        let before = clip
        work.keyframes["x"] = xs
        work.keyframes["y"] = ys
        if info.withScale { work.keyframes["scale"] = ss }
        if info.withRotation { work.keyframes["rotation"] = rs }
        work.positionPath = nil
        work.cameraAnchor = info
        clip = work
        return clip != before
    }

    /// 焼いた軸だけを控えに戻し、適用情報を外す。焼いていない軸は触らない。
    @discardableResult
    public static func clearAnchor(from clip: inout Clip) -> Bool {
        guard let info = clip.cameraAnchor else { return false }
        clip.keyframes["x"] = info.previousXKeys
        clip.keyframes["y"] = info.previousYKeys
        clip.x = info.previousStaticX
        clip.y = info.previousStaticY
        if info.withScale {
            clip.keyframes["scale"] = info.previousScaleKeys
            clip.scale = info.previousStaticScale
        }
        if info.withRotation {
            clip.keyframes["rotation"] = info.previousRotationKeys
            clip.rotation = info.previousStaticRotation
        }
        clip.positionPath = info.previousPositionPath
        clip.cameraAnchor = nil
        return true
    }

    private static func round6(_ v: Double) -> Double {
        (v * 1e6).rounded() / 1e6
    }
}
