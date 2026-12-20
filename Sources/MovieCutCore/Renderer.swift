import Foundation
import CoreGraphics
import CoreText
import CoreImage

// MARK: - 色

/// "#rrggbb" / "#rgb"(先頭の # は省略可)を sRGB の CGColor に。
public func parseHexColor(_ s: String) -> CGColor? {
    var h = s.trimmingCharacters(in: .whitespaces)
    if h.hasPrefix("#") { h.removeFirst() }
    if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }
    guard h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
    return CGColor(srgbRed: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
}

private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
private let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
/// CoreImage は sRGB(ガンマ空間)で処理して、CSS の blur() と同じ見た目にする。共有してコンテキスト作成コストを避ける。
let ciContext = CIContext(options: [.workingColorSpace: sRGB, .outputColorSpace: sRGB])

// MARK: - クリップの動く値

/// 時刻 t(プロジェクトの時刻)でのクリップの位置・拡大・回転・不透明度・ぼかし。キーがなければ設定値そのまま(従来と同じ速さ)。
struct ClipPose {
    var x: Double, y: Double, scale: Double, rotation: Double, opacity: Double, blur: Double
    /// トランジションで位置・大きさ・回転が動いている(文字のビットマップキャッシュを使えない)。
    var transitionMoves = false
    /// トランジションの傾斜変形(度)。
    var skew = 0.0
    /// トランジションのモザイクのブロック(1920×1080 での px)。
    var pixelate = 0.0
    /// トランジションの境界ぼかしの帯(0〜0.5)。
    var feather = 0.0
    /// トランジションの「色へ抜ける」量(クリップ自身の画素を白/黒へ寄せる)。
    var dip: TransitionDip?

    init(_ c: Clip, at t: Double) {
        if c.keyframes.isEmpty {
            x = c.xOrDefault; y = c.yOrDefault; scale = c.scaleOrDefault
            rotation = c.rotationOrDefault; opacity = c.opacityOrDefault; blur = c.blurOrDefault
        } else {
            let r = t - c.start
            let pos = Animation.position(in: c, at: r)
            x = pos.x; y = pos.y
            scale = Animation.value(of: "scale", in: c, at: r); rotation = Animation.value(of: "rotation", in: c, at: r)
            opacity = min(max(Animation.value(of: "opacity", in: c, at: r), 0), 1); blur = max(0, Animation.value(of: "blur", in: c, at: r))
        }
    }

    /// トランジションの補正を上から重ねる(不透明度は掛け算、拡大は掛け算、位置はキャンバスの割合で足す、回転・ぼかしは足す)。
    /// ぼかしは 1920×1080 での px なので、`blurScale` で解像度に合わせる。
    mutating func apply(_ s: TransitionState, blurScale: Double) {
        x += s.offsetX; y += s.offsetY
        scale *= s.scaleMul
        rotation += s.rotationAdd
        opacity = min(max(opacity * s.opacityMul, 0), 1)
        blur += s.blurAdd * blurScale
        skew += s.skewXAdd
        pixelate = max(pixelate, s.pixelateAdd)
        feather = max(feather, s.feather)
        transitionMoves = s.movesGeometry
        dip = s.dip
    }

    /// 回転・反転が無い(切り抜きは絵そのものを切るので関係ない)。文字は拡大・切り抜きも「無し」のとき。
    /// 複合クリップが、キャンバスいっぱいに・変形なし・不透明度 100%・ぼかしなし(中身を親の画面に直接描ける)。
    var isFullCanvasCompound: Bool {
        x == 0.5 && y == 0.5 && scale == 1 && rotation == 0 && opacity >= 1 && blur <= 0
    }

    func isPlain(_ c: Clip) -> Bool {
        if rotation != 0 || skew != 0 || c.flipHOrDefault || c.flipVOrDefault { return false }
        if c.type == .text { return scale == 1 && (c.crop?.isEmpty ?? true) }
        return true
    }

    /// (x, y) へ移して、反転 → 回転(時計回り)をかける。拡大は大きさに含めてあるので、文字のときだけここで掛ける。
    func concat(_ c: Clip, ctx: CGContext, W: Double, H: Double) {
        ctx.translateBy(x: CGFloat(x * W), y: CGFloat(y * H))
        if rotation != 0 { ctx.rotate(by: CGFloat(rotation * .pi / 180)) }
        if skew != 0 { ctx.concatenate(CGAffineTransform(a: 1, b: 0, c: CGFloat(tan(skew * .pi / 180)), d: 1, tx: 0, ty: 0)) }
        if c.flipHOrDefault || c.flipVOrDefault { ctx.scaleBy(x: c.flipHOrDefault ? -1 : 1, y: c.flipVOrDefault ? -1 : 1) }
        if c.type == .text, scale != 1 { ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale)) }
    }
}

// MARK: - Renderer

/// 時刻 t のフレームを描く(renderer.js draw() と同じ)。座標は左上原点、ctx は project.width × project.height。
public struct Renderer {
    public let project: Project
    public let assets: RenderAssets
    /// 描画バックエンド(#77)。既定は自動(Metal が使えれば Metal、無ければ従来経路)。
    /// Core Image の段(エフェクト・ぼかし)だけがこの経路に載り、最終合成は従来どおり CGContext。
    public let backend: RenderBackend
    /// この描画で使う CIContext(バックエンド解決済み)。
    var ciCtx: CIContext { RenderContextProvider.shared.context(for: backend) }
    /// プレビュー用。手ぶれ補正の解析が無いとき、待たずに補正なしのコマを出し、解析が終わったらこれを呼ぶ(主スレッドへの送りは呼び出し側)。
    /// nil(既定・書き出し・CLI)のときは解析が終わるまで待つので、結果は常に同じ。
    public let onStabilized: (() -> Void)?
    /// プラグインエフェクトのプロバイダ(W2-13 の境界。F-1 で配線)。
    /// 既定は空 = プラグイン未導入で、描画は従来と完全一致する(追加方式の原則)。
    /// 呼び出し側(アプリのプレビュー・書き出し)がホストから解決して渡す。
    public let pluginEffectProviders: [any VideoEffectProviding]
    /// 複合クリップの中身を描くとき(`compoundFrame`)の状態。通常の描画では既定のまま。
    /// 祖先の複合クリップの id(循環を描かないため)・背景を塗るか・人物の立ち絵を描くか(中身では描かない)。
    /// プレビュー用。素材が見つからない画像・動画を、黙って飛ばさず「メディアが見つかりません」の札で描く。
    /// 既定 false(書き出しは従来どおり。書き出し前の確認で止める)。
    public var missingMediaPlaceholder = false
    /// 停止中のプレビュー描画のときだけ true。コマ取得の失敗を再試行と直前の正常コマで受ける(RenderAssets.videoFrame へ渡す)。
    let previewFrameFallback: Bool
    /// 除去モードのマスク(インペインティング)の作業解像度の上限(長辺)。プレビューも書き出し(動画・静止画・連番・PNG+WAV)も
    /// 同じ上限で埋める(4K でも計算量が上限で抑えられ、仕上がりの方針が揃う)。合成は元の解像度で行う。
    public static let inpaintMaxSide = Inpainting.workingMaxSide
    var compoundStack: [String] = []
    var drawsBackground = true
    var drawsPortraits = true
    /// 当てはめ(仕様12)領域がプロジェクトに1つでもあるか。initで1回だけ判定し、
    /// 領域の無い通常プロジェクトではクリップごとの割り当て走査を一切しない
    /// (毎フレーム全クリップ走査の回帰を防ぐ。2026-12-13 Claude差分チェック指摘)。
    let hasScreenFitRegions: Bool

    public init(project: Project, assets: RenderAssets, onStabilized: (() -> Void)? = nil, missingMediaPlaceholder: Bool = false, backend: RenderBackend = .auto, pluginEffectProviders: [any VideoEffectProviding] = [], previewFrameFallback: Bool = false) {
        self.project = project
        self.assets = assets
        self.onStabilized = onStabilized
        self.missingMediaPlaceholder = missingMediaPlaceholder
        self.backend = backend
        self.pluginEffectProviders = pluginEffectProviders
        self.previewFrameFallback = previewFrameFallback
        self.hasScreenFitRegions = project.tracks.contains { track in
            track.clips.contains { !($0.screenFitRegions ?? []).isEmpty }
        }
    }

    /// プラグインプロバイダが担当するエフェクト識別子の集合(小文字化済み)。プロバイダが空なら空集合。
    var pluginEffectIDs: Set<String> {
        Set(pluginEffectProviders.flatMap { $0.effectDescriptors.map { $0.id.lowercased() } })
    }

    /// クリップのエフェクトを解決する。プロバイダが空なら従来の resolve を builtin で包んだものと完全一致する。
    func resolvedEffects(_ c: Clip, atClipTime r: Double) -> [ResolvedClipEffect] {
        // 入力色空間が Rec.709 以外なら、他のエフェクトより先に作業空間(Rec.709)へ変換する。Rec.709(nil)は従来と完全に同じ道
        // 実効の入力色空間: クリップ指定 → プロジェクト既定 → Rec.709(第7波 配線。作業空間は Rec.709 固定)
        let cs = ProjectColorSettings.effectiveInputColorSpace(for: c, settings: project.colorSettings)
        var head: [ResolvedClipEffect] = cs == .rec709 ? [] : [.colorSpace(cs)]
        // グレーディングノード: 入力色空間の変換の後、カード式エフェクトの前に順番に評価する。ノードが無ければ空で、従来と完全に同じ
        head += c.resolvedGradeNodes()
        // ショットマッチ: 隣のショットの統計(キャッシュ)へ寄せる。設定が無い・参照先が無い・測れないときは何もしない
        if let sm = c.shotMatch, sm.strengthOrDefault > 0, let ref = shotMatchStats(for: c, settings: sm) {
            head.append(.shotMatch(ref, sm.strengthOrDefault))
        }
        guard c.hasActiveEffects || c.hasActivePluginEffect(effectIDs: pluginEffectIDs) else { return head }
        if pluginEffectProviders.isEmpty { return head + EffectPipeline.resolve(c, atClipTime: r).map { .builtin($0) } }
        return head + EffectPipeline.resolveAll(c, atClipTime: r, pluginProviders: pluginEffectProviders)
    }

    /// ショットマッチの参照の統計: 隣のクリップ(前なら末尾のコマ、次なら先頭のコマ)を測る。映像・画像以外の隣は参照にしない。
    func shotMatchStats(for c: Clip, settings: ShotMatchSettings) -> ColorTransfer.Stats? {
        guard let ref = ShotMatch.referenceClip(for: c, in: project), ref.type == .video || ref.type == .image else { return nil }
        let key = "sm|\(ref.id)|\(ref.src ?? "")|\(ref.start)|\(ref.duration)|\(ref.offset)|\(String(describing: ref.speed))|\(settings.resolvedSource.rawValue)"
        return ShotMatchStatsCache.shared.stats(key: key) {
            guard let frame = self.morphNeighborFrame(ref, edge: settings.resolvedSource == .previous ? .in : .out) else { return nil }
            return ColorTransfer.stats(of: frame)
        }
    }

    public func renderImage(t: Double) -> CGImage? {
        guard let ctx = Renderer.makeContext(width: project.width, height: project.height) else { return nil }
        render(t: t, into: ctx)
        return ctx.makeImage()
    }

    /// BGRA / premultipliedFirst の CGContext(書き出しの CVPixelBuffer と同じ並び)。
    static func makeContext(width: Int, height: Int) -> CGContext? {
        let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB, bitmapInfo: bitmapInfo)
        c?.interpolationQuality = .high
        return c
    }

    public func render(t: Double, into ctx: CGContext) {
        let W = Double(project.width), H = Double(project.height)
        ctx.saveGState()
        defer { ctx.restoreGState() }
        // 左上原点にする(画像や文字は描くときに局所的に上下を戻す)
        ctx.translateBy(x: 0, y: CGFloat(ctx.height))
        ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .high

        if drawsBackground, project.hasTransparentBackground {
            // 透明な背景: 書き出し用のバッファは前のコマが残っているので、はっきり消す
            ctx.clear(CGRect(x: 0, y: 0, width: W, height: H))
        } else if drawsBackground {
            ctx.setFillColor(parseHexColor(project.bg) ?? CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        }
        // カメラ(W3-02): 既定でないときだけ、最終合成にカメラ変換を 1 回かける。
        // 背景の塗りは変換の外なので、画面の端が常に見える場合も背景色で埋まる。
        // プレビュー(renderImage)も書き出し(render)もこの関数を通るため結果は一致する。
        if let cam = project.camera {
            let st = cam.state(at: t)
            if !st.isIdentity {
                ctx.saveGState()
                ctx.concatenate(CameraMath.transform(state: st, width: W, height: H))
                drawFrame(t: t, into: ctx)
                ctx.restoreGState()
                return
            }
        }
        drawFrame(t: t, into: ctx)
    }

    /// 左上原点の ctx に、時刻 t の中身(背景は除く)を描く。複合クリップの中身を、親の画面にそのまま描くときにも使う。
    func drawFrame(t: Double, into ctx: CGContext) {
        let W = Double(project.width), H = Double(project.height)
        var speaking: [String: Clip] = [:]  // charId -> 最後に見つかったボイス
        var subtitles: [Clip] = []

        for tr in project.tracks where !tr.isHidden {
            for c in tr.clips where t >= c.start && t < c.start + c.duration && !c.isDisabled {
                switch c.type {
                case .blur:
                    drawBlurRegion(c, t: t, ctx: ctx, W: W, H: H)
                case .adjustment:
                    applyAdjustment(c, t: t, ctx: ctx, W: W, H: H)
                case .visualizer:
                    drawVisualizer(c, t: t, ctx: ctx, W: W, H: H)
                case .shape:
                    drawShape(c, t: t, ctx: ctx, W: W, H: H)
                case .image, .video, .text, .compound, .scene, .tachie:
                    var pose = ClipPose(c, at: t)
                    var mask: TransitionMask?
                    if c.hasTransition {
                        // トランジション: キーフレームの値の上に重ねる(効く時間の外では何も変わらない)
                        let st = transitionState(c, pose: pose, t: t, W: W, H: H)
                        if !st.isIdentity {
                            pose.apply(st, blurScale: (W * H / (1920.0 * 1080.0)).squareRoot())
                            mask = st.mask
                            if pose.opacity <= 0 || (mask?.isEmpty ?? false) { continue }
                        }
                    }
                    // 減算だけは CGContext にモードが無いので、台紙を分けて画素合成する(他のモード・未設定は従来どおり)
                    // 色へ抜ける(dip)は減算でも効かせる(減算側は台紙へ色を塗ってから合成する)
                    if c.blendMode == .subtract {
                        drawSubtractClip(c, pose: pose, mask: mask, t: t, ctx: ctx, W: W, H: H)
                    } else if let dip = pose.dip, dip.amount > 0 {
                        drawDippedClip(c, pose: pose, mask: mask, dip: dip, t: t, ctx: ctx, W: W, H: H)
                    } else {
                        if let m = mask {
                            ctx.saveGState()
                            clip(ctx, mask: m, W: W, H: H)
                        }
                        // ブレンドモード: このクリップの描画全体に効かせる(終わりで必ず戻す)
                        if let blendMode = c.blendMode {
                            ctx.saveGState()
                            ctx.setBlendMode(blendMode.cgBlendMode)
                        }
                        drawClipStack(c, pose: pose, mask: mask, t: t, ctx: ctx, W: W, H: H, layerSourceOver: false)
                        // 当てはめ拡張: 顔のモザイク/ぼかしは土台の描画直後にその範囲へ掛ける
                        // (当てる素材は不要。プレビューも書き出しもこの経路で一致する)
                        drawScreenFitFaceEffects(c, t: t, ctx: ctx, W: W, H: H)
                        if c.blendMode != nil { ctx.restoreGState() }
                        if mask != nil { ctx.restoreGState() }
                    }
                case .voice:
                    if let id = c.charId { speaking[id] = c }
                    if c.subtitle != false { subtitles.append(c) }
                default:
                    break  // audio と未知の type は描かない
                }
            }
        }

        // 立ち絵(しゃべっている間は口パク)
        for ch in (drawsPortraits ? project.characters : []) {
            let v = speaking[ch.id]
            if v == nil && !ch.alwaysShow { continue }
            var open = v.map { mouthOpen($0, t: t) } ?? false
            // あいうえお口パク(母音画像が 1 つでもあるとき): 口の形はセリフの読みと音量から決める。ん・っ・無音は閉じる
            var vowelPath: String? = nil
            if let v, let vs = ch.imgVowels, !vs.isEmpty, let shape = lipShape(v, t: t) {
                open = shape != .closed
                if let k = shape.vowelKey, let p = vs[k], !p.isEmpty { vowelPath = p }
            }
            // 目: まばたき中は imgBlink(無ければ通常)。瞬きの種はしゃべっているクリップ、無ければキャラ。
            let blinking = ch.imgBlink != nil && Blink.isClosed(seed: v?.id ?? ch.id, t: t - (v?.start ?? 0))
            // 口: 開いていれば imgOpen。閉じていれば、その行の表情(タグ)か通常の立ち絵。
            let expr = v.flatMap { ExpressionTag.imagePath(for: $0.text ?? "", in: ch.expressions) }
            let path: String?
            if open, let vp = vowelPath { path = vp }
            else if open, let o = ch.imgOpen { path = o }
            else if blinking, let b = ch.imgBlink { path = b }
            else { path = expr ?? ch.imgClosed }
            let h = H * 0.6 * ch.scale
            let img: CGImage
            if let rig = ch.rig, rig.hasParts {
                // パーツ式: 表情 → 口 → まばたきを重ねた組み合わせで 1 枚に合成(組み合わせごとにキャッシュ)
                var mouth: RigMouth = .closed
                if v != nil {
                    if let vv = v, let vs = rig.vowels, !vs.isEmpty, let shape = lipShape(vv, t: t) {
                        mouth = shape.vowelKey.map { .vowel($0) } ?? .closed
                    } else { mouth = open ? .open : .closed }
                }
                let isBlink = rig.blink != nil && Blink.isClosed(seed: v?.id ?? ch.id, t: t - (v?.start ?? 0))
                let tag = v.flatMap { ExpressionTag.split($0.text ?? "").tag }
                let active = rig.resolvedActive(expression: tag, mouth: mouth, blinking: isBlink)
                guard let f = assets.rigCache.frame(paths: rig.paths(active: active), height: max(16, Int(h.rounded())), alignment: rig.alignmentOrDefault) else { continue }
                img = f
            } else {
                guard let p = path, let i = assets.image(at: p), i.height > 0 else { continue }
                img = i
            }
            guard img.height > 0 else { continue }
            let w = Double(img.width) * (h / Double(img.height))
            // 話し中バウンス(オプション): 音量に比例して上へ揺れる
            var lift = 0.0
            if let v, ch.bounce == true { lift = Bounce.lift(level: mouthLevel(v, t: t)) }
            ctx.saveGState()
            // バウンスは 1 ピクセル単位に丸める(小数位置の描画は拡大・補間の遅い経路になるため。バウンスなしは従来どおり)
            let cy = lift > 0 ? ((ch.y * H - lift * H).rounded()) : ch.y * H
            ctx.translateBy(x: CGFloat(ch.x * W), y: CGFloat(cy))
            if ch.flip { ctx.scaleBy(x: -1, y: 1) }
            drawCG(ctx, img, CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
            ctx.restoreGState()
        }

        // 字幕(キャラの色で縁取り)
        for c in subtitles {
            let ch = project.characters.first { $0.id == c.charId }
            drawSubtitle(c, t: t, outline: ch?.color ?? "#000000", ctx: ctx, W: W, H: H)
        }
    }

    /// クリップ 1 つの描画本体(トランジションのマスクとブレンドモードの包みは呼び出し側が付ける)。
    /// `layerSourceOver` が true のときは透明な台紙へ通常合成で描く前提(減算のレイヤー分離用)で、
    /// 不透明度の速い道(FastBlend)を使える。ブレンド付きでは複合の直接描画は従来どおり使わない
    /// (中身を 1 枚にまとめてから合成するのがブレンドの意味なので、減算でも同じ作法)。
    func drawClipStack(_ c: Clip, pose: ClipPose, mask: TransitionMask?, t: Double, ctx: CGContext, W: Double, H: Double, layerSourceOver: Bool) {
        // 複合クリップで、キャンバスいっぱいに・効果なし・不透明度 100% なら、中身を親の画面に直接描く(中間の画像を作らない)。
        // 直接描くので、まとめる前のクリップを描いたときと画素が完全に一致する
        if (c.type == .compound || c.type == .scene), mask == nil, c.mask == nil, c.objectMask == nil, c.hslMask == nil, c.blendMode == nil, pose.isFullCanvasCompound, (c.crop?.isEmpty ?? true), !c.flipHOrDefault, !c.flipVOrDefault, pose.skew == 0, !c.hasActiveEffects, !c.hasActiveGradeNodes, ProjectColorSettings.effectiveInputColorSpace(for: c, settings: project.colorSettings) == .rec709, c.shotMatch == nil, !c.hasActiveWarp(at: t - c.start), !c.hasActivePluginEffect(effectIDs: pluginEffectIDs), pose.pixelate < 2, pose.feather <= 0.01, let child = nestedRenderer(c) {
            ctx.saveGState()
            child.drawFrame(t: t - c.start + c.offset, into: ctx)
            ctx.restoreGState()
            return
        }
        // エフェクトは、クリップ自身の画素(変形まで済み)にかけてから、不透明度・マスクで重ねる。無いクリップは従来の速い道
        var fx = resolvedEffects(c, atClipTime: t - c.start)
        // トランジションのモザイク解除: ブロックの大きさをエフェクトとして足す(クリップ自身の設定は変えない)
        if pose.pixelate >= 2 {
            fx.append(.builtin(ResolvedEffect(kind: .pixelate, values: ["size": pose.pixelate], color: "#000000")))
        }
        // 境界ぼかし: 先に全体をぼかして描き、その上から「縁だけ薄い」マスクで鮮明な絵を重ねる
        let featherActive = pose.feather > 0.01
        var drawPose = pose
        if featherActive {
            var blurredPose = pose
            blurredPose.blur = max(pose.blur, 45 * pose.feather)
            drawBlurredClip(c, pose: blurredPose, t: t, ctx: ctx, W: W, H: H)
            ctx.saveGState()
            // 帯はクリップの枠に対する割合(キャンバス全体ではない)
            let fb = contentBounds(c, pose: pose, t: t) ?? CGRect(x: 0, y: 0, width: W, height: H)
            if let fm = featherMaskImage(feather: pose.feather, rect: fb) {
                ctx.clip(to: fb, mask: fm)
            }
            drawPose.blur = 0
        }
        if !fx.isEmpty || c.mask != nil || c.objectMask != nil || c.hslMask != nil || c.hasActiveWarp(at: t - c.start) {
            drawEffectedClip(c, pose: drawPose, effects: fx, t: t, ctx: ctx, W: W, H: H)
        } else if drawPose.blur > 0 {
            drawBlurredClip(c, pose: drawPose, t: t, ctx: ctx, W: W, H: H)
        } else {
            ctx.saveGState()
            ctx.setAlpha(CGFloat(drawPose.opacity))
            drawClipContent(c, pose: drawPose, t: t, ctx: ctx, W: W, H: H, fastFade: mask == nil && (layerSourceOver || c.blendMode == nil) && !featherActive, fadeAlpha: drawPose.opacity)
            ctx.restoreGState()
        }
        if featherActive { ctx.restoreGState() }
    }

    /// 色へ抜けるトランジション: クリップだけを透明な台紙へ描き、自身の不透明な部分を白/黒へ寄せてから本物の ctx へ重ねる。
    /// 透明な部分は透明のまま(sourceAtop)。マスクとブレンドモードは台紙を重ねる側へ付ける。
    func drawDippedClip(_ c: Clip, pose: ClipPose, mask: TransitionMask?, dip: TransitionDip, t: Double, ctx: CGContext, W: Double, H: Double) {
        let cw = ctx.width, ch = ctx.height
        guard cw > 0, ch > 0, let layer = Renderer.makeContext(width: cw, height: ch) else { return }
        layer.concatenate(ctx.ctm)
        layer.interpolationQuality = .high
        drawClipStack(c, pose: pose, mask: nil, t: t, ctx: layer, W: W, H: H, layerSourceOver: true)
        applyDip(layer, dip)
        guard let image = layer.makeImage() else { return }
        ctx.saveGState()
        if let m = mask { clip(ctx, mask: m, W: W, H: H) }
        if let blendMode = c.blendMode { ctx.setBlendMode(blendMode.cgBlendMode) }
        drawDeviceImage(ctx, image)
        ctx.restoreGState()
    }

    /// 台紙の不透明な部分を dip の色へ寄せる(透明な部分はそのまま)。
    /// 台紙はデバイス座標で全面を塗る: カメラで縮小してもキャンバスの外へはみ出した部分まで色が乗る。
    func applyDip(_ layer: CGContext, _ dip: TransitionDip) {
        let a = CGFloat(min(max(dip.amount, 0), 1)), v: CGFloat = dip.white ? 1 : 0
        layer.saveGState()
        layer.concatenate(layer.ctm.inverted())
        layer.setBlendMode(.sourceAtop)
        layer.setFillColor(CGColor(srgbRed: v, green: v, blue: v, alpha: a))
        layer.fill(CGRect(x: 0, y: 0, width: layer.width, height: layer.height))
        layer.restoreGState()
    }

    /// デバイス座標(ctx と同じ画素サイズ)の台紙を、変換なしでそのまま重ねる。
    /// 台紙は ctx の CTM(上下反転・カメラ変換)を引き継いで描いてあるので、
    /// CTM のまま描き戻すと変換が二重にかかる。クリップ(切り抜き)はユーザー空間のままかけてあるので保たれる。
    func drawDeviceImage(_ ctx: CGContext, _ image: CGImage) {
        ctx.saveGState()
        ctx.concatenate(ctx.ctm.inverted())
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
        ctx.restoreGState()
    }

    /// 減算ブレンド: CGContext に減算が無いため、(1) このクリップだけを透明な台紙へ通常合成で描き、
    /// (2) いまキャンバスにある絵を下地として `SubtractBlend` で画素合成して書き戻す。
    /// プレビュー(renderImage)も書き出し(ピクセルバッファへの render)も BGRA 事前乗算の
    /// ビットマップ ctx でこの関数を通るため、結果は一致する。減算でないクリップは通らない。
    /// 台紙は本物の ctx の CTM(上下反転・カメラ変換を含む)を引き継ぐので、位置・変形は他のモードと揃う。
    /// トランジションのマスクは台紙側へ付ける(マスクの外は台紙が透明 = 合成結果は下地そのまま)。
    func drawSubtractClip(_ c: Clip, pose: ClipPose, mask: TransitionMask?, t: Double, ctx: CGContext, W: Double, H: Double) {
        guard pose.opacity > 0 else { return }
        let cw = ctx.width, ch = ctx.height
        guard cw > 0, ch > 0, let layer = Renderer.makeContext(width: cw, height: ch) else { return }
        layer.concatenate(ctx.ctm)
        layer.interpolationQuality = .high
        if let m = mask {
            layer.saveGState()
            clip(layer, mask: m, W: W, H: H)
        }
        drawClipStack(c, pose: pose, mask: mask, t: t, ctx: layer, W: W, H: H, layerSourceOver: true)
        if mask != nil { layer.restoreGState() }
        // 色へ抜ける: 台紙の不透明な部分を白/黒へ寄せてから下地と合成する(通常ブレンドの dip と同じ見た目の順序)
        if let dip = pose.dip, dip.amount > 0 { applyDip(layer, dip) }

        // 合成してよい範囲: 呼び出し側にキャンバスより小さい切り抜き(複合の直接描画で親の
        // トランジションマスクが付いている場合など)があれば、その範囲を CTM で写した画素範囲だけに絞る。
        // 切り抜きの形そのものではなく外接する四角で絞るため、丸いマスク等の隅では近似になる。
        // 通常(切り抜き無し)はキャンバス全体。
        var xRange = 0..<cw, yRange = 0..<ch
        let clipBox = ctx.boundingBoxOfClipPath
        if !clipBox.isInfinite, !clipBox.isNull, clipBox.width < W || clipBox.height < H || clipBox.minX > 0 || clipBox.minY > 0 {
            let corners = [CGPoint(x: clipBox.minX, y: clipBox.minY), CGPoint(x: clipBox.maxX, y: clipBox.minY),
                           CGPoint(x: clipBox.minX, y: clipBox.maxY), CGPoint(x: clipBox.maxX, y: clipBox.maxY)]
                .map { $0.applying(ctx.ctm) }
            let xs = corners.map { $0.x }, ys = corners.map { $0.y }
            // 範囲を作る前に上下限を比べる。画面の完全な外だと下限>上限になり `..<` がトラップする。
            let x0 = max(0, Int(floor(xs.min() ?? 0))), x1 = min(cw, Int(ceil(xs.max() ?? 0)))
            let y0 = max(0, Int(floor(ys.min() ?? 0))), y1 = min(ch, Int(ceil(ys.max() ?? 0)))
            guard x0 < x1, y0 < y1 else { return }
            xRange = x0..<x1
            yRange = y0..<y1
        }

        // 本道: 両方とも BGRA 事前乗算のビットマップなら、メモリへ直接合成する(FastBlend と同じ形式条件)
        let compatible = ctx.bitsPerComponent == 8 && ctx.bitsPerPixel == 32
            && ctx.alphaInfo == .premultipliedFirst && ctx.bitmapInfo.contains(.byteOrder32Little)
        if compatible, let dst = ctx.data, let src = layer.data {
            SubtractBlend.composite(target: dst.assumingMemoryBound(to: UInt8.self), targetStride: ctx.bytesPerRow,
                                    source: src.assumingMemoryBound(to: UInt8.self), sourceStride: layer.bytesPerRow,
                                    xRange: xRange, yRange: yRange)
            return
        }
        // 予備道(ビットマップでない ctx 用): 下地と台紙をバイト列へ写して合成し、.copy で描き戻す
        guard let backdropImage = ctx.makeImage(), let layerImage = layer.makeImage(),
              let backdropBuf = Self.bitmapCopy(backdropImage), let layerBuf = Self.bitmapCopy(layerImage) else { return }
        var result = backdropBuf.bytes
        result.withUnsafeMutableBytes { raw in
            layerBuf.bytes.withUnsafeBytes { sraw in
                guard let tp = raw.baseAddress, let sp = sraw.baseAddress else { return }
                SubtractBlend.composite(target: tp.assumingMemoryBound(to: UInt8.self), targetStride: backdropBuf.stride,
                                        source: sp.assumingMemoryBound(to: UInt8.self), sourceStride: layerBuf.stride,
                                        xRange: 0..<cw, yRange: 0..<ch)
            }
        }
        guard let resultCtx = CGContext(data: &result, width: cw, height: ch, bitsPerComponent: 8, bytesPerRow: backdropBuf.stride,
                                        space: sRGB, bitmapInfo: bitmapInfo),
              let resultImage = resultCtx.makeImage() else { return }
        ctx.saveGState()
        ctx.setBlendMode(.copy)
        drawDeviceImage(ctx, resultImage)
        ctx.restoreGState()
    }

    /// 画像を BGRA 事前乗算のバイト列へ写す(減算の予備道用)。
    private static func bitmapCopy(_ image: CGImage) -> (bytes: [UInt8], stride: Int)? {
        let w = image.width, h = image.height
        guard w > 0, h > 0 else { return nil }
        let stride = w * 4
        var bytes = [UInt8](repeating: 0, count: stride * h)
        guard let ctx = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: stride,
                                  space: sRGB, bitmapInfo: bitmapInfo) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return (bytes, stride)
    }

    // MARK: トランジション

    /// 時刻 t のクリップのトランジション補正。スライドのときだけ、クリップの枠の大きさ(画面の外へ出し切る移動量)を測る。
    func transitionState(_ c: Clip, pose: ClipPose, t: Double, W: Double, H: Double) -> TransitionState {
        var size: (w: Double, h: Double) = (0, 0)
        let needsSize = (c.transitionIn?.known?.needsSize ?? false) || (c.transitionOut?.known?.needsSize ?? false)
        if needsSize, let s = objectSize(of: c, at: t), W > 0, H > 0 { size = (s.width / W, s.height / H) }
        return TransitionMath.apply(c, t: t, center: (pose.x, pose.y), size: size)
    }

    /// 左上原点の ctx を、トランジションの形で切り抜く(この後の描画はその内側だけ)。
    func clip(_ ctx: CGContext, mask: TransitionMask, W: Double, H: Double) {
        switch mask {
        case .rect(let x, let y, let w, let h):
            ctx.clip(to: CGRect(x: x * W, y: y * H, width: w * W, height: h * H))
        case .circle(let r):
            let R = r * (W * W + H * H).squareRoot() / 2
            ctx.addEllipse(in: CGRect(x: W / 2 - R, y: H / 2 - R, width: 2 * R, height: 2 * R))
            ctx.clip()
        case .ruleImage(let name, let p, let s, let src):
            guard p < 1 else { return }
            if let img = ruleMaskImage(name: name, progress: p, softness: s, source: src, W: W, H: H) {
                ctx.clip(to: CGRect(x: 0, y: 0, width: W, height: H), mask: img)
            }
        case .clock(let f):
            guard f < 1 else { return }
            // 12 時から時計回り(画面では角度が増える向き)に f 周ぶんの扇形。半径は四隅に届く大きさ
            let R = (W * W + H * H).squareRoot()
            let cx = W / 2, cy = H / 2
            let sweep = min(max(f, 0), 1) * 2 * Double.pi
            let steps = max(2, Int((sweep / (Double.pi / 180)).rounded(.up)))
            let a0 = -Double.pi / 2
            let path = CGMutablePath()
            path.move(to: CGPoint(x: cx, y: cy))
            for i in 0...steps {
                let a = a0 + sweep * Double(i) / Double(steps)
                path.addLine(to: CGPoint(x: cx + R * cos(a), y: cy + R * sin(a)))
            }
            path.closeSubpath()
            ctx.addPath(path)
            ctx.clip()
        }
    }

    // MARK: ルールワイプ・境界ぼかしのマスク画像

    /// グレースケール画素列(行優先・左上原点)からマスク用の CGImage を作る。
    /// 描画側の座標は左上原点に反転済みで、そのまま渡すとマスクが上下逆になるため、行を逆順にする。
    static func grayMaskImage(pixels: [UInt8], w: Int, h: Int) -> CGImage? {
        guard w > 0, h > 0, pixels.count == w * h else { return nil }
        var flipped = [UInt8](repeating: 0, count: w * h)
        for j in 0..<h { flipped.replaceSubrange((h - 1 - j) * w..<(h - j) * w, with: pixels[j * w..<(j + 1) * w]) }
        guard let provider = CGDataProvider(data: Data(flipped) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w,
                       space: CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!, bitmapInfo: [],
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// マスクの解像度(速さのためキャンバスより落とす。縦横比は保つ)。
    static func maskResolution(W: Double, H: Double) -> (w: Int, h: Int) {
        let mw = max(2, min(Int(W.rounded()), 640))
        let mh = max(2, Int((Double(mw) * H / max(W, 1)).rounded()))
        return (mw, min(mh, 640))
    }

    /// ルールワイプのマスク画像。カスタム画像は素材を輝度に直してルール値にし、
    /// 読めないときは横ルールに倒す。
    func ruleMaskImage(name: String, progress p: Double, softness s: Double, source: String?, W: Double, H: Double) -> CGImage? {
        let (mw, mh) = Self.maskResolution(W: W, H: H)
        let pixels: [UInt8]
        if name == "custom" {
            if let src = source, let img = assets.image(at: src), let field = luminanceField(img, w: mw, h: mh) {
                pixels = RuleWipeMath.maskPixels(field: field, width: mw, height: mh, progress: p, softness: s)
            } else {
                pixels = RuleWipeMath.maskPixels(.horizontal, progress: p, softness: s, width: mw, height: mh)
            }
        } else {
            pixels = RuleWipeMath.maskPixels(RuleWipeKind(rawValue: name) ?? .horizontal, progress: p, softness: s, width: mw, height: mh)
        }
        return Self.grayMaskImage(pixels: pixels, w: mw, h: mh)
    }

    /// 境界ぼかしのマスク画像(内側が不透明、縁が透明)。大きさはクリップの枠に合わせる。
    func featherMaskImage(feather f: Double, rect: CGRect) -> CGImage? {
        let (mw, mh) = Self.maskResolution(W: Double(rect.width), H: Double(rect.height))
        return Self.grayMaskImage(pixels: FeatherMath.maskPixels(feather: f, width: mw, height: mh), w: mw, h: mh)
    }

    /// 画像を w×h の輝度(ルール値 0〜1、行優先・左上原点)に直す。
    func luminanceField(_ img: CGImage, w: Int, h: Int) -> [Double]? {
        var bytes = [UInt8](repeating: 0, count: w * h)
        guard let ctx = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!, bitmapInfo: []) else { return nil }
        // 左上原点の並びにする(そのまま描くと下から読むことになる)
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return RuleWipeMath.fieldFromLuminance(bytes)
    }

    // MARK: 口パク

    func mouthOpen(_ clip: Clip, t: Double) -> Bool {
        guard let src = clip.src, let st = assets.mouthStates(for: src) else { return false }
        let i = Int(floor((t - clip.start + clip.offset) * 60))
        return i >= 0 && i < st.count && st[i]
    }

    /// あいうえお口パク: 時刻 t の口の形。セリフの文字か音声が無いときは nil(従来の開閉に戻す)。
    func lipShape(_ clip: Clip, t: Double) -> Viseme? {
        guard let src = clip.src, let text = clip.text,
              let vis = assets.visemes(src: src, text: text, offset: clip.offset, duration: clip.duration) else { return nil }
        let i = Int(floor((t - clip.start + clip.offset) * 60))
        return i >= 0 && i < vis.count ? vis[i] : .closed
    }

    /// 話しているクリップの、時刻 t での音量(RMS)。素材が無ければ 0。
    func mouthLevel(_ clip: Clip, t: Double) -> Float {
        guard let src = clip.src, let env = assets.mouthEnvelope(for: src) else { return 0 }
        let i = Int(floor((t - clip.start + clip.offset) * 60))
        return i >= 0 && i < env.count ? env[i] : 0
    }

    // MARK: クリップ本体

    /// 動画クリップの、時刻 t(プロジェクトの時刻)に出すコマ。速度・逆再生・フリーズは `ClipTiming` で素材の時刻に直す
    /// (速度 1・順再生は従来と同じ `t − start + offset`)。
    func videoFrame(_ c: Clip, src: String, at t: Double) -> CGImage? {
        // フレームブレンド(速度 1 未満のとき): 素材の時刻を、コマの間隔(プロジェクトの fps の格子)で隣り合う 2 コマに分けて混ぜる
        if ClipTiming.blendsFrames(c, atClipTime: t - c.start) {
            let grid = project.fps
            let idx = ClipTiming.sourceTime(of: c, atClipTime: t - c.start) * grid
            let i0 = floor(idx), w = idx - i0
            guard let a = assets.videoFrame(path: src, time: i0 / grid, reverse: false, exact: true, fallbackToLastGood: previewFrameFallback) else { return nil }
            if w < 1e-6 { return a }
            guard let b = assets.videoFrame(path: src, time: (i0 + 1) / grid, reverse: false, exact: true, fallbackToLastGood: previewFrameFallback) else { return a }
            // オプティカルフロー補間: 動きに沿った中間のコマ。求められなければ従来のフレームブレンドへ戻す
            if c.opticalFlowOn,
               let f = OpticalFlowInterpolator.frame(a, b, weight: w, key: "\(src)|\(Int(i0))|\(grid)", cache: assets.flowCache) { return f }
            return FrameBlend.mix(a, b, weight: w) ?? a
        }
        let remap = c.hasTimeRemap
        let st = remap ? ClipTiming.frameSourceTime(of: c, atClipTime: t - c.start, fps: project.fps) : t - c.start + c.offset
        return assets.videoFrame(path: src, time: st, reverse: c.effectiveReverse, exact: remap, fallbackToLastGood: previewFrameFallback)
    }

    /// モーフカット: 時刻 t でモーフが効いていれば、境界の相手のコマと raw を変形してつないだコマを返す。相手が無い・作れないときは raw のまま。
    func morphAdjustedFrame(_ c: Clip, raw: CGImage, at t: Double) -> CGImage {
        guard let st = TransitionMath.apply(c, t: t).morphCut else { return raw }
        // 相手クリップとそのコマ
        guard let track = project.tracks.first(where: { $0.clips.contains { $0.id == c.id } }),
              let ni = MorphCut.neighborIndex(clips: track.clips, for: c.id, edge: st.isIn ? .in : .out) else { return raw }
        let n = track.clips[ni]
        guard let nFrame = morphNeighborFrame(n, edge: st.isIn ? .in : .out) else { return raw }
        let (a, b) = st.isIn ? (nFrame, raw) : (raw, nFrame)
        // フロー(境界ペアでキャッシュ。相手→自分の向きで A→B)
        // 相手のコマは境界で固定だが、自分のコマ(raw)は時刻で変わる。時刻と素材位置を鍵に含めないと、最初のフローを別のコマ対に使い回す
        let key = "morph|\(st.isIn ? n.id : c.id)|\(st.isIn ? c.id : n.id)|\(Int((t * 1000).rounded()))|\(c.offset)|\(n.offset)"
        let flow = assets.flowCache.flow(forKey: key) { OpticalFlowInterpolator.flow(from: a, to: b) }
        // 顔(位置合わせ優先のときだけ検出。キャッシュ経由)
        let tr = st.isIn ? c.transitionIn : c.transitionOut
        let params = tr?.morphParameters ?? MorphCutParameters()
        var facesA: [CGRect] = [], facesB: [CGRect] = []
        if params.facePriority {
            facesA = FaceDetectionCache.shared.rects(key: "morphface|\(key)|a") { a }
            facesB = FaceDetectionCache.shared.rects(key: "morphface|\(key)|b") { b }
        }
        return MorphCut.morphImage(a, b, weight: st.weight, flow: flow, facesA: facesA, facesB: facesB, params: params) ?? raw
    }

    /// 境界の相手クリップの代表コマ。.in の相手 = 自分の直前のコマ(相手の末尾)、.out の相手 = 相手の先頭コマ。
    func morphNeighborFrame(_ n: Clip, edge: TransitionEdge) -> CGImage? {
        guard let src = n.src else { return nil }
        if n.type == .image { return assets.image(at: src) }
        guard n.type == .video else { return nil }
        let t = edge == .in ? max(n.start, n.start + n.duration - 1 / max(project.fps, 1)) : n.start
        return videoFrame(n, src: src, at: t)
    }

    /// 上下反転した ctx(左上原点)に CGImage を rect へ描く。
    func drawCG(_ ctx: CGContext, _ img: CGImage, _ rect: CGRect) {
        ctx.saveGState()
        if ProcessInfo.processInfo.environment["MCQ"] == "none" { ctx.interpolationQuality = .none }
        if ProcessInfo.processInfo.environment["MCQ"] == "low" { ctx.interpolationQuality = .low }
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: rect.width, height: rect.height))
        ctx.restoreGState()
    }

    /// image / video / text を現在の alpha で描く。
    /// 当てはめ拡張: 土台クリップの顔領域(モザイク/ぼかし)を土台の絵の上に重ねる。
    /// 座標は他の当てはめと同じく「土台がキャンバスいっぱい」前提(既知の割り切り)。
    func drawScreenFitFaceEffects(_ c: Clip, t: Double, ctx: CGContext, W: Double, H: Double) {
        guard c.type == .image || c.type == .video,
              let regions = c.screenFitRegions,
              regions.contains(where: { $0.visible && $0.isFaceEffectOnly }),
              let baseFrame = trackingFrame(of: c, at: t) else { return }
        for region in regions where region.visible && region.isFaceEffectOnly {
            guard let points = region.shapePoints(at: t - c.start),
                  let overlay = ScreenFitRender.renderFaceEffect(
                    base: baseFrame, region: region, points: points,
                    canvasWidth: Int(W.rounded()), canvasHeight: Int(H.rounded())) else { continue }
            drawCG(ctx, overlay, CGRect(x: 0, y: 0, width: W, height: H))
        }
    }

    /// 順序: 切り抜き → 反転 → 拡大 → (クリップの中心まわりに)回転 → (x, y) へ移動。何も変形しないクリップは従来と同じ描き方。
    func drawClipContent(_ c: Clip, pose: ClipPose, t: Double, ctx: CGContext, W: Double, H: Double, fastFade: Bool = false, fadeAlpha: Double = 1) {
        switch c.type {
        case .image, .video, .compound, .scene:
            var img: CGImage?
            if c.type == .compound {
                img = compoundFrame(c, t: t)
            } else if c.type == .scene {
                img = sceneFrame(c, t: t)
            } else if let src = c.src {
                img = c.type == .image ? (c.playsAnimation == true ? assets.animatedImage(at: src, elapsed: max(0, t - c.start) * c.effectiveSpeed + c.offset) : assets.image(at: src)) : videoFrame(c, src: src, at: t)
            }
            // 手ぶれ補正(映像のみ): 解析は素材ごとに 1 回だけ(キャッシュ)。切り抜き・拡大より前に、コマそのものを補正する
            if c.type == .video, c.stabilizeStrength > 0, let src = c.src, let raw = img {
                img = stabilized(c, src: src, frame: raw, t: t)
            }
            // ローリングシャッター・レンズ歪みの補正(映像・画像のみ。設定が無いクリップは何もしない = 従来と同じ)
            if c.type == .video || c.type == .image, c.rollingShutter != nil || c.lensCorrection != nil, let raw = img {
                img = geometryCorrected(c, raw: raw, at: t)
            }
            // モーフカット(映像・画像のみ): 境界の相手のコマと変形してつなぐ。モーフでなければ従来のまま
            if c.type == .video || c.type == .image, let raw = img { img = morphAdjustedFrame(c, raw: raw, at: t) }
            guard var im = img, im.width > 0, im.height > 0 else {
                // 画像が取れなかったとき、素材ファイルが無ければ札を出す(プレビューのみ。存在確認はここでだけ)
                if missingMediaPlaceholder, c.type != .compound, c.type != .scene, MissingMediaPlaceholder.isMissing(c) {
                    drawMissingPlaceholder(c, pose: pose, ctx: ctx, W: W, H: H)
                }
                return
            }
            let w0 = Double(im.width), h0 = Double(im.height)
            let fit = min(W / w0, H / h0) * pose.scale
            if let crop = c.crop, !crop.isEmpty, let cut = Renderer.cropped(im, crop) { im = cut }
            // 擬似カメラロール（仕様 07。映像のみ）: クロップ後の絵へ仮想カメラの窓を適用する。
            // 描画サイズはカメラ適用前の寸法 × fit（窓の中身が元の絵の枠いっぱいに表示される）。
            var camBase: (w: Double, h: Double)? = nil
            if c.type == .video, let pc = c.pseudoCamera, pc.enabled {
                let st = pc.state(at: t - c.start)
                if !st.isIdentity, let cam = PseudoCameraRenderer.frame(im, state: st) {
                    camBase = (Double(im.width), Double(im.height))
                    im = cam
                }
            }
            // 当てはめ(仕様12): このクリップが当てはめ先へ割り当てられていたら、通常の描き方ではなく
            // 領域の形へ変形して描く(複数領域に同じ素材も可)。非表示・形が使えない領域は描かず、
            // 素材を浮かせない。プレビューも書き出しもこの経路を通るので絵は一致する。
            if hasScreenFitRegions, c.type == .image || c.type == .video {
                let assignments = ScreenFitAssignments.forClip(c.id, in: project)
                if !assignments.isEmpty {
                    for (base, region) in assignments where region.visible {
                        guard t >= base.start, t < base.start + base.duration,
                              let shapePoints = region.shapePoints(at: t - base.start) else { continue }
                        // 顔領域は顔の範囲(目元・口元など)の四角形へ素材を当てる
                        let points = region.isFace
                            ? (ScreenFitMath.faceRangeQuad(points: shapePoints, range: region.faceRange) ?? shapePoints)
                            : shapePoints
                        var source = im
                        // 当てる素材の開始位置・再生速度の調整(領域ごと)
                        if c.type == .video, let src = c.src,
                           region.sourceOffsetOrDefault != 0 || region.sourceSpeedOrDefault != 1,
                           let shifted = videoFrame(c, src: src,
                                                    at: c.start + (t - c.start) * region.sourceSpeedOrDefault
                                                        + region.sourceOffsetOrDefault) {
                            source = shifted
                        }
                        var baseAverage: (r: Double, g: Double, b: Double)?
                        if region.tintStrengthOrDefault > 0,
                           let baseFrame = trackingFrame(of: base, at: t) {
                            baseAverage = ScreenFitRender.averageColor(of: baseFrame, region: region, points: points)
                        }
                        guard let fitted = ScreenFitRender.render(source: source, region: region, points: points,
                                                                  canvasWidth: Int(W.rounded()),
                                                                  canvasHeight: Int(H.rounded()),
                                                                  baseAverage: baseAverage) else { continue }
                        ctx.saveGState()
                        ctx.setAlpha(CGFloat(pose.opacity * region.opacityOrDefault))
                        drawCG(ctx, fitted, CGRect(x: 0, y: 0, width: W, height: H))
                        ctx.restoreGState()
                    }
                    return
                }
            }
            // 平面トラッキング(第7波): 追跡した四角形へコーナーピンで貼る(位置・拡大・回転は四角形が決める)。
            // 時刻が追跡の範囲外・見失い以降・四角形が使えないときは、通常の描き方のまま
            if c.type == .image || c.type == .video, let pt = c.planarTrack, let quad = pt.quad(at: t - c.start),
               let pinned = FrameGeometry.cornerPin(im, quad: quad, canvasWidth: Int(W.rounded()), canvasHeight: Int(H.rounded())) {
                ctx.saveGState()
                ctx.setAlpha(CGFloat(pose.opacity))
                drawCG(ctx, pinned, CGRect(x: 0, y: 0, width: W, height: H))
                ctx.restoreGState()
                return
            }
            let w = (camBase?.w ?? Double(im.width)) * fit, h = (camBase?.h ?? Double(im.height)) * fit
            if pose.isPlain(c) {
                let r = CGRect(x: pose.x * W - w / 2, y: pose.y * H - h / 2, width: w, height: h)
                if fadeAlpha > 0, fadeAlpha < 1, fastFade {
                    if FastBlend.drawFaded(ctx, im, rect: r, alpha: fadeAlpha) { return }
                    if drawFadedViaTemp(ctx, im, rect: r, alpha: fadeAlpha, W: W, H: H) { return }
                }
                drawCG(ctx, im, r)
            } else {
                ctx.saveGState()
                pose.concat(c, ctx: ctx, W: W, H: H)
                drawCG(ctx, im, CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
                ctx.restoreGState()
            }
        case .tachie:
            drawTachie(c, pose: pose, t: t, ctx: ctx, W: W, H: H)
        case .text:
            let size = c.fontSize ?? 80
            let blurred = pose.blur > 0
            let style = c.textStyle
            // カウントダウンの文字(無ければ text そのもの)
            let shown = c.displayText(at: t, in: project)
            // 文字制御タグがあるときは、タグを文字として数えない(アニメーション・カラオケはプレーンな文で数える)
            let animText = TextMarkup.plainIfTagged(shown, baseSize: size, baseLetterSpacing: style?.letterSpacingOrDefault ?? 0)
            // 文字のアニメーション(入場・退場・ループの合成。終わったあとは静止した文字と同じ速い道)
            var pose = pose
            var visible: Int?
            var animating = false
            var restoreAlpha = false
            var charAnim: CharAnimSpec?
            defer { if restoreAlpha { ctx.restoreGState() } }
            let rel = t - c.start
            let relEnd = c.start + c.duration - t
            // ずらしのある動きは単位ごとに描く(入場・退場・ループそれぞれ)。
            // 縦書きでは単位表を作らず文字単位に落ちるので、動きの窓の判定も文字数で数える
            let vertical = style?.verticalOrDefault ?? false
            func effUnitCount(_ u: TextAnimUnit) -> Int {
                vertical ? TextAnimMath.charCount(text: animText) : TextAnimMath.unitCount(text: animText, unit: u)
            }
            var spec = CharAnimSpec(rel: rel, relEnd: relEnd, baseAlpha: fadeAlpha)
            var useChars = false
            if let a = c.textAnim, let u = a.staggerUnit, TextAnimMath.unitActive(a, unitCount: effUnitCount(u), rel: rel) { spec.inAnim = a; useChars = true }
            if let a = c.textAnimOut, let u = a.staggerUnit, TextAnimMath.unitOutActive(a, unitCount: effUnitCount(u), relEnd: relEnd) { spec.outAnim = a; useChars = true }
            if let a = c.textAnimLoop, a.known?.isLoopOnly == true, a.staggerUnit != nil { spec.loopAnim = a; useChars = true }
            // ずらしの無い動きは全体で合成する。ループ分は pose に混ぜず、描画の直前に ctx 変換で受ける(キャッシュを保つため)
            var whole: [TextAnimState] = []
            if let a = c.textAnim, a.staggerUnit == nil { whole.append(TextAnimMath.state(a, text: animText, rel: rel, size: size)) }
            if let a = c.textAnimOut, a.staggerUnit == nil { whole.append(TextAnimMath.stateOut(a, text: animText, relEnd: relEnd, size: size)) }
            let st = TextAnimMath.merged(whole)
            var loopSt = TextAnimState()
            if let a = c.textAnimLoop, a.staggerUnit == nil { loopSt = TextAnimMath.loopState(a, rel: rel, size: size) }
            if st.active { animating = true }
            let totalAlpha = st.alpha * loopSt.alpha
            if useChars {
                animating = true
                spec.baseAlpha = fadeAlpha * totalAlpha
                charAnim = spec
                visible = st.visible
                if st.scale != 1 { pose.scale *= st.scale }
                if st.dx != 0 || st.dy != 0 { pose.x += st.dx / W; pose.y += st.dy / H }
                if st.shiftX != 0 || st.shiftY != 0 { pose.x += st.shiftX; pose.y += st.shiftY }
            } else {
                if st.visible != nil || st.scale != 1 || st.dx != 0 || st.dy != 0 || st.shiftX != 0 || st.shiftY != 0 {
                    visible = st.visible
                    if st.scale != 1 { pose.scale *= st.scale }
                    if st.dx != 0 || st.dy != 0 { pose.x += st.dx / W; pose.y += st.dy / H }
                    if st.shiftX != 0 || st.shiftY != 0 { pose.x += st.shiftX; pose.y += st.shiftY }
                }
                if totalAlpha != 1 {
                    // 文字全体の濃さ: 呼び出し側の濃さ(fadeAlpha)に掛ける
                    ctx.saveGState(); ctx.setAlpha(CGFloat(fadeAlpha * totalAlpha)); restoreAlpha = true
                }
            }
            // 吹き出し(任意): 文字の後ろに、キャンバス基準で描く(文字の回転には従わない)
            // 吹き出しはループのずれ・拡大にも追従させる(文字の土台なので一緒に動く)
            if c.bubble != nil { drawBubble(c, x: pose.x * W + loopSt.dx, y: pose.y * H + loopSt.dy, scale: pose.scale * loopSt.scale, W: W, H: H, ctx: ctx) }
            // 位置・拡大・回転が動く文字は、位置ごとにキャッシュしても使い回せないので直接描く
            let geometryAnimated = c.hasKeyframes && ["x", "y", "scale", "rotation"].contains { Animation.isAnimated($0, in: c) }
            // カラオケ字幕: 話している部分(先頭から)を色を変えて重ね描きする。終わったあとは全部その色。
            let hlVisible = charAnim != nil ? nil : style?.highlight.map { min(KaraokeMath.coloredCount(text: animText, highlight: $0, rel: t - c.start, duration: c.duration), visible ?? Int.max) }
            let hlStyle = Renderer.highlightPassStyle(style)
            if pose.isPlain(c) {
                let plainCacheable = !geometryAnimated && !pose.transitionMoves && !animating && (pose.opacity >= 1 || blurred)
                // ループのずれ・拡大はビットマップの鍵に入らないよう、描画全体を ctx で動かす
                let loopMoved = loopSt.dx != 0 || loopSt.dy != 0 || loopSt.scale != 1
                if loopMoved {
                    ctx.saveGState()
                    ctx.translateBy(x: CGFloat(pose.x * W + loopSt.dx), y: CGFloat(pose.y * H + loopSt.dy))
                    if loopSt.scale != 1 { ctx.scaleBy(x: CGFloat(loopSt.scale), y: CGFloat(loopSt.scale)) }
                    ctx.translateBy(x: CGFloat(-pose.x * W), y: CGFloat(-pose.y * H))
                }
                drawText(shown, x: pose.x * W, y: pose.y * H, size: size, color: c.colorOrDefault, font: c.fontOrDefault, outline: c.outlineOrDefault, ctx: ctx,
                         cacheable: plainCacheable, style: style, visible: visible, charAnim: charAnim, ruby: c.ruby, charDecor: c.charDecor, decorBody: c.text ?? "")
                if let n = hlVisible, n > 0, let hl = style?.highlight {
                    drawText(shown, x: pose.x * W, y: pose.y * H, size: size, color: hl.colorOrDefault, font: c.fontOrDefault, outline: c.outlineOrDefault, ctx: ctx,
                             cacheable: plainCacheable, style: hlStyle, visible: n, ruby: c.ruby, charDecor: c.charDecor, decorBody: c.text ?? "", decorColors: false)
                }
                if loopMoved { ctx.restoreGState() }
            } else {
                ctx.saveGState()
                // ループのずれはキャンバス軸で足す(pose の回転・反転に従わせない。字幕側と揃える)
                if loopSt.dx != 0 || loopSt.dy != 0 { ctx.translateBy(x: CGFloat(loopSt.dx), y: CGFloat(loopSt.dy)) }
                pose.concat(c, ctx: ctx, W: W, H: H)
                if loopSt.scale != 1 { ctx.scaleBy(x: CGFloat(loopSt.scale), y: CGFloat(loopSt.scale)) }
                var ox = 0.0, oy = 0.0
                if let crop = c.crop, !crop.isEmpty {
                    // 切り抜きは、描いた文字の枠(幅 = 一番長い行、高さ = 行数 × 行間)に対して
                    let box = textBlockSize(shown, size: size, font: c.fontOrDefault, style: style, ruby: c.ruby)
                    let kw = box.width * crop.keptWidth, kh = box.height * crop.keptHeight
                    ctx.clip(to: CGRect(x: -kw / 2, y: -kh / 2, width: kw, height: kh))
                    ox = -(crop.l - crop.r) / 2 * box.width
                    oy = -(crop.t - crop.b) / 2 * box.height
                }
                drawText(shown, x: ox, y: oy, size: size, color: c.colorOrDefault, font: c.fontOrDefault, outline: c.outlineOrDefault, ctx: ctx, cacheable: false, style: style, visible: visible, charAnim: charAnim, ruby: c.ruby, charDecor: c.charDecor, decorBody: c.text ?? "")
                if let n = hlVisible, n > 0, let hl = style?.highlight {
                    drawText(shown, x: ox, y: oy, size: size, color: hl.colorOrDefault, font: c.fontOrDefault, outline: c.outlineOrDefault, ctx: ctx, cacheable: false, style: hlStyle, visible: n, ruby: c.ruby, charDecor: c.charDecor, decorBody: c.text ?? "", decorColors: false)
                }
                ctx.restoreGState()
            }
        default:
            break
        }
    }

    /// 素材が見つからないクリップの札(暗い赤の角丸 + タイトル + ファイル名)。
    func drawMissingPlaceholder(_ c: Clip, pose: ClipPose, ctx: CGContext, W: Double, H: Double) {
        let name = ((c.src ?? "") as NSString).lastPathComponent
        let l = MissingMediaPlaceholder.layout(canvasWidth: W, canvasHeight: H, fileName: name, centerX: pose.x, centerY: pose.y)
        MissingMediaPlaceholder.drawCard(l, in: ctx)
        let cx = l.card.midX
        drawText(MissingMediaPlaceholder.title, x: cx, y: l.titleY, size: l.titleSize, color: MissingMediaPlaceholder.textHex,
                 font: c.fontOrDefault, outline: "#000000", ctx: ctx, cacheable: false)
        drawText(l.nameText, x: cx, y: l.nameY, size: l.nameSize, color: "#ffd0d0",
                 font: c.fontOrDefault, outline: "#000000", ctx: ctx, cacheable: false)
    }

    /// カラオケの色つけの重ね描き用の装飾。字形と字間に関わる項目だけ残し、影・箱・グラデーション・外縁は最初の描きに任せる(二重に濃くしない)。
    static func highlightPassStyle(_ s: TextStyle?) -> TextStyle? {
        guard var st = s else { return nil }
        st.shadow = nil; st.box = nil; st.gradient = nil; st.outer = nil; st.outers = nil; st.extrude = nil; st.highlight = nil
        return st
    }

    /// 等倍・整数位置でない画像の不透明度つき描画: 枠の範囲だけの透明なビットマップに不透明で描いてから、直接重ねる(CoreGraphics の不透明度つき汎用経路より速い)。
    func drawFadedViaTemp(_ ctx: CGContext, _ im: CGImage, rect r: CGRect, alpha: Double, W: Double, H: Double) -> Bool {
        let area = r.insetBy(dx: -1, dy: -1).integral.intersection(CGRect(x: 0, y: 0, width: W, height: H))
        guard !area.isNull, area.width >= 1, area.height >= 1, let tmp = Renderer.makeContext(width: Int(area.width), height: Int(area.height)) else { return false }
        tmp.translateBy(x: 0, y: CGFloat(tmp.height))
        tmp.scaleBy(x: 1, y: -1)
        tmp.translateBy(x: CGFloat(-area.minX), y: CGFloat(-area.minY))
        drawCG(tmp, im, r)
        guard let snap = tmp.makeImage() else { return false }
        return FastBlend.drawFaded(ctx, snap, rect: area, alpha: alpha)
    }

    /// 切り抜き(画素に丸める)。範囲が空になるときは nil。
    static func cropped(_ im: CGImage, _ crop: Crop) -> CGImage? {
        let w = Double(im.width), h = Double(im.height)
        let x0 = (crop.l * w).rounded(), y0 = (crop.t * h).rounded()
        let x1 = max(x0 + 1, (w - crop.r * w).rounded()), y1 = max(y0 + 1, (h - crop.b * h).rounded())
        return im.cropping(to: CGRect(x: x0, y: y0, width: min(x1, w) - x0, height: min(y1, h) - y0))
    }

    /// 文字の枠(幅 = 一番長い行の幅、高さ = 行数 × 文字の大きさ × 1.2)。
    func textBlockSize(_ text: String, size: Double, font: String, style: TextStyle? = nil, ruby: [RubySpan] = []) -> CGSize {
        // 文字制御タグがあるときは、プレーンな文と実効の寸法で測る
        if TextMarkup.mightContainTags(text) {
            let parsed = TextMarkup.parse(text, baseSize: size, baseLetterSpacing: style?.letterSpacingOrDefault ?? 0)
            if parsed.hasTags {
                let rubies = Renderer.mergedRubies(parsed, clipRuby: ruby)
                if style?.verticalOrDefault == true {
                    return VerticalText.blockSize(parsed.plain, size: size, spacing: style?.letterSpacingOrDefault ?? 0, lineHeight: Renderer.verticalEffectiveLineHeight(style, rubies: rubies))
                }
                return Renderer.styledBlockSize(parsed, rubies: rubies, baseSize: size, fontName: font, style: style)
            }
        }
        // 縦書き: 幅 = 列の数 × 列の幅(行間 × 大きさ)、高さ = 一番長い列
        if style?.verticalOrDefault == true {
            return VerticalText.blockSize(text, size: size, spacing: style?.letterSpacingOrDefault ?? 0, lineHeight: style?.lineHeightOrDefault ?? TextStyle.defaultLineHeight)
        }
        let lines = TextAnimMath.splitLines(text)
        let f = TextCache.font(name: font, size: size, bold: style?.boldOrDefault ?? true, weight: style?.weightValue)
        let sp = style?.letterSpacingOrDefault ?? 0, it = style?.italicOrDefault ?? false
        let w = lines.map { TextCache.layout(f, font: font, line: $0, spacing: sp, italic: it).width }.max() ?? 0
        let pitch = size * (style?.lineHeightOrDefault ?? TextStyle.defaultLineHeight) + (RubyText.resolve(ruby, in: text).isEmpty ? 0 : size * RubyText.pitchReserveRatio)
        return CGSize(width: w, height: Double(lines.count) * pitch)
    }

    /// 画面に置いたときの、クリップの枠の大きさ(拡大を反映、回転は含まない)。素材が読めなければ nil。プレビューの取っ手用。
    public func objectSize(of c: Clip, at t: Double) -> CGSize? {
        let W = Double(project.width), H = Double(project.height)
        let pose = ClipPose(c, at: t)
        switch c.type {
        case .compound, .scene:
            // 中身はキャンバスと同じ大きさ(枠は全体)
            let crop = c.cropOrDefault
            return CGSize(width: W * crop.keptWidth * pose.scale, height: H * crop.keptHeight * pose.scale)
        case .image, .video:
            guard let src = c.src else { return nil }
            let size: CGSize?
            if c.type == .image { size = assets.image(at: src).map { CGSize(width: $0.width, height: $0.height) } }
            else { size = assets.knownVideoSize(path: src) ?? assets.videoNaturalSize(path: src) }  // 大きさのためだけにコマをデコードしない(メインスレッドのレイアウト計算からも呼ばれる。コマ取得は固まることがあるため、取っ手・配置の計算はトラックの大きさで足りる)
            guard let s = size, s.width > 0, s.height > 0 else { return nil }
            let fit = min(W / s.width, H / s.height) * pose.scale
            let crop = c.cropOrDefault
            return CGSize(width: s.width * crop.keptWidth * fit, height: s.height * crop.keptHeight * fit)
        case .tachie:
            return tachieSize(c, at: t)
        case .shape:
            // 図形の大きさは描画(drawShape)と同じ評価: ローカル時刻の w/h(キャンバス比)。
            // 図形に scale・crop は無い(描画も ClipPose の拡大を掛けない)。
            let r = t - c.start
            let w = Animation.value(of: "w", in: c, at: r) * W
            let h = Animation.value(of: "h", in: c, at: r) * H
            guard w > 0, h > 0 else { return nil }
            return CGSize(width: w, height: h)
        case .text:
            let box = textBlockSize(c.text ?? "", size: c.fontSize ?? 80, font: c.fontOrDefault, style: c.textStyle, ruby: c.ruby)
            let crop = c.cropOrDefault
            return CGSize(width: box.width * crop.keptWidth * pose.scale, height: box.height * crop.keptHeight * pose.scale)
        default:
            return nil
        }
    }

    /// クリップの枠(回転も含めて囲む四角)。キャンバスの画素・左上原点。素材が読めなければ nil。
    func contentBounds(_ c: Clip, pose: ClipPose, t: Double) -> CGRect? {
        // スクロールする文字は、どこまで流れるか枠では決まらないので、キャンバス全体を作業範囲にする
        if c.type == .text, c.textAnim?.known?.isScroll == true { return CGRect(x: 0, y: 0, width: Double(project.width), height: Double(project.height)) }
        guard let size = objectSize(of: c, at: t) else { return nil }
        // objectSize は設定・キーの拡大で測るので、トランジションの拡大ぶんを掛ける
        let base = ClipPose(c, at: t).scale
        let k = base > 0 ? pose.scale / base : 1
        let w = size.width * k, h = size.height * k
        let a = pose.rotation * .pi / 180
        let bw = abs(w * cos(a)) + abs(h * sin(a)), bh = abs(w * sin(a)) + abs(h * cos(a))
        // 中点ストレッチで外へ伸びる分: 基準点から遠い点ほど、強さ × 距離だけ動く(縮む向きは枠の内側)。
        // 順序は「span の変形 → ストレッチ」なので、span の変形ではみ出した点(枠から O だけ外)は基準点から最大 対角 + O の距離にあり、
        // 動く量は 強さ × (対角 + O)。余白は O + 強さ × (対角 + O) 必要なので、O は下の CharDecor.overflow で足し、ここで 強さ × (対角 + O) を足す。
        let textSize = c.fontSize ?? 80
        let spanOverflow = c.type == .text ? CharDecor.overflow(c.charDecor, size: textSize, italic: c.textStyle?.italicOrDefault ?? false) : 0
        var stretchOverflow = 0.0
        if c.type == .text, let st = c.textStyle?.stretch, st.strengthOrDefault > 0 {
            // 描くのはカウンター・値表示の文字を含む表示文なので、それで枠を測る
            let b0 = textBlockSize(c.displayText(at: t, in: project), size: textSize, font: c.fontOrDefault, style: c.textStyle, ruby: c.ruby)
            stretchOverflow = st.strengthOrDefault * (Double(hypot(b0.width, b0.height)) + spanOverflow)
        }
        // 文字は縁が枠の外へ出る。アニメーションの余白は、入場・退場・ループのうち一番大きく動くものに合わせる
        var animPad = 0.0
        if c.type == .text {
            let disps = [c.textAnim, c.textAnimOut, c.textAnimLoop].compactMap { $0?.maxDisplacement }
            if !disps.isEmpty { animPad = textSize * (0.15 + (disps.max() ?? 0)) }
        }
        let pad = c.type == .text ? textSize * 0.2 + (c.textStyle?.overflow ?? 0) + ((c.textStyle?.lineOverflow(size: textSize) ?? 0) + spanOverflow + stretchOverflow) * max(1, pose.scale) + animPad : 0
        return CGRect(x: pose.x * Double(project.width) - bw / 2 - pad, y: pose.y * Double(project.height) - bh / 2 - pad, width: bw + 2 * pad, height: bh + 2 * pad)
    }

    /// エフェクトの作業範囲(キャンバスの画素・左上原点)。枠 + はみ出しの余白を、キャンバスで切る。
    /// ただし、枠がキャンバスからはみ出す辺だけ、キャンバスの外へ余白ぶん広げる。
    /// キャンバスでそのまま切ると、外にある部分が発生源になる影・縁・にじみが中へ届かないため。
    /// 余白より遠い発生源は結果に届かない(はみ出しの伝わり方は余白が上限)ので、広げる量は余白ぶんで足りる。
    /// はみ出していない辺は従来どおりキャンバスで切るので、収まっているクリップの作業範囲は従来と完全一致する
    /// (全画面の絵のぼかしで、作業範囲の端 = 絵の端になる従来の clamp-to-extent の見た目を変えない)。
    static func effectWorkRect(bounds: CGRect, margin: Double, canvas: CGRect) -> CGRect {
        let loX = bounds.minX < canvas.minX ? canvas.minX - margin : canvas.minX
        let hiX = bounds.maxX > canvas.maxX ? canvas.maxX + margin : canvas.maxX
        let loY = bounds.minY < canvas.minY ? canvas.minY - margin : canvas.minY
        let hiY = bounds.maxY > canvas.maxY ? canvas.maxY + margin : canvas.maxY
        let limit = CGRect(x: loX, y: loY, width: hiX - loX, height: hiY - loY)
        return bounds.insetBy(dx: -margin, dy: -margin).intersection(limit).integral
    }

    /// エフェクト付きのクリップ: 作業用の範囲(枠 + はみ出しの余白。キャンバスの外の発生源も含む)だけ透明なビットマップに描き、
    /// CIFilter の連なりをかけ(`EffectPipeline`)、クリップごとのぼかしがあればその後にかけて、不透明度で重ねる。
    /// 仕上がりはキャンバスへ描くときに切れるので、見える範囲の画素は従来と同じ。
    func drawEffectedClip(_ c: Clip, pose: ClipPose, effects fx: [ResolvedClipEffect], t: Double, ctx: CGContext, W: Double, H: Double) {
        // 形のマスク(クリップの `mask`)は、エフェクトとぼかしの後にかける。マスクの外は透明にして、不透明度で重ねる
        let canvas = CGRect(x: 0, y: 0, width: W, height: H)
        let resScale = (W * H / (1920.0 * 1080.0)).squareRoot()
        let blurSigma = min(300, pose.blur)
        let bounds = contentBounds(c, pose: pose, t: t) ?? canvas
        let warpMargin = c.hasActiveWarp(at: t - c.start) ? c.warpMaxDisplacement(at: t - c.start) * max(bounds.width, bounds.height) + 2 : 0
        let margin = EffectPipeline.margin(of: fx, scale: resScale) + 3 * blurSigma + warpMargin
        let work = Renderer.effectWorkRect(bounds: bounds, margin: margin, canvas: canvas)
        guard !work.isNull, work.width >= 1, work.height >= 1 else { return }
        let ww = Int(work.width), wh = Int(work.height)
        guard let off = Renderer.makeContext(width: ww, height: wh) else { return }
        off.translateBy(x: 0, y: CGFloat(wh))
        off.scaleBy(x: 1, y: -1)
        off.translateBy(x: CGFloat(-work.minX), y: CGFloat(-work.minY))
        drawClipContent(c, pose: pose, t: t, ctx: off, W: W, H: H)
        guard let snap = off.makeImage() else { return }
        // 枠を作業範囲の座標(左下原点)へ
        let localBounds = CGRect(x: bounds.minX - work.minX, y: Double(wh) - (bounds.minY - work.minY) - bounds.height, width: bounds.width, height: bounds.height)
        let rect = CGRect(x: 0, y: 0, width: ww, height: wh)
        // 顔ぼかし: 作業範囲の画像から顔の枠を求める(同じ時刻・配置は検出を再利用)。調整レイヤーには効かない
        // 追従(track)がオンの顔ぼかしがあれば、時間方向に平滑化した枠を使う(その時刻に枠が無ければ何もぼかさない)
        let builtinFx = fx.compactMap { e -> ResolvedEffect? in if case .builtin(let b) = e { return b } else { return nil } }
        let tracking = builtinFx.contains { $0.kind == .faceBlur && ($0.values["track"] ?? 0) >= 0.5 }
        var faces: [CGRect] = []
        if tracking {
            if let canvasRect = trackedFaceRect(c, t: t, W: W, H: H), work.width > 0, work.height > 0 {
                // キャンバスの画素(左上原点)→ 作業範囲の正規化(左上原点・0〜1)
                faces = [CGRect(x: (canvasRect.minX - work.minX) / work.width, y: (canvasRect.minY - work.minY) / work.height,
                                width: canvasRect.width / work.width, height: canvasRect.height / work.height)]
            }
        } else if builtinFx.contains(where: { $0.kind == .faceBlur }) {
            faces = faceRects(for: c, t: t, pose: pose, image: snap)
        }
        // メッシュ/パペット変形: クリップ自身の画素を変位場で動かしてから、エフェクトをかける。
        // 変形が無い・identity のクリップは hasActiveWarp が false で、ここには来ない(従来と完全一致)。
        var snapImg = snap
        if c.hasActiveWarp(at: t - c.start) {
            // localBounds は CI 座標(左下原点)。画像の画素(左上原点)へ直す
            let imgBounds = CGRect(x: localBounds.minX, y: Double(wh) - localBounds.maxY, width: localBounds.width, height: localBounds.height)
            // キーフレームがある変形は、その時刻の位置へ焼き込んだ複製で変位場を作る(キーが無ければ複製は自分自身)
            if let wimg = WarpRenderer.warp(snap, clip: c.warpResolved(at: t - c.start), bounds: imgBounds) { snapImg = wimg }
        }
        var ci = EffectPipeline.apply(CIImage(cgImage: snapImg), effects: fx, bounds: localBounds, scale: resScale, faces: faces, pluginProviders: pluginEffectProviders)
        if blurSigma > 0 { ci = ci.applyingGaussianBlur(sigma: blurSigma) }
        if let m = c.mask { ci = ShapeMask.apply(ci, mask: m, canvasWidth: W, canvasHeight: H, originX: work.minX, originY: work.minY) }
        if let om = c.objectMask { ci = ObjectMaskRenderer.apply(ci, objectMask: om, at: t - c.start, canvasWidth: W, canvasHeight: H, originX: work.minX, originY: work.minY, inpaintMaxSide: Renderer.inpaintMaxSide) }
        // HSL マスク: 形・オブジェクトに続けてかける(全部あれば全部かかる)。重みはエフェクト前の画素(`snapImg`)の色から作る。
        // プレビュー表示のときは切り抜かず、選択範囲の確認表示に差し替える。
        if let hm = c.hslMask {
            if hm.preview != .off {
                ci = HSLMaskRenderer.previewImage(ci, source: CIImage(cgImage: snapImg), mask: hm)
            } else {
                ci = HSLMaskRenderer.apply(ci, source: CIImage(cgImage: snapImg), mask: hm)
            }
        }
        guard let out = EffectPipeline.makeImage(ci, from: rect, context: ciCtx) else { return }
        ctx.saveGState()
        ctx.setAlpha(CGFloat(pose.opacity))
        drawCG(ctx, out, work)
        ctx.restoreGState()
    }

    /// 複合クリップの中身を、その頭からの時刻で、キャンバスと同じ大きさの透明な画像に描く。
    /// 中身は同じ `Renderer` で描く(トランジション・効果・入れ子の複合もそのまま)。循環・深すぎる入れ子・中身が無いときは nil(何も描かない)。
    func compoundFrame(_ c: Clip, t: Double) -> CGImage? {
        guard let child = compoundRenderer(c) else { return nil }
        return child.renderImage(t: t - c.start + c.offset)
    }

    /// 複合クリップの中身を描く `Renderer`(背景・人物の立ち絵は描かない。祖先の id を引き継ぐ)。描けない(循環・深すぎる・中身なし)なら nil。
    func compoundRenderer(_ c: Clip) -> Renderer? {
        guard let kids = c.tracks, !kids.isEmpty, !compoundStack.contains(c.id), compoundStack.count < CompoundEditing.maxDepth else { return nil }
        var sub = project
        sub.tracks = kids
        // 子 Renderer 用プロジェクトでは camera を落とす(共通の作法)。
        // カメラ変換は最上位の `render` の最終段で 1 回だけかけるものなので、子が camera を
        // 持ち込むと `renderImage` 経由のフレーム経路で二重にかかり、しかも子時刻
        // (t − start + offset)でキーフレームが評価されてしまう。高速経路(drawFrame 直接描画)
        // では子側のカメラがかからないため、同じ複合でも経路によって絵が変わっていた。
        // シーン等の子 Renderer を作る経路(sceneRenderer 等)も、必ずこの作法に従うこと。
        sub.camera = nil
        var child = Renderer(project: sub, assets: assets, onStabilized: onStabilized, missingMediaPlaceholder: missingMediaPlaceholder, backend: backend, pluginEffectProviders: pluginEffectProviders, previewFrameFallback: previewFrameFallback)
        child.compoundStack = compoundStack + [c.id]
        child.drawsBackground = false
        child.drawsPortraits = false
        return child
    }

    /// 入れ子クリップ(複合・シーン)の中身を描く `Renderer`。種類で解決先が違うだけで、扱いは同じ。
    func nestedRenderer(_ c: Clip) -> Renderer? {
        c.type == .scene ? sceneRenderer(c) : compoundRenderer(c)
    }

    /// シーンクリップの中身を、その頭からの時刻で、キャンバスと同じ大きさの透明な画像に描く(複合クリップと同じ経路)。
    /// シーン内時刻 = クリップの頭からの時刻 + `offset`(窓の頭)。窓の外(シーン尺を超えた分)は、子側のクリップが
    /// その時刻に存在しないので自然に切り取られる。参照先が無い・循環・深すぎる・中身が無いときは nil(何も描かない)。
    func sceneFrame(_ c: Clip, t: Double) -> CGImage? {
        guard let child = sceneRenderer(c) else { return nil }
        return child.renderImage(t: t - c.start + c.offset)
    }

    /// シーンクリップの参照先を描く `Renderer`(背景・人物の立ち絵は描かない。祖先スタックは複合と共有し、
    /// シーンは "scene:<id>" の印で積むので、シーン→複合→同じシーンのような混在した循環も止まる)。
    func sceneRenderer(_ c: Clip) -> Renderer? {
        guard let sid = c.sceneId, let scene = project.scene(withId: sid), !scene.tracks.isEmpty else { return nil }
        let key = "scene:\(sid)"
        guard !compoundStack.contains(key), compoundStack.count < SceneEditing.maxDepth else { return nil }
        var sub = project
        sub.tracks = scene.tracks
        // 子 Renderer 用プロジェクトでは camera を落とす(compoundRenderer と共通の作法)。
        // カメラ変換は最上位の `render` の最終段で 1 回だけかけるものなので、子が camera を
        // 持ち込むと `renderImage` 経由のフレーム経路(sceneFrame)で二重にかかり、しかも子時刻
        // (t − start + offset)でキーフレームが評価されてしまう。高速経路(drawFrame 直接描画)
        // では子側のカメラがかからないため、同じシーンでも経路によって絵が変わっていた。
        sub.camera = nil
        var child = Renderer(project: sub, assets: assets, onStabilized: onStabilized, missingMediaPlaceholder: missingMediaPlaceholder, backend: backend, pluginEffectProviders: pluginEffectProviders, previewFrameFallback: previewFrameFallback)
        child.compoundStack = compoundStack + [key]
        child.drawsBackground = false
        child.drawsPortraits = false
        return child
    }

    /// ローリングシャッター補正(映像のみ。前のコマからの動きを Vision で測る)→ レンズ歪み補正の順にかける。
    /// どちらも効かない設定・測れない動き(最初のコマなど)は元のコマのまま。
    func geometryCorrected(_ c: Clip, raw: CGImage, at t: Double) -> CGImage {
        var im = raw
        if c.type == .video, let rs = c.rollingShutter, rs.isActive, let src = c.src {
            let dt = 1 / max(project.fps, 1)
            let rel = t - c.start
            if rel - dt >= 0 {
                let key = "rs|\(c.id)|\(src)|\(Int((t * project.fps).rounded()))|\(c.offset)|\(String(describing: c.speed))|\(c.effectiveReverse)|\(raw.width)x\(raw.height)"
                let motion = FrameMotionCache.shared.motion(key: key) {
                    guard let prev = videoFrame(c, src: src, at: t - dt),
                          let d = VisionMotionEstimator().displacement(from: prev, to: raw) else { return nil }
                    return (Double(d.dx), Double(d.dy))
                }
                if let m = motion, let out = FrameGeometry.correctRollingShutter(im, correction: rs, motion: m) { im = out }
            }
        }
        if let lens = c.lensCorrection, lens.isActive, let out = FrameGeometry.correctLens(im, lens: lens) { im = out }
        return im
    }

    /// 手ぶれ補正: 解析結果(キャッシュ)の時刻の補正量で、コマを動かして拡大する。解析できなければ元のコマ。
    /// 解析は素材の全体を一度に読む(初回だけ時間がかかる。以後はキャッシュ)。
    func stabilized(_ c: Clip, src: String, frame: CGImage, t: Double) -> CGImage {
        let key = c.stabilizeCacheKey(src: src)
        let build = { () -> Stabilization? in
            Stabilizer.analyze(duration: c.duration, strength: c.stabilizeStrength,
                               frame: { r in self.videoFrame(c, src: src, at: c.start + r) },
                               estimator: VisionMotionEstimator(), rotationZoom: c.stabilizeRollOn)
        }
        let st: Stabilization?
        if let onStabilized {
            st = StabilizationCache.shared.lazyValue(key: key, build: build, onReady: onStabilized)
        } else {
            st = StabilizationCache.shared.value(key: key, build: build)
        }
        guard let s = st else { return frame }
        let k = s.similarityCorrection(atClipTime: t - c.start)
        return Stabilizer.warp(frame, dx: k.dx, dy: k.dy, zoom: s.zoom, angle: k.angle, scale: k.scale) ?? frame
    }

    /// 素材ファイルの版(差し替えの検出用)。読めなければ空文字。
    private func sourceStamp(_ path: String?) -> String {
        guard let path, let a = try? FileManager.default.attributesOfItem(atPath: path),
              let m = a[.modificationDate] as? Date else { return "" }
        let size = (a[.size] as? NSNumber)?.int64Value ?? -1
        return "\(Int(m.timeIntervalSince1970 * 1000)):\(size)"
    }

    /// 顔の検出枠(0〜1・左上原点)。鍵は クリップ・時刻(ms)・配置・素材・画像の大きさ。配置や素材が変われば別の鍵になる。
    func faceRects(for c: Clip, t: Double, pose: ClipPose, image: CGImage) -> [CGRect] {
        // offset・速度・逆再生・反転・切り抜きが変わると、同じ時刻でも映るコマが変わる。鍵に含めないと古い検出枠が残る
        // クリップの開始位置・速度ランプ・フリーズ・フレームブレンド・手ぶれ補正・fps・素材の版も同じ理由で含める(全体精査 領域10 B3)
        let key = "\(c.id)|\(c.src ?? "")|\(Int((t * 1000).rounded()))|\(pose)|\(image.width)x\(image.height)|\(c.offset)|\(String(describing: c.speed))|\(c.effectiveReverse)|\(c.flipHOrDefault)|\(c.flipVOrDefault)|\(String(describing: c.crop))|\(c.start)|\(String(describing: c.rampPoints))|\(String(describing: c.freeze))|\(c.frameBlendOn)|\(c.stabilizeStrength)|\(project.fps)|\(sourceStamp(c.src))"
        return FaceDetectionCache.shared.rects(key: key, image: image)
    }

    /// 顔の追従: クリップの中の一定間隔(`FaceTrack.interval`)で顔を検出し(結果はキャッシュ)、いまの時刻の枠を返す。
    /// 枠はキャンバスの画素・左上原点。検出が途切れていれば nil。検出の間隔ごとに、その時刻の全画面の絵を 1 枚ずつ描く(初回だけ重い)。
    func trackedFaceRect(_ c: Clip, t: Double, W: Double, H: Double) -> CGRect? {
        let rel = t - c.start
        let dets: [(time: Double, faces: [CGRect])] = FaceTrack.sampleTimes(duration: c.duration).map { s in
            let at = c.start + s
            let pose = ClipPose(c, at: at)
            let key = "track|\(c.id)|\(c.src ?? "")|\(Int((s * 1000).rounded()))|\(pose)|\(Int(W))x\(Int(H))|\(c.offset)|\(String(describing: c.speed))|\(c.effectiveReverse)|\(c.flipHOrDefault)|\(c.flipVOrDefault)|\(String(describing: c.crop))|\(String(describing: c.rampPoints))|\(String(describing: c.freeze))|\(c.frameBlendOn)|\(c.stabilizeStrength)|\(project.fps)|\(sourceStamp(c.src))"
            let normalized = FaceDetectionCache.shared.rects(key: key) { () -> CGImage? in
                guard let ctx = Renderer.makeContext(width: Int(W), height: Int(H)) else { return nil }
                ctx.translateBy(x: 0, y: CGFloat(H))
                ctx.scaleBy(x: 1, y: -1)
                drawClipContent(c, pose: pose, t: at, ctx: ctx, W: W, H: H)
                return ctx.makeImage()
            }
            // 検出は正規化(0〜1・左上原点)なので、キャンバスの画素に直す
            return (s, normalized.map { CGRect(x: $0.minX * W, y: $0.minY * H, width: $0.width * W, height: $0.height * H) })
        }
        let track = FaceTrack.build(detections: dets)
        return FaceTrack.rect(at: rel, in: track)
    }

    /// 調整レイヤー: いまキャンバスに描いてある全部(背景と、それより前のレイヤー・クリップ)の合成結果に、
    /// クリップのエフェクトを一度かける。不透明度は元の絵との混ぜ具合(0 で何もしない)。プレビューと書き出しで同じ道。
    func applyAdjustment(_ c: Clip, t: Double, ctx: CGContext, W: Double, H: Double) {
        let fx = resolvedEffects(c, atClipTime: t - c.start)
        guard !fx.isEmpty else { return }
        let opacity = ClipPose(c, at: t).opacity
        guard opacity > 0, let snap = ctx.makeImage() else { return }
        let canvas = CGRect(x: 0, y: 0, width: W, height: H)
        let resScale = (W * H / (1920.0 * 1080.0)).squareRoot()
        let ci = EffectPipeline.apply(CIImage(cgImage: snap), effects: fx, bounds: canvas, scale: resScale, pluginProviders: pluginEffectProviders)
        guard let out = EffectPipeline.makeImage(ci, from: canvas, context: ciCtx) else { return }
        ctx.saveGState()
        // スナップショットは画面の画素そのもの。カメラ変換が掛かったまま描き戻すと、変換が二重に掛かるので逆変換で打ち消す
        if let cam = project.camera, !cam.state(at: t).isIdentity {
            ctx.concatenate(CameraMath.transform(state: cam.state(at: t), width: W, height: H).inverted())
        }
        ctx.setAlpha(CGFloat(opacity))
        drawCG(ctx, out, canvas)
        ctx.restoreGState()
    }

    /// クリップごとのぼかし: 透明なビットマップに描いてぼかし、不透明度をかけて合成する。
    func drawBlurredClip(_ c: Clip, pose: ClipPose, t: Double, ctx: CGContext, W: Double, H: Double) {
        let sigma = min(300, pose.blur)
        guard let off = Renderer.makeContext(width: Int(W), height: Int(H)) else { return }
        off.translateBy(x: 0, y: CGFloat(off.height))
        off.scaleBy(x: 1, y: -1)
        drawClipContent(c, pose: pose, t: t, ctx: off, W: W, H: H)
        guard let snap = off.makeImage() else { return }
        // 範囲を σ の3倍ぶん広げて、縁が自然に薄れるようにする(透明部分は透明のまま)
        let ci = CIImage(cgImage: snap)
        let blurred = ci.applyingGaussianBlur(sigma: sigma)
        let rect = CGRect(x: 0, y: 0, width: W, height: H)
        guard let out = ciCtx.createCGImage(blurred, from: rect, format: .BGRA8, colorSpace: sRGB) else { return }
        ctx.saveGState()
        ctx.setAlpha(CGFloat(pose.opacity))
        drawCG(ctx, out, rect)
        ctx.restoreGState()
    }

    /// ぼかし範囲: ここまでに描いたキャンバスを、四角/楕円の内側だけぼかして描き直す。
    func drawBlurRegion(_ c: Clip, t: Double, ctx: CGContext, W: Double, H: Double) {
        let r = t - c.start
        let bw = Animation.value(of: "w", in: c, at: r) * W, bh = Animation.value(of: "h", in: c, at: r) * H
        let bx = Animation.value(of: "x", in: c, at: r) * W, by = Animation.value(of: "y", in: c, at: r) * H
        let sigma = max(0, Animation.value(of: "strength", in: c, at: r))
        let mosaic = c.blurModeOrDefault == "mosaic"
        let bokeh = c.blurModeOrDefault == "bokeh"
        let shapeRect = CGRect(x: bx - bw / 2, y: by - bh / 2, width: bw, height: bh)
        let canvas = CGRect(x: 0, y: 0, width: W, height: H)
        // 画素に揃えた取得範囲(キャンバス内)
        let area = shapeRect.integral.intersection(canvas)
        // モザイクは強さ(σ)を使わず、ブロックの大きさ(mosaicSize・1080p 基準)で決まる
        guard mosaic || sigma > 0, !area.isNull, area.width >= 1, area.height >= 1,
              let snap = ctx.makeImage() else { return }
        // CoreImage は左下原点
        let ciRect = CGRect(x: area.minX, y: H - area.maxY, width: area.width, height: area.height)
        let blurred: CIImage
        if mosaic {
            let resScale = (W * H / (1920.0 * 1080.0)).squareRoot()
            let block = max(2, c.mosaicSizeOrDefault * resScale)
            blurred = CIImage(cgImage: snap).applyingFilter("CIPixellate", parameters: [
                "inputCenter": CIVector(x: 0, y: 0), "inputScale": block,
            ])
        } else if bokeh {
            // 絞りぼかし: 強さ(σ 相当)から、同じ見えかたの円盤の半径(R ≈ 2σ)を決め、選んだ形でぼかす
            blurred = Bokeh.apply(CIImage(cgImage: snap), radius: 2 * sigma, shape: c.bokehShapeOrDefault, highlight: Bokeh.regionHighlight)
        } else {
            blurred = CIImage(cgImage: snap).clampedToExtent().applyingGaussianBlur(sigma: sigma)
        }
        guard let out = ciCtx.createCGImage(blurred, from: ciRect, format: .BGRA8, colorSpace: sRGB) else { return }
        ctx.saveGState()
        if c.shapeOrDefault == "ellipse" { ctx.addEllipse(in: shapeRect) } else { ctx.addRect(shapeRect) }
        ctx.clip()
        drawCG(ctx, out, area)
        ctx.restoreGState()
    }

    // MARK: 文字

    /// renderer.js drawText と同じ: 中央寄せ・複数行(行間 size*1.2)・縁(0.22)→白(0.1)→塗り。
    /// cacheable(不透明度 1)のときは、行ごとにビットマップへ一度だけ描いて、以後はそれを貼る(書き出しの高速化)。
    /// ビットマップには小数部の位置も含めて描くので、直接描いたときと同じ見た目になる。
    /// `style`(影・箱・グラデーション・字間・行間・揃え・太字・斜体)が無ければ従来と同じ描き方。
    /// `visible` は見せる文字数(改行を除く。タイプライター)。位置は全文字ぶんで決めるので、文字が増えても動かない。
    /// 吹き出し(B-2): 文字の枠に余白を足した大きさで、形・塗り・縁・尾を描く(文字の後ろ)。縁は外側の半分が見えるように、2 倍の太さで塗ってから塗りで上書きする。
    func drawBubble(_ c: Clip, x: Double, y: Double, scale: Double, W: Double, H: Double, ctx: CGContext) {
        guard let b = c.bubble?.normalized, let fill = parseHexColor(b.fill), let stroke = parseHexColor(b.stroke) else { return }
        let size = c.fontSize ?? 80
        let block = textBlockSize(ExpressionTag.body(c.text ?? ""), size: size, font: c.fontOrDefault, style: c.textStyle)
        let s = max(0, scale)
        let w = block.width + size * 1.4 * s, h = block.height + size * 0.9 * s
        guard w > 0, h > 0 else { return }
        let target = b.tail ? BubbleTarget.point(b, characters: project.characters, width: W, height: H) : nil
        let path = BubbleGeometry.path(shape: b.shape, center: CGPoint(x: x, y: y), size: CGSize(width: w, height: h), tail: target)
        ctx.saveGState()
        if b.strokeWidth > 0 {
            ctx.addPath(path)
            ctx.setStrokeColor(stroke)
            ctx.setLineWidth(CGFloat(b.strokeWidth * 2))
            ctx.setLineJoin(.round)
            ctx.strokePath()
        }
        ctx.addPath(path)
        ctx.setFillColor(fill)
        ctx.fillPath()
        ctx.restoreGState()
    }

    /// ルビ(読み)を親文字の上へ重ねる。通常の行描画と、文字装飾の経路で共用。読みの位置は行の配置(変形前)に従う。
    func drawRubyOverlay(_ resolvedRuby: [RubyText.Resolved], lines: [String], visible: Int?, x: Double, y: Double, pitch: Double, f: TextFont,
                         full: [(path: CGPath, width: Double)], blockW: Double, align: TextStyle.Align, font: String, size: Double,
                         fill: CGColor, outline: CGColor, ctx: CGContext, cacheable: Bool, style: TextStyle?) {
        guard !resolvedRuby.isEmpty else { return }
        var rem = visible
        var lineStart = 0
        for (i, ln) in lines.enumerated() {
            let n = ln.count
            var shownCount = n
            if let r = rem { shownCount = min(n, r); rem = max(0, r - n) }
            let segs = resolvedRuby.filter { $0.start >= lineStart && $0.end <= lineStart + n && $0.start - lineStart < shownCount }
                .map { (start: $0.start - lineStart, end: $0.end - lineStart, reading: $0.reading) }
            if !segs.isEmpty {
                let yy = y + (Double(i) - Double(lines.count - 1) / 2) * pitch
                let baseline = yy + (f.ascent - f.descent) / 2
                let ox: Double
                switch align {
                case .center: ox = x - full[i].width / 2
                case .left: ox = x - blockW / 2
                case .right: ox = x + blockW / 2 - full[i].width
                }
                drawRubyReadings(segs, line: ln, fontName: font, size: size, lineLeftX: ox, baseline: baseline,
                                 fill: fill, outline: outline, ctx: ctx, cacheable: cacheable, style: style)
            }
            lineStart += n + 1
        }
    }

    func drawText(_ text: String, x: Double, y: Double, size: Double, color: String, font: String, outline: String, ctx: CGContext, cacheable: Bool = true,
                  style: TextStyle? = nil, visible: Int? = nil, charAnim: CharAnimSpec? = nil, ruby: [RubySpan] = [], charDecor: [CharStyleSpan] = [], decorBody: String? = nil, decorColors: Bool = true) {
        // `decorBody`: span の位置決めに使う本文(カウンター・値表示の文字を含まない `c.text`)。nil なら `text` 全体。
        // `decorColors` が false(カラオケの重ね描き)のときの `ruby` は、装飾経路の行間(ルビぶん)を本流と合わせるためだけに使う(読みは描かない)。
        guard size > 0 else { return }
        // 文字制御タグ(装飾タグ)があるときだけ、タグ用の経路で描く。タグが無い文は従来どおり。
        if TextMarkup.mightContainTags(text) {
            let parsed = TextMarkup.parse(text, baseSize: size, baseLetterSpacing: style?.letterSpacingOrDefault ?? 0)
            if parsed.hasTags {
                let rubies = Renderer.mergedRubies(parsed, clipRuby: ruby)
                if (style?.verticalOrDefault ?? false) || charAnim != nil {
                    drawTextChars(parsed.plain, x: x, y: y, size: size, color: color, font: font, outline: outline, ctx: ctx, cacheable: cacheable, style: style, visible: visible, charAnim: charAnim, markupRubies: rubies)
                    return
                }
                drawStyledText(parsed, rubies: rubies, x: x, y: y, size: size, color: color, font: font, outline: outline, ctx: ctx, style: style, visible: visible)
                return
            }
        }
        // 縦書き・1 文字ずつの動きは、文字ごとに配置して描く(別の道)
        if (style?.verticalOrDefault ?? false) || charAnim != nil {
            drawTextChars(text, x: x, y: y, size: size, color: color, font: font, outline: outline, ctx: ctx, cacheable: cacheable, style: style, visible: visible, charAnim: charAnim)
            return
        }
        // 文字ごとの装飾スパン(色・回転・拡大・傾け)が付いているときは、文字ごとに描く別の道(第2弾)。
        // タグ付き・縦書き・文字アニメのときは上ですでに振り分け済みで、ここには来ない。
        // `decorColors` が false のときは色を外す(カラオケの重ね描きを、回転した文字と同じ位置へ、カラオケの色で描く)。
        if !charDecor.isEmpty {
            var resolved = CharDecor.resolve(charDecor, in: decorBody ?? text)
            if !decorColors { resolved = CharDecor.withoutColors(resolved) }
            if !resolved.isEmpty {
                drawTextDecor(text, x: x, y: y, size: size, color: color, font: font, outline: outline, ctx: ctx, cacheable: cacheable,
                              style: style, visible: visible, resolved: resolved, ruby: ruby, drawRuby: decorColors)
                return
            }
        }
        let ruby = decorColors ? ruby : [] // 重ね描きの通常経路は、従来どおりルビを渡さない
        let lines = TextAnimMath.splitLines(text)
        let fillC = parseHexColor(color) ?? parseHexColor("#ffffff")!
        let outC = parseHexColor(outline) ?? parseHexColor("#000000")!
        let f = TextCache.font(name: font, size: size, bold: style?.boldOrDefault ?? true, weight: style?.weightValue)
        let spacing = style?.letterSpacingOrDefault ?? 0, italic = style?.italicOrDefault ?? false
        // ルビがあるときは、読みを置く余白ぶん行間を広げる(縦書き・文字ごとの動きの経路ではルビを出さない)
        let resolvedRuby = RubyText.resolve(ruby, in: text)
        let pitch = size * (style?.lineHeightOrDefault ?? TextStyle.defaultLineHeight) + (resolvedRuby.isEmpty ? 0 : size * RubyText.pitchReserveRatio)
        let full = lines.map { TextCache.layout(f, font: font, line: $0, spacing: spacing, italic: italic) }
        let blockW = full.map(\.width).max() ?? 0
        let align = style?.alignOrDefault ?? .center
        Renderer.drawTextBackground(style, x: x, y: y, widths: full.map(\.width), blockW: blockW, pitch: pitch, align: align, ctx: ctx)
        // ストレッチの基準は見えている文字数に関わらず、全文のブロック全体の枠で決める(文字送りで動かない)
        var stretchFrame: (anchor: CGPoint, radius: Double)?
        if let st = style?.stretch, st.strengthOrDefault != 0 {
            stretchFrame = TextDeform.blockStretchFrame(lines: lines.indices.map { i in
                let base = y + (Double(i) - Double(lines.count - 1) / 2) * pitch + (f.ascent - f.descent) / 2
                let w = full[i].width
                let lx: Double
                switch align {
                case .center: lx = x - w / 2
                case .left: lx = x - blockW / 2
                case .right: lx = x + blockW / 2 - w
                }
                return (full[i].path, lx, base)
            }, anchorX: st.anchorX, anchorY: st.anchorY)
        }
        let lineStyled = style?.affectsLine ?? false
        var remaining = visible
        for (i, ln) in lines.enumerated() {
            var shown = ln
            if let rem = remaining {
                let n = ln.count
                if rem >= n { remaining = rem - n } else { shown = String(ln.prefix(rem)); remaining = 0 }
            }
            let yy = y + (Double(i) - Double(lines.count - 1) / 2) * pitch
            let line = shown == ln ? full[i] : TextCache.layout(f, font: font, line: shown, spacing: spacing, italic: italic)
            // textBaseline = middle: 基準線は (ascent - descent) / 2 だけ下
            let baseline = yy + (f.ascent - f.descent) / 2
            let ox: Double
            switch align {
            case .center: ox = x - full[i].width / 2
            case .left: ox = x - blockW / 2
            case .right: ox = x + blockW / 2 - full[i].width
            }
            // 中点ストレッチ(第2弾): 行の輪郭そのものを変形する。基準点・距離はブロック全体の枠から決める(`stretchFrame`)。幅(配置)は変えない。
            let lineD: (path: CGPath, width: Double)
            let stretchKey: String
            if let st = style?.stretch, st.strengthOrDefault != 0, !line.path.isEmpty, let fr = stretchFrame {
                let la = TextDeform.localAnchor(fr.anchor, ox: ox, baseline: baseline)
                lineD = (TextDeform.stretch(line.path, anchor: la, strength: st.strengthOrDefault, radius: fr.radius), line.width)
                stretchKey = "|S\(la.x),\(la.y),\(fr.radius)"
            } else { lineD = line; stretchKey = "" }
            // 輪郭に含まれない絵文字(カラー字形)を、本来の位置へ CoreText で描く(混在行では輪郭だけだと絵文字が抜ける)
            let drawEmojiRuns: () -> Void = {
                guard shown.unicodeScalars.contains(where: { $0.properties.isEmojiPresentation }) else { return }
                var prefix = ""
                for ch in shown {
                    if ch.unicodeScalars.contains(where: { $0.properties.isEmojiPresentation }) {
                        let w = prefix.isEmpty ? 0 : TextCache.layout(f, font: font, line: prefix, spacing: spacing, italic: italic).width
                        Renderer.drawColorGlyphs(String(ch), f: f, spacing: spacing, italic: italic, x: ox + w, baseline: baseline, ctx: ctx)
                    }
                    prefix.append(ch)
                }
            }
            if lineStyled, let st = style {
                if lineD.path.isEmpty {
                    // 絵文字だけの行は輪郭が無い。装飾は付かないが、絵文字そのものは描く
                    if shown.unicodeScalars.contains(where: { $0.properties.isEmojiPresentation }) {
                        Renderer.drawColorGlyphs(shown, f: f, spacing: spacing, italic: italic, x: ox, baseline: baseline, ctx: ctx)
                    }
                    continue
                }
                let ix = floor(ox), iy = floor(baseline)
                let fx = ox - ix, fy = baseline - iy
                let k = cacheable ? 1.0 : min(4, max(1, Double(hypot(ctx.ctm.a, ctx.ctm.b))))
                let build = { Renderer.rasterizeLine(lineD, f, size: size, fill: fillC, outline: outC, fx: fx, fy: fy, style: st, k: k) }
                let key = "\(font)|\(size)|\(shown)|\(color)|\(outline)|\(fx)|\(fy)|\(st.lineKey)\(stretchKey)"
                if let bm = cacheable ? TextCache.bitmap(key: key, build: build) : build() {
                    drawCG(ctx, bm.image, CGRect(x: ix + bm.x, y: iy + bm.y, width: Double(bm.image.width) / bm.k, height: Double(bm.image.height) / bm.k))
                }
                drawEmojiRuns()
                continue
            }
            if cacheable, !lineD.path.isEmpty {
                let ix = floor(ox), iy = floor(baseline)
                let fx = ox - ix, fy = baseline - iy
                let key = "\(font)|\(size)|\(shown)|\(color)|\(outline)|\(fx)|\(fy)"
                if let bm = TextCache.bitmap(key: key, build: { Renderer.rasterizeLine(lineD, f, size: size, fill: fillC, outline: outC, fx: fx, fy: fy) }) {
                    drawCG(ctx, bm.image, CGRect(x: ix + bm.x, y: iy + bm.y, width: Double(bm.image.width), height: Double(bm.image.height)))
                    drawEmojiRuns()
                    continue
                }
            }
            // 絵文字は輪郭が取れない(カラー字形)ので、CoreText で字形どおりに描く
            if line.path.isEmpty, shown.unicodeScalars.contains(where: { $0.properties.isEmojiPresentation }) {
                Renderer.drawColorGlyphs(shown, f: f, spacing: spacing, italic: italic, x: ox, baseline: baseline, ctx: ctx)
                continue
            }
            ctx.saveGState()
            ctx.translateBy(x: CGFloat(ox), y: CGFloat(baseline))
            Renderer.paintLine(lineD, f, size: size, fill: fillC, outline: outC, ctx: ctx, style: style)
            ctx.restoreGState()
            drawEmojiRuns()
        }
        // ルビ: 行を全部描いたあとに、読みを親文字の上へ重ねる(見えている範囲の分だけ)
        drawRubyOverlay(resolvedRuby, lines: lines, visible: visible, x: x, y: y, pitch: pitch, f: f, full: full, blockW: blockW, align: align,
                        font: font, size: size, fill: fillC, outline: outC, ctx: ctx, cacheable: cacheable, style: style)
    }

    /// 文字の後ろの箱(中心 (x, y)、文字の枠 blockW × blockH に余白を足した大きさ)。
    static func drawTextBox(_ box: TextStyle.Box?, x: Double, y: Double, blockW: Double, blockH: Double, ctx: CGContext) {
        guard let b = box, let bc = parseHexColor(b.color), b.opacity > 0 else { return }
        let bw = blockW + 2 * b.paddingX, bh = blockH + 2 * b.paddingY
        let r = min(b.cornerRadius, bw / 2, bh / 2)
        let rect = CGRect(x: x - bw / 2, y: y - bh / 2, width: bw, height: bh)
        ctx.saveGState()
        ctx.setFillColor(bc.copy(alpha: CGFloat(b.opacity)) ?? bc)
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil))
        ctx.fillPath()
        ctx.restoreGState()
    }

    /// 文字の後ろの箱(従来のブロック全体 1 枚か、行ごとの帯)。`widths` は各行の文字幅(タイプライター中も全文の幅で、帯が伸び縮みしない)。
    /// 呼び出し元(デバッグビルドでスタックの深い描画)のフレームを増やさないよう、別関数にしている。
    @inline(never)
    static func drawTextBackground(_ style: TextStyle?, x: Double, y: Double, widths: [Double], blockW: Double, pitch: Double, align: TextStyle.Align, ctx: CGContext) {
        guard let box = style?.box else { return }
        guard box.perLineOrDefault else {
            drawTextBox(box, x: x, y: y, blockW: blockW, blockH: Double(widths.count) * pitch, ctx: ctx)
            return
        }
        var rects: [CGRect] = []
        for (i, w) in widths.enumerated() where w > 0 {
            let left: Double
            switch align {
            case .center: left = x - w / 2
            case .left: left = x - blockW / 2
            case .right: left = x + blockW / 2 - w
            }
            rects.append(CGRect(x: left, y: y + (Double(i) - Double(widths.count - 1) / 2) * pitch - pitch / 2, width: w, height: pitch))
        }
        drawLineBands(box, rects, ctx: ctx)
    }

    /// 行ごとの帯。`rects` は各行の文字の枠(幅 = 文字幅、高さ = 行の送り)で、余白を足した帯を、1 つの形にまとめて 1 回で塗る
    /// (行どうしの帯が重なっても、濃さが二重にならない)。
    static func drawLineBands(_ box: TextStyle.Box?, _ rects: [CGRect], ctx: CGContext) {
        guard let b = box, let bc = parseHexColor(b.color), b.opacity > 0, !rects.isEmpty else { return }
        let path = CGMutablePath()
        for r in rects {
            let band = r.insetBy(dx: -b.paddingX, dy: -b.paddingY)
            let cr = min(b.cornerRadius, band.width / 2, band.height / 2)
            path.addPath(CGPath(roundedRect: band, cornerWidth: cr, cornerHeight: cr, transform: nil))
        }
        ctx.saveGState()
        ctx.setFillColor(bc.copy(alpha: CGFloat(b.opacity)) ?? bc)
        ctx.addPath(path)
        ctx.fillPath()
        ctx.restoreGState()
    }

    /// 字形の輪郭が無い文字(絵文字)を、CoreText で直接描く。ctx は y 下向きなので、文字の行列を上下反転して合わせる。
    static func drawColorGlyphs(_ text: String, f: TextFont, spacing: Double, italic: Bool, x: Double, baseline: Double, ctx: CGContext) {
        let attr = NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): f.ct,
                                                                 NSAttributedString.Key(kCTKernAttributeName as String): spacing])
        let line = CTLineCreateWithAttributedString(attr)
        ctx.saveGState()
        ctx.translateBy(x: CGFloat(x), y: CGFloat(baseline))
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = .zero
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    /// 縁取りまわりのストローク(押し出し → 外縁の帯 → 縁取り → 内側の白線)。`paintLine` の中で、ctx は y 上向き(グリフの座標)。
    /// 呼び出し元のフレームを増やさないよう、別関数にしている(デバッグビルドでスタックの深い描画に備える)。
    @inline(never)
    static func strokeOutlines(_ path: CGPath, size: Double, extra: Double, outline: CGColor, white: CGColor, ctx: CGContext, style: TextStyle?) {
        // 装飾文字 第2弾: 文字ごとの描画(RendererTextDecor)からも使うため internal にしている
        // 縁取りの太さ(大きさに対する線の全幅。既定 0.22)と、その外の帯(多重縁取り。内側から並ぶ)
        let ow = style?.outlineWidthOrDefault ?? TextStyle.defaultOutlineWidth
        // 帯 i の外側の端までの累積(線は輪郭の中央に乗るので、線幅 = 内側の線幅 + 2 × 累積の帯の太さ)
        var rings: [(acc: Double, color: CGColor)] = []
        var acc = 0.0
        for b in style?.bands ?? [] {
            acc += b.widthOrDefault
            if b.widthOrDefault > 0, let bc = parseHexColor(b.color) { rings.append((acc, bc)) }
        }
        // 押し出し(任意): 全体の外形(縁取り + 帯)を、向きへ少しずつずらして奥から重ねる。縁取りは付けず、押し出しの色だけ。
        // ずらしの刻みは 0.75 以下(どの線幅でも隙間の縞が出ない)。影の透明レイヤーの内側なので、押し出しも影の形に含まれる。
        if let ex = style?.extrude, ex.lengthOrDefault > 0, let ec = parseHexColor(ex.color) {
            let len = ex.lengthOrDefault * size
            let steps = min(1024, max(1, Int((len / 0.75).rounded(.up))))
            let a = ex.angle * .pi / 180
            let dx = cos(a) * len, dy = -sin(a) * len  // グリフの座標は y 上向きなので、画面の向きの sin を反転する
            ctx.setFillColor(ec); ctx.setStrokeColor(ec)
            ctx.setLineWidth(CGFloat(size * (ow + 2 * acc) + extra))
            for i in stride(from: steps, through: 1, by: -1) {
                let f = Double(i) / Double(steps)
                ctx.saveGState()
                ctx.translateBy(x: CGFloat(dx * f), y: CGFloat(dy * f))
                ctx.addPath(path)
                ctx.drawPath(using: .fillStroke)
                ctx.restoreGState()
            }
        }
        for r in rings.reversed() {
            ctx.addPath(path)
            ctx.setLineWidth(CGFloat(size * (ow + 2 * r.acc) + extra)); ctx.setStrokeColor(r.color); ctx.strokePath()
        }
        ctx.addPath(path)
        ctx.setLineWidth(CGFloat(size * ow + extra)); ctx.setStrokeColor(outline); ctx.strokePath()
        // 内側の白線: 既定(縁取り 0.22)では 0.1。縁取りがそれより細いときは、縁取りが隠れないよう比例して細くする
        ctx.addPath(path)
        ctx.setLineWidth(CGFloat(size * (ow >= TextStyle.defaultOutlineWidth ? 0.1 : ow * 0.1 / TextStyle.defaultOutlineWidth) + extra)); ctx.setStrokeColor(white); ctx.strokePath()
    }

    /// 原点(基準線の左端)に移動済みの ctx(左上原点)へ 1 行を描く。
    /// `style` があれば、影(縁・白・塗りをまとめた形の影)とグラデーションの塗りを足す。
    static func paintLine(_ line: (path: CGPath, width: Double), _ f: TextFont, size: Double, fill: CGColor, outline: CGColor, ctx: CGContext, style: TextStyle? = nil) {
        let white = parseHexColor("#ffffff")!
        ctx.saveGState()
        ctx.scaleBy(x: 1, y: -1)  // グリフは y 上向きなので戻す
        ctx.setLineJoin(.round)
        var layer = false
        if let sh = style?.shadow, sh.opacity > 0, let sc = parseHexColor(sh.color) {
            // 影の向き: 呼び出し側の ctx は y 下向きに直してあるので、画面で「下」= ctx の +y。setShadow はビットマップ素の向き(y 上向き)なので反転する。
            ctx.setShadow(offset: CGSize(width: sh.dx, height: -sh.dy), blur: CGFloat(sh.blur), color: sc.copy(alpha: CGFloat(sh.opacity)))
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            layer = true
        }
        // 疑似ボールドは輪郭を太らせる(各パスの線幅に extra を足す)
        let extra = f.syntheticBoldExtra
        strokeOutlines(line.path, size: size, extra: extra, outline: outline, white: white, ctx: ctx, style: style)
        if let g = style?.gradient, let c1 = parseHexColor(g.color1), let c2 = parseHexColor(g.color2),
           let grad = CGGradient(colorsSpace: sRGB, colors: [c1, c2] as CFArray, locations: [0, 1]) {
            let bb = line.path.boundingBoxOfPath
            let a = g.angle * .pi / 180
            // 画面の向き(y 下向き)の (cos, sin) を、グリフの座標(y 上向き)では (cos, −sin) にする
            let dx = cos(a), dy = -sin(a)
            let len = abs(bb.width * cos(a)) + abs(bb.height * sin(a))
            let cx = bb.midX, cy = bb.midY
            let p0 = CGPoint(x: cx - dx * len / 2, y: cy - dy * len / 2), p1 = CGPoint(x: cx + dx * len / 2, y: cy + dy * len / 2)
            func paintGradient() { ctx.drawLinearGradient(grad, start: p0, end: p1, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]) }
            ctx.saveGState(); ctx.addPath(line.path); ctx.clip(); paintGradient(); ctx.restoreGState()
            if extra > 0 {
                ctx.saveGState(); ctx.addPath(line.path); ctx.setLineWidth(CGFloat(extra)); ctx.setLineJoin(.round)
                ctx.replacePathWithStrokedPath(); ctx.clip(); paintGradient(); ctx.restoreGState()
            }
        } else {
            ctx.addPath(line.path)
            ctx.setFillColor(fill); ctx.fillPath()
            if extra > 0 {
                ctx.addPath(line.path)
                ctx.setLineWidth(CGFloat(extra)); ctx.setStrokeColor(fill); ctx.strokePath()
            }
        }
        if layer { ctx.endTransparencyLayer() }
        ctx.restoreGState()
    }

    /// 1 行を透明なビットマップに描く。原点(基準線の左端)から小数部 (fx, fy) ずれた位置で描き、
    /// 戻り値の x, y は「整数化した原点からのビットマップ左上のずれ」(点単位)。`k` は画素/点の倍率(拡大して描く文字を鮮明にする)。
    static func rasterizeLine(_ line: (path: CGPath, width: Double), _ f: TextFont, size: Double, fill: CGColor, outline: CGColor, fx: Double, fy: Double,
                              style: TextStyle? = nil, k: Double = 1) -> (image: CGImage, x: Double, y: Double, k: Double)? {
        let bb = line.path.boundingBoxOfPath
        guard !bb.isNull, !bb.isInfinite else { return nil }
        // 最も太いストローク(縁取り + 帯の合計)の半分まで余白を取り、ビットマップの端で切れないようにする
        let bandTotal = (style?.bands ?? []).reduce(0) { $0 + $1.widthOrDefault }
        var pad = (size * ((style?.outlineWidthOrDefault ?? TextStyle.defaultOutlineWidth) + 2 * bandTotal) + f.syntheticBoldExtra) / 2 + 3
        if let ex = style?.extrude { pad += ex.lengthOrDefault * size }
        if let sh = style?.shadow, sh.opacity > 0 { pad += max(abs(sh.dx), abs(sh.dy)) + sh.blur * 2 }
        // y 下向きの局所座標(原点 = 基準線の左端)
        let minX = floor(bb.minX - pad + fx), maxX = ceil(bb.maxX + pad + fx)
        let minY = floor(-bb.maxY - pad + fy), maxY = ceil(-bb.minY + pad + fy)
        let w = Int((maxX - minX) * k), h = Int((maxY - minY) * k)
        guard w > 0, h > 0, w * h <= 16_000_000,
              let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB, bitmapInfo: bitmapInfo) else { return nil }
        c.interpolationQuality = .high
        c.translateBy(x: 0, y: CGFloat(h))
        c.scaleBy(x: CGFloat(k), y: CGFloat(-k))
        c.translateBy(x: CGFloat(-minX + fx), y: CGFloat(-minY + fy))
        paintLine(line, f, size: size, fill: fill, outline: outline, ctx: c, style: style)
        guard let img = c.makeImage() else { return nil }
        return (img, minX, minY, k)
    }
}

// MARK: - 文字のキャッシュ

/// フォントとグリフ輪郭のキャッシュ。書き出しでは同じ文字を毎コマ描くので、CoreText のレイアウトを使い回す。
enum TextCache {
    private static let lock = NSLock()
    private static var fonts: [String: TextFont] = [:]
    private static var layouts: [String: (path: CGPath, width: Double)] = [:]

    private static var bitmaps: [String: (image: CGImage, x: Double, y: Double, k: Double)] = [:]

    static func bitmap(key: String, build: () -> (image: CGImage, x: Double, y: Double, k: Double)?) -> (image: CGImage, x: Double, y: Double, k: Double)? {
        lock.lock()
        if let b = bitmaps[key] { lock.unlock(); return b }
        lock.unlock()
        guard let b = build() else { return nil }
        lock.lock()
        if bitmaps.count >= 48 { bitmaps.removeAll() }  // 編集中に位置や文字が変わり続けても増えすぎないように
        bitmaps[key] = b
        lock.unlock()
        return b
    }

    static func font(name: String, size: Double, bold: Bool = true, weight: TextStyle.FontWeight? = nil) -> TextFont {
        var key = bold ? "\(name)|\(size)" : "\(name)|\(size)|regular"
        if let w = weight { key = "\(name)|\(size)|w\(w.rawValue)" }  // ウェイト指定時は bold を見ない
        lock.lock(); defer { lock.unlock() }
        if let f = fonts[key] { return f }
        let f = TextFont(name: name, size: size, bold: bold, weight: weight)
        fonts[key] = f
        return f
    }

    static func layout(_ f: TextFont, font: String, line: String, spacing: Double = 0, italic: Bool = false) -> (path: CGPath, width: Double) {
        let key = "\(font)|\(f.size)|\(f.regular ? "r" : "b")|\(f.faceKey)|\(spacing)|\(italic)|\(line)"
        lock.lock()
        if let l = layouts[key] { lock.unlock(); return l }
        lock.unlock()
        let l = f.layout(line, spacing: spacing, italic: italic)
        lock.lock()
        if layouts.count > 512 { layouts.removeAll() }  // 編集で文字が変わり続けても増えすぎないように
        layouts[key] = l
        lock.unlock()
        return l
    }
}

// MARK: - フォント

/// CoreText のフォント。太字が無い書体(ヒラギノ丸ゴ ProN は W4 のみ)は、Chrome と同じ疑似ボールドで太らせる。
struct TextFont {
    let ct: CTFont
    let size: Double
    let synthetic: Bool
    /// 太字にしない(標準の太さ)。
    let regular: Bool
    var ascent: Double { CTFontGetAscent(ct) }
    var descent: Double { CTFontGetDescent(ct) }

    /// ウェイト指定で解決した書体の PostScript 名(キャッシュ鍵用)。指定なしは空。
    let faceKey: String

    init(name: String, size: Double, bold wantBold: Bool = true, weight: TextStyle.FontWeight? = nil) {
        self.size = size
        // ウェイト指定: そのファミリーで最も近い太さの書体を使う。bold は無視し、疑似ボールドは使わない。
        if let w = weight,
           let resolved = TextFont.resolve(family: name, size: size, weight: w) {
            ct = resolved; synthetic = false
            regular = w.value <= TextStyle.FontWeight.regular.value
            faceKey = (CTFontCopyPostScriptName(resolved) as String?) ?? w.rawValue
            return
        }
        faceKey = ""
        regular = !wantBold
        let base = CTFontCreateWithName(name as CFString, CGFloat(size), nil)
        if !wantBold {
            ct = base; synthetic = false
        } else if let bold = CTFontCreateCopyWithSymbolicTraits(base, CGFloat(size), nil, .traitBold, .traitBold),
           CTFontGetSymbolicTraits(bold).contains(.traitBold) {
            ct = bold; synthetic = false
        } else {
            ct = base; synthetic = true
        }
    }

    /// ファミリー名 + ウェイトから書体を引く。ファミリーが一致しなければ nil(呼び出し側が従来の解決に落とす)。
    static func resolve(family: String, size: Double, weight: TextStyle.FontWeight) -> CTFont? {
        let traits: [CFString: Any] = [kCTFontWeightTrait: weight.value]
        let attrs: [CFString: Any] = [kCTFontFamilyNameAttribute: family, kCTFontTraitsAttribute: traits]
        let desc = CTFontDescriptorCreateWithAttributes(attrs as CFDictionary)
        let f = CTFontCreateWithFontDescriptor(desc, CGFloat(size), nil)
        guard let fam = CTFontCopyFamilyName(f) as String?, fam.caseInsensitiveCompare(family) == .orderedSame else { return nil }
        return f
    }

    /// Skia の疑似ボールドと同じ: サイズ 9 以下で 1/24、36 以上で 1/32、間は線形補間。
    var syntheticBoldExtra: Double {
        guard synthetic else { return 0 }
        let r: Double
        if size <= 9 { r = 1.0 / 24 } else if size >= 36 { r = 1.0 / 32 } else { r = 1.0 / 24 + (1.0 / 32 - 1.0 / 24) * (size - 9) / 27 }
        return size * r
    }

    /// 1 行ぶんのグリフ輪郭(y 上向き、原点 = 基準線の左端)と幅。
    func layout(_ s: String, spacing: Double = 0, italic: Bool = false) -> (path: CGPath, width: Double) {
        let attr = NSAttributedString(string: s, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): ct, NSAttributedString.Key(kCTKernAttributeName as String): spacing])
        let line = CTLineCreateWithAttributedString(attr)
        let path = CGMutablePath()
        let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
        for run in runs {
            let n = CTRunGetGlyphCount(run)
            guard n > 0 else { continue }
            let attrs = CTRunGetAttributes(run) as NSDictionary
            let rf = (attrs[kCTFontAttributeName as String] as! CTFont?) ?? ct
            var glyphs = [CGGlyph](repeating: 0, count: n)
            var pos = [CGPoint](repeating: .zero, count: n)
            CTRunGetGlyphs(run, CFRange(location: 0, length: n), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: n), &pos)
            for i in 0..<n {
                if let gp = CTFontCreatePathForGlyph(rf, glyphs[i], nil) {
                    path.addPath(gp, transform: CGAffineTransform(translationX: pos[i].x, y: pos[i].y))
                }
            }
        }
        // 字間は各文字の後ろに入るので、行の最後の分は幅から引く(揃えが字間のぶんずれないように)
        var w = CTLineGetTypographicBounds(line, nil, nil, nil)
        if spacing != 0, !s.isEmpty { w -= spacing }
        if italic {
            // 12 度の斜体(x を y に応じてずらす。グリフは y 上向き)
            var shear = CGAffineTransform(a: 1, b: 0, c: CGFloat(tan(12.0 * .pi / 180)), d: 1, tx: 0, ty: 0)
            if let sheared = path.copy(using: &shear) { return (sheared, w) }
        }
        return (path, w)
    }
}
