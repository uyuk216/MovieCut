import Foundation
import CoreGraphics
import CoreText

// MARK: - サムネイルを作成(出力 ▸ サムネイルを作成…)
//
// 元のコマ + 大きさ + 文字(1 つ)から、サムネイル画像を作る純粋な処理。シートはこの設定を組み立てるだけ。
// 画像の書き出しは既存の `StillExporter.writeImage`、コマの取り出しは `ThumbnailExporter.write` と同じ `Renderer`。
// 文字は `Renderer` と同じ書体の解決(`TextFont`)を使い、CoreText で縁取り付きに描く。

/// サムネイルの大きさ。
public enum ThumbnailSize: String, CaseIterable, Sendable {
    /// 1280×720(従来の「サムネイル画像を書き出す…」と同じ)。
    case landscape
    /// 1080×1920(縦。ショート向け)。
    case portrait
    /// 1080×1080(正方形)。
    case square

    public var width: Int {
        switch self { case .landscape: return 1280; case .portrait, .square: return 1080 }
    }
    public var height: Int {
        switch self { case .landscape: return 720; case .portrait: return 1920; case .square: return 1080 }
    }
    public var title: String {
        switch self {
        case .landscape: return "1280×720(横)"
        case .portrait: return "1080×1920(縦・ショート)"
        case .square: return "1080×1080(正方形)"
        }
    }
}

/// 元のコマが大きさと合わないときの扱い。
public enum ThumbnailFit: String, CaseIterable, Sendable {
    /// はみ出しを切り取って全面を埋める(中央)。
    case cover
    /// 全体を収めて、余白を背景色で埋める(従来の `ThumbnailExporter.compose` と同じ)。
    case contain

    public var title: String {
        switch self { case .cover: return "はみ出しを切り取る"; case .contain: return "余白を背景色で埋める" }
    }
}

/// 文字の縦の位置(定位置)。
public enum ThumbnailTextPosition: String, CaseIterable, Sendable {
    case top, middle, bottom

    public var title: String {
        switch self { case .top: return "上"; case .middle: return "中央"; case .bottom: return "下" }
    }
}

/// サムネイルに載せる文字(1 つ。改行で複数行)。
public struct ThumbnailText: Equatable, Sendable {
    public var text: String
    public var position: ThumbnailTextPosition
    /// 文字の大きさ(出力画像の高さに対する割合。0.02〜0.5 に丸める)。
    public var sizeRatio: Double
    /// `#rrggbb`。
    public var colorHex: String
    public var outline: Bool
    /// 縁の色。
    public var outlineHex: String
    public var font: String

    public static let sizeRatioRange: ClosedRange<Double> = 0.02...0.5
    public static let defaultSizeRatio = 0.14

    public init(text: String, position: ThumbnailTextPosition = .bottom, sizeRatio: Double = ThumbnailText.defaultSizeRatio,
                colorHex: String = "#ffffff", outline: Bool = true, outlineHex: String = "#000000", font: String = defaultFonts[0]) {
        self.text = text; self.position = position; self.sizeRatio = sizeRatio
        self.colorHex = colorHex; self.outline = outline; self.outlineHex = outlineHex; self.font = font
    }
}

/// 作成の設定。
public struct ThumbnailSpec: Equatable, Sendable {
    public var size: ThumbnailSize
    public var fit: ThumbnailFit
    public var text: ThumbnailText?

    public init(size: ThumbnailSize = .landscape, fit: ThumbnailFit = .cover, text: ThumbnailText? = nil) {
        self.size = size; self.fit = fit; self.text = text
    }
}

public enum ThumbnailMaker {
    /// 左右・上下の余白(出力の短辺に対する割合)。
    static let marginRatio = 0.05

    /// 元の大きさを `canvas` に合わせた矩形(中央。`cover` ははみ出し、`contain` は収まる)。
    public static func placement(source: CGSize, canvas: CGSize, fit: ThumbnailFit) -> CGRect {
        guard source.width > 0, source.height > 0 else { return CGRect(origin: .zero, size: canvas) }
        let kx = canvas.width / source.width, ky = canvas.height / source.height
        let k = fit == .cover ? max(kx, ky) : min(kx, ky)
        let w = source.width * k, h = source.height * k
        return CGRect(x: (canvas.width - w) / 2, y: (canvas.height - h) / 2, width: w, height: h)
    }

    /// 文字を載せる行(改行で分けた。空行は詰める)。
    static func lines(of t: ThumbnailText) -> [String] {
        t.text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// コマ → サムネイル(不透明な 8 ビット sRGB)。作れなければ nil(大きさが 0 の画像など)。
    public static func make(frame: CGImage, spec: ThumbnailSpec, background: CGColor? = nil) -> CGImage? {
        guard frame.width > 0, frame.height > 0 else { return nil }
        let w = spec.size.width, h = spec.size.height
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let canvas = CGSize(width: w, height: h)
        ctx.setFillColor(background ?? CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(origin: .zero, size: canvas))
        ctx.interpolationQuality = .high
        ctx.draw(frame, in: placement(source: CGSize(width: frame.width, height: frame.height), canvas: canvas, fit: spec.fit))
        if let t = spec.text { drawText(t, canvas: canvas, ctx: ctx) }
        return ctx.makeImage()
    }

    /// 文字を描く(ctx は左下原点)。幅が余白内に収まらない行はその行だけ、高さが余白内に収まらないときは全行を縮める。
    static func drawText(_ t: ThumbnailText, canvas: CGSize, ctx: CGContext) {
        let ls = lines(of: t)
        guard !ls.isEmpty else { return }
        let ratio = min(ThumbnailText.sizeRatioRange.upperBound, max(ThumbnailText.sizeRatioRange.lowerBound, t.sizeRatio))
        let size = Double(canvas.height) * ratio
        let font = TextFont(name: t.font, size: size)
        let margin = Double(min(canvas.width, canvas.height)) * marginRatio
        let maxWidth = max(1, Double(canvas.width) - 2 * margin)
        let fill = parseHexColor(t.colorHex) ?? CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        let edge = parseHexColor(t.outlineHex) ?? CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)

        // 行ごとの CTLine と、幅に収まる倍率
        struct Row { let line: CTLine; let width: Double; let scale: Double }
        let rows: [Row] = ls.map { s in
            let attr = NSAttributedString(string: s, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font.ct,
                                                                     NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true])
            let line = CTLineCreateWithAttributedString(attr)
            let width = max(1, CTLineGetTypographicBounds(line, nil, nil, nil))
            return Row(line: line, width: width, scale: min(1, maxWidth / width))
        }
        // 全行の高さが上下の余白の内側に収まらないときは、全行をまとめて縮める(行の高さ・ベースラインも同じ倍率)
        let naturalHeight = (font.ascent + font.descent) * 1.1 * Double(rows.count)
        let maxHeight = max(1, Double(canvas.height) - 2 * margin)
        let vScale = min(1, maxHeight / naturalHeight)
        let lineHeight = (font.ascent + font.descent) * 1.1 * vScale
        let blockHeight = lineHeight * Double(rows.count)
        // 上端の y(左下原点での上側)
        let top: Double
        switch t.position {
        case .top: top = Double(canvas.height) - margin
        case .middle: top = (Double(canvas.height) + blockHeight) / 2
        case .bottom: top = margin + blockHeight
        }
        let strokeWidth = max(2, size * 0.12)
        for (i, r) in rows.enumerated() {
            let lineTop = top - lineHeight * Double(i)
            let baseline = lineTop - font.ascent * vScale - lineHeight * 0.05
            ctx.saveGState()
            ctx.translateBy(x: Double(canvas.width) / 2, y: baseline)
            let k = min(r.scale, vScale)
            ctx.scaleBy(x: k, y: k)
            ctx.textPosition = CGPoint(x: -r.width / 2, y: 0)
            ctx.setLineJoin(.round)
            if t.outline {
                ctx.setTextDrawingMode(.stroke)
                ctx.setStrokeColor(edge)
                ctx.setLineWidth(strokeWidth)
                CTLineDraw(r.line, ctx)
            }
            ctx.setTextDrawingMode(.fill)
            ctx.setFillColor(fill)
            ctx.textPosition = CGPoint(x: -r.width / 2, y: 0)
            CTLineDraw(r.line, ctx)
            ctx.restoreGState()
        }
    }

    /// 時刻 t のコマを `Renderer` で描いて、サムネイルにして書く。
    public static func write(project: Project, assets: RenderAssets = RenderAssets(), at t: Double, spec: ThumbnailSpec,
                             format: StillFormat, to url: URL, pluginEffectProviders: [any VideoEffectProviding] = []) throws {
        guard project.width > 0, project.height > 0 else { throw ExportError.noOutputSize(width: project.width, height: project.height) }
        guard let frame = Renderer(project: project, assets: assets, pluginEffectProviders: pluginEffectProviders).renderImage(t: t),
              let image = make(frame: frame, spec: spec, background: parseHexColor(project.bg)) else { throw ExportError.pixelBufferFailed(-1) }
        try StillExporter.writeImage(image, format: format, to: url)
    }
}
