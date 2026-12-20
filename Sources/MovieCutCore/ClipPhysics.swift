import Foundation

/// 障害物は適用時点の矩形で固定する。元クリップの ID は計算に使わない。
public struct PhysicsObstacle: Codable, Equatable, Sendable {
    public var centerX: Double
    public var centerY: Double
    public var width: Double
    public var height: Double
    public var sourceClipId: String?

    public init(
        centerX: Double = 0,
        centerY: Double = 0,
        width: Double = 0,
        height: Double = 0,
        sourceClipId: String? = nil
    ) {
        self.centerX = centerX
        self.centerY = centerY
        self.width = width
        self.height = height
        self.sourceClipId = sourceClipId
    }

    fileprivate var hasValid: Bool {
        centerX.isFinite && centerY.isFinite &&
        width.isFinite && width > 0 && height.isFinite && height > 0
    }

    private enum CodingKeys: String, CodingKey {
        case centerX, centerY, width, height
        case sourceClipId
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        centerX = try c.decodeIfPresent(Double.self, forKey: .centerX) ?? 0
        centerY = try c.decodeIfPresent(Double.self, forKey: .centerY) ?? 0
        width = try c.decodeIfPresent(Double.self, forKey: .width) ?? 0
        height = try c.decodeIfPresent(Double.self, forKey: .height) ?? 0
        sourceClipId = try c.decodeIfPresent(String.self, forKey: .sourceClipId)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(centerX, forKey: .centerX)
        try c.encode(centerY, forKey: .centerY)
        try c.encode(width, forKey: .width)
        try c.encode(height, forKey: .height)
        try c.encodeIfPresent(sourceClipId, forKey: .sourceClipId)
    }
}

/// 物理演算の設定と、最初に位置を焼き込む前の控え。座標と大きさは px。
/// 呼び出し側（UI）がキャンバス高さの約 2.78 倍を重力の既定値として渡す。
/// この型の既定値 3000 は 1080p 相当のフォールバック。
public struct ClipPhysics: Codable, Equatable, Sendable {
    public var gravityX: Double
    public var gravityY: Double
    public var restitution: Double
    public var friction: Double
    public var initialVelocityX: Double
    public var initialVelocityY: Double
    public var boundsFloor: Bool
    public var boundsLeft: Bool
    public var boundsRight: Bool
    public var boundsCeiling: Bool
    public var obstacles: [PhysicsObstacle]
    public var startCenterX: Double
    public var startCenterY: Double
    public var startWidth: Double
    public var startHeight: Double
    public var canvasWidth: Double
    public var canvasHeight: Double
    public var sampleInterval: Double
    public var previousXKeys: [Keyframe]?
    public var previousYKeys: [Keyframe]?
    public var previousStaticX: Double?
    public var previousStaticY: Double?
    public var previousPositionPath: String?

    public init(
        gravityX: Double = 0,
        gravityY: Double = 3000,
        restitution: Double = 0.6,
        friction: Double = 0.25,
        initialVelocityX: Double = 0,
        initialVelocityY: Double = 0,
        boundsFloor: Bool = true,
        boundsLeft: Bool = true,
        boundsRight: Bool = true,
        boundsCeiling: Bool = false,
        obstacles: [PhysicsObstacle] = [],
        startCenterX: Double = 0,
        startCenterY: Double = 0,
        startWidth: Double = 0,
        startHeight: Double = 0,
        canvasWidth: Double = 0,
        canvasHeight: Double = 0,
        sampleInterval: Double = 1.0 / 30.0,
        previousXKeys: [Keyframe]? = nil,
        previousYKeys: [Keyframe]? = nil,
        previousStaticX: Double? = nil,
        previousStaticY: Double? = nil,
        previousPositionPath: String? = nil
    ) {
        self.gravityX = gravityX
        self.gravityY = gravityY
        self.restitution = restitution
        self.friction = friction
        self.initialVelocityX = initialVelocityX
        self.initialVelocityY = initialVelocityY
        self.boundsFloor = boundsFloor
        self.boundsLeft = boundsLeft
        self.boundsRight = boundsRight
        self.boundsCeiling = boundsCeiling
        self.obstacles = obstacles
        self.startCenterX = startCenterX
        self.startCenterY = startCenterY
        self.startWidth = startWidth
        self.startHeight = startHeight
        self.canvasWidth = canvasWidth
        self.canvasHeight = canvasHeight
        self.sampleInterval = sampleInterval
        self.previousXKeys = previousXKeys
        self.previousYKeys = previousYKeys
        self.previousStaticX = previousStaticX
        self.previousStaticY = previousStaticY
        self.previousPositionPath = previousPositionPath
    }

    public var hasValid: Bool {
        let values = [gravityX, gravityY, restitution, friction, initialVelocityX, initialVelocityY,
                      startCenterX, startCenterY]
        let sizes = [startWidth, startHeight, canvasWidth, canvasHeight, sampleInterval]
        return values.allSatisfy(\.isFinite) && sizes.allSatisfy { $0.isFinite && $0 > 0 } &&
            (previousStaticX?.isFinite ?? true) && (previousStaticY?.isFinite ?? true) &&
            obstacles.allSatisfy(\.hasValid) &&
            [previousXKeys, previousYKeys].allSatisfy { keys in
                keys?.allSatisfy { $0.t.isFinite && $0.v.isFinite } ?? true
            }
    }

    public var normalized: ClipPhysics {
        func limit(_ value: Double, _ range: ClosedRange<Double>, _ fallback: Double) -> Double {
            value.isFinite ? min(range.upperBound, max(range.lowerBound, value)) : fallback
        }
        var p = self
        p.gravityX = limit(gravityX, -20000...20000, 0)
        p.gravityY = limit(gravityY, -20000...20000, 3000)
        p.restitution = limit(restitution, 0...1, 0.6)
        p.friction = limit(friction, 0...1, 0.25)
        p.initialVelocityX = limit(initialVelocityX, -20000...20000, 0)
        p.initialVelocityY = limit(initialVelocityY, -20000...20000, 0)
        p.sampleInterval = limit(sampleInterval, Physics2D.substep...0.1, 1.0 / 30.0)
        // 非有限の控えは明示的な 0 に変えず、既定位置を表す nil に戻す。
        func normalizedPosition(_ value: Double) -> Double? {
            value.isFinite ? min(20000, max(-20000, value)) : nil
        }
        p.previousStaticX = previousStaticX.flatMap(normalizedPosition)
        p.previousStaticY = previousStaticY.flatMap(normalizedPosition)
        p.obstacles = obstacles.filter(\.hasValid)
        return p
    }

    private enum CodingKeys: String, CodingKey {
        case gravityX
        case gravityY
        case restitution
        case friction
        case initialVelocityX, initialVelocityY
        case boundsFloor, boundsLeft, boundsRight
        case boundsCeiling
        case obstacles
        case startCenterX, startCenterY, startWidth, startHeight
        case canvasWidth, canvasHeight
        case sampleInterval
        case previousXKeys, previousYKeys
        case previousStaticX, previousStaticY
        case previousPositionPath
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        gravityX = try c.decodeIfPresent(Double.self, forKey: .gravityX) ?? 0
        gravityY = try c.decodeIfPresent(Double.self, forKey: .gravityY) ?? 3000
        restitution = try c.decodeIfPresent(Double.self, forKey: .restitution) ?? 0.6
        friction = try c.decodeIfPresent(Double.self, forKey: .friction) ?? 0.25
        initialVelocityX = try c.decodeIfPresent(Double.self, forKey: .initialVelocityX) ?? 0
        initialVelocityY = try c.decodeIfPresent(Double.self, forKey: .initialVelocityY) ?? 0
        boundsFloor = try c.decodeIfPresent(Bool.self, forKey: .boundsFloor) ?? true
        boundsLeft = try c.decodeIfPresent(Bool.self, forKey: .boundsLeft) ?? true
        boundsRight = try c.decodeIfPresent(Bool.self, forKey: .boundsRight) ?? true
        boundsCeiling = try c.decodeIfPresent(Bool.self, forKey: .boundsCeiling) ?? false
        obstacles = try c.decodeIfPresent([PhysicsObstacle].self, forKey: .obstacles) ?? []
        startCenterX = try c.decodeIfPresent(Double.self, forKey: .startCenterX) ?? 0
        startCenterY = try c.decodeIfPresent(Double.self, forKey: .startCenterY) ?? 0
        startWidth = try c.decodeIfPresent(Double.self, forKey: .startWidth) ?? 0
        startHeight = try c.decodeIfPresent(Double.self, forKey: .startHeight) ?? 0
        canvasWidth = try c.decodeIfPresent(Double.self, forKey: .canvasWidth) ?? 0
        canvasHeight = try c.decodeIfPresent(Double.self, forKey: .canvasHeight) ?? 0
        sampleInterval = try c.decodeIfPresent(Double.self, forKey: .sampleInterval) ?? 1.0 / 30.0
        previousXKeys = try c.decodeIfPresent([Keyframe].self, forKey: .previousXKeys)
        previousYKeys = try c.decodeIfPresent([Keyframe].self, forKey: .previousYKeys)
        previousStaticX = try c.decodeIfPresent(Double.self, forKey: .previousStaticX)
        previousStaticY = try c.decodeIfPresent(Double.self, forKey: .previousStaticY)
        previousPositionPath = try c.decodeIfPresent(String.self, forKey: .previousPositionPath)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(gravityX, forKey: .gravityX)
        try c.encode(gravityY, forKey: .gravityY)
        try c.encode(restitution, forKey: .restitution)
        try c.encode(friction, forKey: .friction)
        try c.encode(initialVelocityX, forKey: .initialVelocityX)
        try c.encode(initialVelocityY, forKey: .initialVelocityY)
        try c.encode(boundsFloor, forKey: .boundsFloor)
        try c.encode(boundsLeft, forKey: .boundsLeft)
        try c.encode(boundsRight, forKey: .boundsRight)
        try c.encode(boundsCeiling, forKey: .boundsCeiling)
        if !obstacles.isEmpty { try c.encode(obstacles, forKey: .obstacles) }
        try c.encode(startCenterX, forKey: .startCenterX)
        try c.encode(startCenterY, forKey: .startCenterY)
        try c.encode(startWidth, forKey: .startWidth)
        try c.encode(startHeight, forKey: .startHeight)
        try c.encode(canvasWidth, forKey: .canvasWidth)
        try c.encode(canvasHeight, forKey: .canvasHeight)
        try c.encode(sampleInterval, forKey: .sampleInterval)
        try c.encodeIfPresent(previousXKeys, forKey: .previousXKeys)
        try c.encodeIfPresent(previousYKeys, forKey: .previousYKeys)
        try c.encodeIfPresent(previousStaticX, forKey: .previousStaticX)
        try c.encodeIfPresent(previousStaticY, forKey: .previousStaticY)
        try c.encodeIfPresent(previousPositionPath, forKey: .previousPositionPath)
    }
}

public struct PhysicsSample: Equatable, Sendable {
    public var t: Double
    public var centerX: Double
    public var centerY: Double

    public init(t: Double, centerX: Double, centerY: Double) {
        self.t = t
        self.centerX = centerX
        self.centerY = centerY
    }
}

/// 左上原点、下向きが正。開始時の矩形を平行移動し、回転・拡縮は判定に使わない。
public enum Physics2D {
    public static let substep: Double = 1.0 / 240.0
    public static let restSpeedThreshold: Double = 30
    public static let slideStopThreshold: Double = 10
    public static let maxSamples = 7200
    public static let maxDuration: Double = 3600

    public static func simulate(_ physics: ClipPhysics, duration: Double) -> [PhysicsSample] {
        let p = physics.normalized
        guard duration.isFinite, duration > 0, duration <= maxDuration, p.hasValid else { return [] }

        let interval = max(p.sampleInterval, duration / Double(maxSamples - 1))
        let halfW = p.startWidth / 2
        let halfH = p.startHeight / 2
        var x = p.startCenterX
        var y = p.startCenterY
        var vx = p.initialVelocityX
        var vy = p.initialVelocityY
        var samples = [PhysicsSample(t: 0, centerX: x, centerY: y)]

        // めり込みを解消するとき、すでに離れつつある速度は反転させない。
        func bounce(_ speed: Double, normal: Double) -> Double {
            guard speed * normal < 0 else { return speed }
            let reflected = -p.restitution * speed
            return abs(reflected) < restSpeedThreshold ? 0 : reflected
        }

        func advance(_ dt: Double) {
            vx += p.gravityX * dt
            vy += p.gravityY * dt
            x += vx * dt
            y += vy * dt

            // 第1段では摩擦と静止は下向き重力で床または障害物の上面に接地する場合を想定する。
            // 横向き・上向きの重力で壁や天井に載っても、その面の摩擦は効かない。
            var grounded = false
            if p.boundsFloor && y > p.canvasHeight - halfH {
                y = p.canvasHeight - halfH
                vy = bounce(vy, normal: -1)
                grounded = true
            }
            if p.boundsLeft && x < halfW {
                x = halfW
                vx = bounce(vx, normal: 1)
            }
            if p.boundsRight && x > p.canvasWidth - halfW {
                x = p.canvasWidth - halfW
                vx = bounce(vx, normal: -1)
            }
            if p.boundsCeiling && y < halfH {
                y = halfH
                vy = bounce(vy, normal: 1)
            }

            // 境界の後に配列順で解消する。障害物同士が重なると結果は順序に依存する。
            for obstacle in p.obstacles {
                let dx = x - obstacle.centerX
                let dy = y - obstacle.centerY
                let reachX = halfW + obstacle.width / 2
                let reachY = halfH + obstacle.height / 2
                let overlapX = reachX - abs(dx)
                let overlapY = reachY - abs(dy)
                guard overlapX > 0, overlapY > 0 else { continue }
                if overlapX < overlapY {
                    let normal = dx < 0 ? -1.0 : 1.0
                    x = obstacle.centerX + normal * reachX
                    vx = bounce(vx, normal: normal)
                } else {
                    let normal = dy < 0 ? -1.0 : 1.0
                    y = obstacle.centerY + normal * reachY
                    vy = bounce(vy, normal: normal)
                    if normal < 0 { grounded = true }
                }
            }
            if grounded {
                vx *= pow(p.friction, dt)
                if abs(vx) < slideStopThreshold { vx = 0 }
            }
        }

        var previous = 0.0
        for index in 1..<maxSamples {
            let target = Double(index) * interval
            let end = index == maxSamples - 1 || target >= duration - duration.ulp ? duration : target
            var remaining = end - previous
            while remaining > 0 {
                // 区間末尾の端数だけ短くする。時刻の引き算で生じた微小な余りは吸収する。
                let step = remaining <= substep + 4 * end.ulp ? remaining : substep
                let distance = hypot(vx + p.gravityX * step, vy + p.gravityY * step) * step
                guard distance.isFinite, remaining - step < remaining else { return [] }
                let divisions = Int(min(8, max(1, ceil(distance / 16))))
                for _ in 0..<divisions {
                    advance(step / Double(divisions))
                }
                guard x.isFinite, y.isFinite, vx.isFinite, vy.isFinite else { return [] }
                remaining -= step
            }
            samples.append(PhysicsSample(t: end, centerX: x, centerY: y))
            if end == duration { break }
            previous = end
        }
        return samples
    }
}

/// 計算結果は通常の位置キーとして焼き込み、再生時には計算しない。
public enum ClipPhysicsMath {
    public static func canApply(_ clip: Clip) -> Bool {
        ClipFollowMath.canFollow(clip)
    }

    @discardableResult
    public static func apply(physics: ClipPhysics, to clip: inout Clip) -> Bool {
        guard canApply(clip), clip.duration.isFinite, clip.duration > 0 else { return false }
        var p = physics.normalized
        if let saved = clip.physics {
            p.previousXKeys = saved.previousXKeys
            p.previousYKeys = saved.previousYKeys
            p.previousStaticX = saved.previousStaticX
            p.previousStaticY = saved.previousStaticY
            p.previousPositionPath = saved.previousPositionPath
        } else {
            p.previousXKeys = clip.keyframes["x"]
            p.previousYKeys = clip.keyframes["y"]
            p.previousStaticX = clip.x
            p.previousStaticY = clip.y
            p.previousPositionPath = clip.positionPath
        }

        let samples = Physics2D.simulate(p, duration: clip.duration)
        guard !samples.isEmpty else { return false }
        var xs: [Keyframe] = []
        var ys: [Keyframe] = []
        for sample in samples {
            let t = round6(sample.t)
            let x = sample.centerX / p.canvasWidth
            let y = sample.centerY / p.canvasHeight
            guard t.isFinite, x.isFinite, y.isFinite else { return false }
            let valueX = round6(Animation.clamp("x", x, in: clip))
            let valueY = round6(Animation.clamp("y", y, in: clip))
            guard valueX.isFinite, valueY.isFinite else { return false }
            // 丸めで同じ時刻になったら後の値を残す。
            if xs.last?.t == t {
                xs.removeLast()
                ys.removeLast()
            }
            xs.append(Keyframe(t: t, v: valueX))
            ys.append(Keyframe(t: t, v: valueY))
        }

        let before = clip
        clip.keyframes["x"] = xs
        clip.keyframes["y"] = ys
        clip.positionPath = nil
        clip.physics = p
        return clip != before
    }

    @discardableResult
    public static func clearPhysics(from clip: inout Clip) -> Bool {
        guard let p = clip.physics else { return false }
        clip.keyframes["x"] = p.previousXKeys
        clip.keyframes["y"] = p.previousYKeys
        clip.x = p.previousStaticX
        clip.y = p.previousStaticY
        clip.positionPath = p.previousPositionPath
        clip.physics = nil
        return true
    }

    private static func round6(_ v: Double) -> Double {
        (v * 1e6).rounded() / 1e6
    }
}

// MARK: - 障害物の取り込みと適用情報の組み立て(第2段)

/// 他クリップの評価済み矩形を障害物として取り込む。評価時刻は対象クリップの
/// start に固定する(物理は対象のローカル t=0 から計算するため、障害物も
/// その瞬間の姿で固定する)。取り込んだ矩形はスナップショットとして保存され、
/// 出典クリップの後編集では変わらない(取り直しは明示操作だけ)。
public enum PhysicsCapture {
    /// 出典クリップの評価済み矩形を 1 件の障害物にする。出典の表示区間外
    /// (対象の start が出典の区間に無い)・矩形を持たない種別は nil。
    public static func obstacle(source: Clip, target: Clip, renderer: Renderer) -> PhysicsObstacle? {
        let projectTime = target.start
        let local = projectTime - source.start
        guard local.isFinite, local >= 0, local <= source.duration else { return nil }
        guard let size = renderer.objectSize(of: source, at: projectTime),
              size.width > 0, size.height > 0 else { return nil }
        let w = Double(renderer.project.width), h = Double(renderer.project.height)
        guard w > 0, h > 0 else { return nil }
        let pos = Animation.position(in: source, at: local)
        guard pos.x.isFinite, pos.y.isFinite else { return nil }
        return PhysicsObstacle(centerX: pos.x * w, centerY: pos.y * h,
                               width: Double(size.width), height: Double(size.height),
                               sourceClipId: source.id)
    }

    /// 対象クリップ自身の開始時点の姿から、物理の適用情報を組み立てる。
    /// 重力の既定はキャンバス高さの約 2.78 倍(呼び出し側の責務をここで果たす)。
    /// 対象の矩形が取れなければ nil。
    public static func makePhysics(for target: Clip, renderer: Renderer,
                                   obstacles: [PhysicsObstacle] = []) -> ClipPhysics? {
        guard let size = renderer.objectSize(of: target, at: target.start),
              size.width > 0, size.height > 0 else { return nil }
        let w = Double(renderer.project.width), h = Double(renderer.project.height)
        guard w > 0, h > 0 else { return nil }
        let pos = Animation.position(in: target, at: 0)
        guard pos.x.isFinite, pos.y.isFinite else { return nil }
        return ClipPhysics(
            gravityY: 2.78 * h,
            obstacles: obstacles,
            startCenterX: pos.x * w, startCenterY: pos.y * h,
            startWidth: Double(size.width), startHeight: Double(size.height),
            canvasWidth: w, canvasHeight: h
        )
    }
}
