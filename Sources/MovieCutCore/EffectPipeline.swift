import Foundation
import CoreGraphics
import CoreImage

/// 時刻を決めて、引数の値を確定させたエフェクト(キーフレーム込み・範囲に収めた後)。
public struct ResolvedEffect: Equatable, Sendable {
    public var kind: EffectKind
    public var values: [String: Double]
    public var color: String
    public var path: String? = nil
    /// クリップ頭からの時刻(秒)。時刻で絵が変わるグリッチだけに入れる(他は 0 のまま = 描画キャッシュの鍵を変えない)。
    public var time: Double = 0

    public func v(_ key: String) -> Double { values[key] ?? kind.spec(key)?.defaultValue ?? 0 }
}

/// 解決済みエフェクト 1 件(内蔵かプラグインか)。クリップの並び順を保ったまま混ぜて扱うための統合形。
/// プラグイン未登録時は `.builtin` だけが並び、従来の `resolve` / `apply` と完全に同じ結果になる。
public enum ResolvedClipEffect: Equatable, Sendable {
    case builtin(ResolvedEffect)
    case plugin(ResolvedPluginEffect)
    /// 入力色空間 → 作業空間(Rec.709)の変換(33^3 の 3D LUT に焼いて適用)。`ColorManagement`。
    case colorSpace(InputColorSpace)
    /// グレーディングノード 1 つ(中身を直列にかけ、不透明度で入力と混ぜる)。`GradeNode`。
    case gradeNode(ResolvedGradeNode)
    /// ショットマッチ(第7波): 隣のショットの色の統計へ寄せる(`ColorTransfer`)。強さ 0〜1。
    case shotMatch(ColorTransfer.Stats, Double)
}

/// エフェクトを CIFilter の連なりにして画像にかける(UI にも Undo にも依存しない純粋な処理)。
///
/// - 入力はクリップ 1 枚ぶんの画素(透明な背景に、回転・拡大・切り抜きまで済んだクリップを描いたもの)。出力も同じ範囲。
///   作業範囲にはキャンバスの外の発生源も含まれるので、影・縁・にじみはキャンバスの外から中へ届く(Renderer.effectWorkRect)。
///   不透明度・トランジションのマスクはこの後にかかるので、エフェクトはクリップ自身の画素だけに効く。
/// - ぼかし・シャープ・ズーム/モーションは `clampedToExtent` してから処理し、範囲の縁が暗くならないようにする。
/// - px の引数は 1920×1080 での大きさ。`scale`(= √(幅×高さ / (1920×1080)))で解像度に合わせる。
/// - プレビューと書き出しは同じ経路(Renderer)でこれを呼ぶので、見た目は同じ。
public enum EffectPipeline {
    /// 引数が「何もしない」値のとき true(速い道に戻す判定)。
    static func isIdentity(_ k: EffectKind, _ v: (String) -> Double) -> Bool {
        let eps = 1e-6
        switch k {
        case .brightness: return abs(v("amount")) < eps
        case .contrast: return abs(v("amount") - 1) < eps
        case .saturation: return abs(v("amount") - 1) < eps
        case .vibrance: return abs(v("amount")) < eps
        case .hue: return abs(v("degrees")) < eps
        case .exposure: return abs(v("ev")) < eps
        case .sharpen: return v("amount") < eps
        case .mono, .sepia: return v("amount") < eps
        case .vignette: return v("intensity") < eps
        case .pixelate: return false
        case .gaussianBlur: return v("radius") < eps
        case .zoomBlur: return v("amount") < eps
        case .motionBlur: return v("radius") < eps
        case .glow: return v("intensity") < eps || v("radius") < eps
        case .dropShadow: return v("opacity") < eps
        case .outline: return false
        case .chromaKey: return false
        case .lut: return v("intensity") < eps
        case .colorTransfer: return v("intensity") < eps
        case .faceBlur: return v("strength") < eps
        case .whiteBalance: return abs(v("temperature")) < eps && abs(v("tint")) < eps
        case .colorWheels: return v("liftAmount") < eps && v("gammaAmount") < eps && v("gainAmount") < eps
        case .colorCurves: return ColorCurves.isIdentity(tone: ColorCurves.toneCurves(from: v), hue: ColorCurves.hueCurves(from: v), eps: eps)
        case .hslSecondary: return HSLSecondary.correction(from: v).isIdentity
        case .opticalMist: return v("amount") < eps || v("radius") < eps
        case .highlightRolloff: return false
        case .bokehBlur: return v("radius") < 0.5
        case .filmGrain: return v("amount") < eps
        case .invert: return v("amount") < eps
        case .posterize: return false
        case .unsharpMask: return v("intensity") < eps
        case .edges: return false
        case .crystallize, .hexPixelate, .pointillize, .halftone, .kaleidoscope: return false
        case .twirl: return abs(v("angle")) < eps
        case .lensDistortion: return abs(v("scale")) < eps
        case .tritone, .solarize: return v("amount") < eps
        case .spinBlur: return v("amount") < eps
        case .edgeBlur: return v("radius") < eps
        case .echo: return v("distance") < eps || v("opacity") < eps || v("count") < 0.5
        case .denoise: return v("strength") < eps
        case .bevelAlpha: return v("size") < eps || (v("highlight") < eps && v("shadow") < eps)
        case .bevelEmboss: return v("depth") < eps || v("strength") < eps
        case .radialBlur: return v("amount") < eps
        case .mirror: return MirrorEffect.isIdentity(direction: v("direction"), split: v("split"))
        case .rgbShift: return v("amount") < eps
        case .glitch: return v("amount") < eps
        }
    }

    /// 内蔵エフェクト 1 件の解決(時刻 `r` での引数確定)。何もしない・対象外なら nil。
    private static func resolvedBuiltin(_ e: Effect, index i: Int, in c: Clip, atClipTime r: Double) -> ResolvedEffect? {
        guard e.enabled, let kind = e.known else { return nil }
        var vals: [String: Double] = [:]
        for s in kind.params {
            // 顔ぼかしの「モザイクの大きさ」は、書かれていない古い設定では強さから決める(描き方を変えない)
            if kind == .faceBlur, s.key == "size", e.params["size"] == nil, c.keyframes[EffectKey.make(i, s.key)] == nil { continue }
            var v = e.value(s.key)
            if !c.keyframes.isEmpty, let ks = c.keyframes[EffectKey.make(i, s.key)], let kv = Animation.interpolate(ks, at: r) { v = s.clamp(kv) }
            vals[s.key] = v
        }
        if isIdentity(kind, { vals[$0] ?? 0 }) { return nil }
        if kind == .lut || kind == .colorTransfer, (e.path ?? "").isEmpty { return nil }
        return ResolvedEffect(kind: kind, values: vals, color: e.colorOrDefault, path: e.path, time: kind == .glitch && (vals["fixed"] ?? 0) < 0.5 ? r : 0)
    }

    /// プラグインエフェクト 1 件の解決。担当プロバイダが無ければ nil(従来どおり「知らない種類は何もしない」)。
    /// 引数の確定は内蔵と同じ流儀(記述子の仕様でクランプ、キーフレームは "fx.<番号>.<引数名>" を補間)。
    private static func resolvedPlugin(_ e: Effect, index i: Int, in c: Clip, atClipTime r: Double, provider: any VideoEffectProviding, descriptor: PluginEffectDescriptor) -> ResolvedPluginEffect? {
        guard e.enabled else { return nil }
        var vals: [String: Double] = [:]
        for s in descriptor.params {
            var v = s.clamp(e.params[s.key] ?? s.defaultValue)
            if !c.keyframes.isEmpty, let ks = c.keyframes[EffectKey.make(i, s.key)], let kv = Animation.interpolate(ks, at: r) { v = s.clamp(kv) }
            vals[s.key] = v
        }
        if provider.isIdentity(effectID: descriptor.id, values: vals) { return nil }
        return ResolvedPluginEffect(descriptor: descriptor, values: vals, color: e.color ?? descriptor.defaultColor ?? "#000000")
    }

    /// クリップの時刻 `r`(頭からの秒)で効くエフェクトの列(無効・未知・何もしないものを除く)。キーが無ければ設定値そのまま(速い)。
    public static func resolve(_ c: Clip, atClipTime r: Double) -> [ResolvedEffect] {
        c.effects.enumerated().compactMap { resolvedBuiltin($0.element, index: $0.offset, in: c, atClipTime: r) }
    }

    /// 内蔵 + プラグインを、クリップの並び順を保って解決する統合版。
    ///
    /// `pluginProviders` が空なら結果は `resolve` の内蔵分だけになり、従来と完全に同一になる(追加方式の原則)。
    /// プラグインの識別子は内蔵の `EffectKind` に無いものだけが対象で、内蔵と同名の文字列は内蔵が優先される。
    public static func resolveAll(_ c: Clip, atClipTime r: Double, pluginProviders: [any VideoEffectProviding]) -> [ResolvedClipEffect] {
        var out: [ResolvedClipEffect] = []
        for (i, e) in c.effects.enumerated() {
            if let b = resolvedBuiltin(e, index: i, in: c, atClipTime: r) {
                out.append(.builtin(b))
                continue
            }
            // 内蔵として解決されなかったもののうち、プラグイン担当の識別子だけをプラグインとして解決する。
            // ただし「内蔵だが何もしない値」だった場合はプラグインにも回さない(二重適用の防止)。
            guard e.enabled, e.known == nil else { continue }
            guard let provider = pluginProviders.first(where: { $0.descriptor(forEffectID: e.kind) != nil }),
                  let descriptor = provider.descriptor(forEffectID: e.kind) else { continue }
            if let p = resolvedPlugin(e, index: i, in: c, atClipTime: r, provider: provider, descriptor: descriptor) {
                out.append(.plugin(p))
            }
        }
        return out
    }

    /// エフェクトが絵の外へはみ出す、最大の幅(画素)。作業用の範囲をこれだけ広げる。
    public static func margin(of fx: [ResolvedEffect], scale: Double) -> Double {
        var m = 0.0
        for e in fx {
            switch e.kind {
            case .gaussianBlur: m += 3 * e.v("radius") * scale
            case .motionBlur: m += e.v("radius") * scale
            case .glow: m += 3 * e.v("radius") * scale * 0.5
            case .opticalMist: m += 3 * e.v("radius") * scale
            case .bokehBlur: m += e.v("radius") * scale * 1.1 + 4
            case .dropShadow: m += max(abs(e.v("dx")), abs(e.v("dy"))) * scale + 3 * e.v("blur") * scale * 0.5
            case .outline: m += e.v("width") * scale
            case .edgeBlur: m += 3 * e.v("radius") * scale
            case .echo: m += e.v("distance") * e.v("count") * scale
            // 描画側(applyOne → RGBShift)と同じ丸め順序: (amount × scale) を丸める。
            case .rgbShift: m += (e.v("amount") * scale).rounded()
            // 帯ずれの最大値は maxShift を丸めた値以下(round((u*2-1)*m) で |u*2-1|≤1)だが、念のため 1px の安全マージンを足す。
            case .glitch: m += (e.v("amount") * scale).rounded() + 1
            default: break
            }
        }
        return m
    }

    private static func vec(_ x: Double, _ y: Double, _ z: Double, _ w: Double) -> CIVector { CIVector(x: x, y: y, z: z, w: w) }

    private static func ciColor(_ hex: String) -> CIColor {
        let cg = parseHexColor(hex) ?? CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
        let c = cg.components ?? [0, 0, 0, 1]
        return CIColor(red: c[0], green: c.count > 2 ? c[1] : c[0], blue: c.count > 2 ? c[2] : c[0], alpha: 1)
    }

    /// 範囲の縁を延ばしてから処理し、元の範囲に切り戻す。
    private static func clamped(_ img: CIImage, _ rect: CGRect, _ f: (CIImage) -> CIImage) -> CIImage {
        f(img.clampedToExtent()).cropped(to: rect)
    }

    /// 形(アルファ)だけを残して、色 `hex`・不透明度 `opacity` に塗りつぶした影絵。
    private static func silhouette(_ img: CIImage, color hex: String, opacity: Double) -> CIImage {
        let c = ciColor(hex)
        return img.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": vec(0, 0, 0, 0), "inputGVector": vec(0, 0, 0, 0), "inputBVector": vec(0, 0, 0, 0),
            "inputAVector": vec(0, 0, 0, opacity), "inputBiasVector": vec(Double(c.red), Double(c.green), Double(c.blue), 0),
        ])
    }

    /// `bounds` はクリップの枠(画像の座標・左下原点)。ビネットの中心や、ズームぼかしの中心、モザイクの格子の基準に使う。
    /// `faces` は顔の検出枠(0〜1・左上原点)。顔ぼかしのエフェクトが使う。無ければ顔ぼかしは何もしない。
    public static func apply(_ image: CIImage, effects: [ResolvedEffect], bounds: CGRect, scale: Double, faces: [CGRect] = []) -> CIImage {
        let rect = image.extent
        var img = image
        for e in effects {
            img = applyOne(e, img, rect: rect, bounds: bounds, scale: scale, faces: faces)
        }
        return img
    }

    /// 統合版の適用。内蔵は従来の `applyOne`、プラグインは担当プロバイダへ委譲する(並び順どおり)。
    /// プロバイダが見つからない・nil を返したプラグインエフェクトは何もしない(従来の「未知の種類」と同じ)。
    /// プラグインエフェクトは絵の外へはみ出さない前提で、作業範囲の拡大(`margin`)には数えない。
    public static func apply(_ image: CIImage, effects: [ResolvedClipEffect], bounds: CGRect, scale: Double, faces: [CGRect] = [], pluginProviders: [any VideoEffectProviding]) -> CIImage {
        let rect = image.extent
        var img = image
        for e in effects {
            switch e {
            case .builtin(let b):
                img = applyOne(b, img, rect: rect, bounds: bounds, scale: scale, faces: faces)
            case .colorSpace(let cs):
                img = ColorManagement.apply(img, from: cs)
            case .gradeNode(let n):
                img = applyNode(n, img, bounds: bounds, scale: scale)
            case .shotMatch(let ref, let strength):
                img = ColorTransfer.apply(img, ref: ref, strength: strength, extent: rect)
            case .plugin(let p):
                guard let provider = pluginProviders.first(where: { $0.descriptor(forEffectID: p.effectID) != nil }),
                      let out = provider.apply(effectID: p.effectID, image: img, values: p.values, color: p.color, bounds: bounds, scale: scale) else { continue }
                img = out
            }
        }
        return img
    }

    /// 統合版のはみ出し幅。プラグインエフェクトは範囲を広げない前提で 0 として数える。
    public static func margin(of fx: [ResolvedClipEffect], scale: Double) -> Double {
        margin(of: fx.compactMap { if case .builtin(let b) = $0 { return b } else { return nil } }, scale: scale)
    }

    static func applyOne(_ e: ResolvedEffect, _ img: CIImage, rect: CGRect, bounds: CGRect, scale: Double, faces: [CGRect] = []) -> CIImage {
        let center = CIVector(x: bounds.midX, y: bounds.midY)
        switch e.kind {
        case .brightness:
            return img.applyingFilter("CIColorControls", parameters: ["inputBrightness": e.v("amount"), "inputContrast": 1, "inputSaturation": 1])
        case .contrast:
            return img.applyingFilter("CIColorControls", parameters: ["inputBrightness": 0, "inputContrast": e.v("amount"), "inputSaturation": 1])
        case .saturation:
            return img.applyingFilter("CIColorControls", parameters: ["inputBrightness": 0, "inputContrast": 1, "inputSaturation": e.v("amount")])
        case .vibrance:
            return img.applyingFilter("CIVibrance", parameters: ["inputAmount": e.v("amount")])
        case .hue:
            return img.applyingFilter("CIHueAdjust", parameters: ["inputAngle": e.v("degrees") * Double.pi / 180])
        case .exposure:
            return img.applyingFilter("CIExposureAdjust", parameters: ["inputEV": e.v("ev")])
        case .sharpen:
            return clamped(img, rect) { $0.applyingFilter("CISharpenLuminance", parameters: ["inputSharpness": e.v("amount"), "inputRadius": 1.69 * scale]) }
        case .mono:
            // 輝度(Rec.709)と元の色を amount で混ぜる。amount = 1 で R = G = B
            let a = e.v("amount"), kr = 0.2126, kg = 0.7152, kb = 0.0722
            return img.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": vec(1 - a + a * kr, a * kg, a * kb, 0),
                "inputGVector": vec(a * kr, 1 - a + a * kg, a * kb, 0),
                "inputBVector": vec(a * kr, a * kg, 1 - a + a * kb, 0),
                "inputAVector": vec(0, 0, 0, 1), "inputBiasVector": vec(0, 0, 0, 0),
            ])
        case .sepia:
            return img.applyingFilter("CISepiaTone", parameters: ["inputIntensity": e.v("amount")])
        case .vignette:
            // 枠の中心から外へ向けて黒く(アルファはそのまま = 透明な所は透明のまま)
            let half = max(1, hypot(bounds.width, bounds.height) / 2)
            let r = e.v("radius")
            let inner = max(0, r * half * 0.55), outer = max(inner + 1, r * half * 1.15)
            let a = min(1, e.v("intensity") * 0.8)
            let grad = CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter": center, "inputRadius0": inner, "inputRadius1": outer,
                "inputColor0": CIColor(red: 0, green: 0, blue: 0, alpha: 0), "inputColor1": CIColor(red: 0, green: 0, blue: 0, alpha: a),
            ])?.outputImage
            guard let g = grad else { return img }
            return g.applyingFilter("CISourceAtopCompositing", parameters: [kCIInputBackgroundImageKey: img]).cropped(to: rect)
        case .pixelate:
            let s = max(2, e.v("size") * scale)
            return clamped(img, rect) { $0.applyingFilter("CIPixellate", parameters: ["inputCenter": CIVector(x: bounds.minX, y: bounds.minY), "inputScale": s]) }
        case .gaussianBlur:
            let sigma = e.v("radius") * scale
            return clamped(img, rect) { $0.applyingGaussianBlur(sigma: sigma) }
        case .zoomBlur:
            return clamped(img, rect) { $0.applyingFilter("CIZoomBlur", parameters: ["inputCenter": center, "inputAmount": e.v("amount") * scale]) }
        case .motionBlur:
            return clamped(img, rect) { $0.applyingFilter("CIMotionBlur", parameters: ["inputRadius": e.v("radius") * scale, "inputAngle": e.v("angle") * Double.pi / 180]) }
        case .glow:
            // ぼかしたものを強さ倍して足す(光がにじむ)
            let sigma = max(0.1, e.v("radius") * scale * 0.5), k = e.v("intensity")
            let blurred = clamped(img, rect) { $0.applyingGaussianBlur(sigma: sigma) }
            let boosted = blurred.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": vec(k, 0, 0, 0), "inputGVector": vec(0, k, 0, 0), "inputBVector": vec(0, 0, k, 0),
                "inputAVector": vec(0, 0, 0, k), "inputBiasVector": vec(0, 0, 0, 0),
            ])
            return boosted.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: img]).cropped(to: rect)
        case .dropShadow:
            // CI は左下原点なので、画面で「下へ dy」は −dy
            var sh = silhouette(img, color: e.color, opacity: e.v("opacity"))
                .transformed(by: CGAffineTransform(translationX: e.v("dx") * scale, y: -e.v("dy") * scale))
            let sigma = e.v("blur") * scale * 0.5
            if sigma > 0.05 { sh = sh.applyingGaussianBlur(sigma: sigma) }
            return img.composited(over: sh).cropped(to: rect)
        case .outline:
            let w = max(1, e.v("width") * scale)
            let ring = silhouette(img, color: e.color, opacity: 1).applyingFilter("CIMorphologyMaximum", parameters: ["inputRadius": w])
            return img.composited(over: ring).cropped(to: rect)
        case .chromaKey:
            return ChromaKey.apply(img, key: e.color, similarity: e.v("similarity"), smoothness: e.v("smoothness"), spill: e.v("spill"))
        case .faceBlur:
            return FaceBlur.apply(img, faces: faces, mode: FaceBlur.Mode(e.v("mode")), strength: e.v("strength"), scale: scale, blockPx: e.values["size"])
        case .whiteBalance:
            // 色温度を上げると「入力の白は青すぎた」と見なして、橙寄りに直す。ティントは緑↔紫(正で紫)
            let neutral = CIVector(x: 6500 + 2500 * e.v("temperature"), y: 100 * e.v("tint"))
            return img.applyingFilter("CITemperatureAndTint", parameters: ["inputNeutral": neutral, "inputTargetNeutral": CIVector(x: 6500, y: 0)])
        case .colorWheels:
            let lift = ColorWheels.Wheel(angle: e.v("liftAngle"), amount: e.v("liftAmount"))
            let gamma = ColorWheels.Wheel(angle: e.v("gammaAngle"), amount: e.v("gammaAmount"))
            let gain = ColorWheels.Wheel(angle: e.v("gainAngle"), amount: e.v("gainAmount"))
            let data = ColorWheels.cubeData(lift: lift, gamma: gamma, gain: gain)
            return img.unpremultiplyingAlpha()
                .applyingFilter("CIColorCube", parameters: ["inputCubeDimension": ColorWheels.dimension, "inputCubeData": data])
                .premultiplyingAlpha()
        case .colorCurves:
            let data = ColorCurves.cubeData(tone: ColorCurves.toneCurves(from: e.v), hue: ColorCurves.hueCurves(from: e.v))
            return img.unpremultiplyingAlpha()
                .applyingFilter("CIColorCube", parameters: ["inputCubeDimension": ColorCurves.cubeDimension, "inputCubeData": data])
                .premultiplyingAlpha()
        case .hslSecondary:
            let data = HSLSecondary.cubeData(selection: HSLSecondary.selection(from: e.v), correction: HSLSecondary.correction(from: e.v))
            return img.unpremultiplyingAlpha()
                .applyingFilter("CIColorCube", parameters: ["inputCubeDimension": HSLSecondary.cubeDimension, "inputCubeData": data])
                .premultiplyingAlpha()
        case .opticalMist:
            return OpticalMist.apply(img, amount: e.v("amount"), threshold: e.v("threshold"), sigma: e.v("radius") * scale)
        case .highlightRolloff:
            return img.unpremultiplyingAlpha()
                .applyingFilter("CIColorCube", parameters: ["inputCubeDimension": HighlightRolloff.cubeDimension, "inputCubeData": HighlightRolloff.cubeData(knee: e.v("knee"))])
                .premultiplyingAlpha()
        case .bokehBlur:
            return Bokeh.apply(img, radius: e.v("radius") * scale, shape: ApertureShape(value: e.v("shape")), rotation: e.v("rotation"), highlight: e.v("highlight"))
        case .filmGrain:
            return FilmGrain.apply(img, amount: e.v("amount"), size: e.v("size") * scale)
        case .invert:
            // R' = (1-2a)R + a (G・B も同じ)。a=1 で完全な反転、a=0 で何もしない。
            let a = e.v("amount"), k = 1 - 2 * a
            return img.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": vec(k, 0, 0, 0), "inputGVector": vec(0, k, 0, 0), "inputBVector": vec(0, 0, k, 0),
                "inputAVector": vec(0, 0, 0, 1), "inputBiasVector": vec(a, a, a, 0),
            ])
        case .posterize:
            return img.applyingFilter("CIColorPosterize", parameters: ["inputLevels": e.v("levels")])
        case .unsharpMask:
            return clamped(img, rect) { $0.applyingFilter("CIUnsharpMask", parameters: ["inputRadius": e.v("radius") * scale, "inputIntensity": e.v("intensity")]) }
        case .edges:
            return img.applyingFilter("CIEdges", parameters: ["inputIntensity": e.v("intensity")])
        case .crystallize:
            return clamped(img, rect) { $0.applyingFilter("CICrystallize", parameters: ["inputCenter": CIVector(x: bounds.minX, y: bounds.minY), "inputRadius": max(1, e.v("size") * scale)]) }
        case .hexPixelate:
            return clamped(img, rect) { $0.applyingFilter("CIHexagonalPixellate", parameters: ["inputCenter": CIVector(x: bounds.minX, y: bounds.minY), "inputScale": max(1, e.v("size") * scale)]) }
        case .pointillize:
            return clamped(img, rect) { $0.applyingFilter("CIPointillize", parameters: ["inputCenter": CIVector(x: bounds.minX, y: bounds.minY), "inputRadius": max(1, e.v("size") * scale)]) }
        case .twirl:
            return clamped(img, rect) { $0.applyingFilter("CITwirlDistortion", parameters: ["inputCenter": center, "inputRadius": max(1, e.v("radius") * scale), "inputAngle": e.v("angle") * Double.pi / 180]) }
        case .lensDistortion:
            return clamped(img, rect) { $0.applyingFilter("CIPinchDistortion", parameters: ["inputCenter": center, "inputRadius": max(1, e.v("radius") * scale), "inputScale": e.v("scale")]) }
        case .halftone:
            return img.applyingFilter("CIDotScreen", parameters: ["inputCenter": center, "inputAngle": e.v("angle") * Double.pi / 180, "inputWidth": max(1, e.v("width") * scale), "inputSharpness": e.v("sharpness")])
        case .kaleidoscope:
            return clamped(img, rect) { $0.applyingFilter("CIKaleidoscope", parameters: ["inputCount": e.v("count"), "inputCenter": center, "inputAngle": e.v("angle") * Double.pi / 180]) }
        case .tritone:
            return Tritone.apply(img, palette: Tritone.paletteIndex(e.v("palette")), amount: e.v("amount"))
        case .solarize:
            return Solarize.apply(img, threshold: e.v("threshold"), amount: e.v("amount"))
        case .spinBlur:
            return SpinBlur.apply(img, center: CGPoint(x: bounds.midX, y: bounds.midY), angleDegrees: e.v("amount"))
        case .edgeBlur:
            return EdgeBlur.apply(img, bounds: bounds, radius: e.v("radius") * scale, inner: e.v("inner"))
        case .echo:
            return EchoGhost.apply(img, distance: e.v("distance") * scale, angleDegrees: e.v("angle"), count: Int(e.v("count").rounded()), opacity: e.v("opacity"))
        case .denoise:
            return VideoDenoise.apply(img, strength: e.v("strength"))
        case .bevelAlpha:
            return Bevel.apply(img, field: .alpha, size: e.v("size") * scale, angleDegrees: e.v("angle"), softness: e.v("softness") * scale, highlight: e.v("highlight"), shadow: e.v("shadow"))
        case .bevelEmboss:
            return Bevel.apply(img, field: .luminance, size: e.v("depth") * scale, angleDegrees: e.v("angle"), softness: e.v("softness") * scale, highlight: e.v("strength"), shadow: e.v("strength"))
        case .radialBlur:
            // 中心はクリップ枠に対する割合(0〜1)。Y は画面の約束(上が 0)に合わせ、CI 座標(y 上向き)へ直す。
            // 量は割合ベースの量なので px と違い拡縮しない(中心からの距離そのものが解像度で伸びる)。
            let c = CGPoint(x: bounds.minX + e.v("centerX") * bounds.width, y: bounds.maxY - e.v("centerY") * bounds.height)
            return RadialBlur.apply(img, center: c, amount: e.v("amount"), mode: RadialBlur.mode(value: e.v("mode")))
        case .mirror:
            return MirrorEffect.apply(img, bounds: bounds, direction: MirrorEffect.direction(value: e.v("direction")), split: e.v("split"))
        case .rgbShift:
            return RGBShift.apply(img, amount: e.v("amount") * scale, direction: RGBShift.direction(value: e.v("direction")))
        case .glitch:
            return GlitchEffect.apply(img, bounds: bounds, bands: Int(e.v("bands").rounded()), maxShift: e.v("amount") * scale,
                                      seed: Int(e.v("seed").rounded()), tick: e.v("fixed") >= 0.5 ? 0 : GlitchEffect.tick(atClipTime: e.time))
        case .lut:
            guard let p = e.path, let c = LUTCache.shared.cube(atPath: p) else { return img }
            return LUTApply.apply(img, lut: c.lut, dimension: c.dimension, data: c.data, intensity: e.v("intensity"))
        case .colorTransfer:
            guard let p = e.path, let ref = ReferenceColorCache.shared.stats(atPath: p) else { return img }
            return ColorTransfer.apply(img, ref: ref, strength: e.v("intensity"), extent: rect)
        }
    }

    /// 共有の CIContext で CGImage にする(BGRA8・premultiplied・sRGB)。
    public static func makeImage(_ image: CIImage, from rect: CGRect) -> CGImage? {
        makeImage(image, from: rect, context: ciContext)
    }

    /// 指定した CIContext で CGImage にする(描画バックエンド用。形式・色空間は従来と同じ)。
    public static func makeImage(_ image: CIImage, from rect: CGRect, context: CIContext) -> CGImage? {
        context.createCGImage(image, from: rect, format: .BGRA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    }
}
