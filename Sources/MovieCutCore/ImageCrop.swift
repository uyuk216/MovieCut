import Foundation
import CoreGraphics
import ImageIO

/// 音MAD 向け(X1): 静止画から矩形を切り出して、新しい画像ファイルにする。
/// `Clip.crop`(表示だけを切る・元の素材は変わらない)とは別物で、こちらは素材そのものを切り出して書き出す。
/// 矩形は「元画像のピクセル座標・左上が原点」。範囲外は画像の中に収め(クランプ)、何も残らないときはエラーにする。
public enum ImageCrop {
    /// 元画像のピクセル座標(左上が原点)の矩形。
    public struct PixelRect: Equatable, Sendable {
        public var x: Int, y: Int, width: Int, height: Int
        public init(x: Int, y: Int, width: Int, height: Int) { self.x = x; self.y = y; self.width = width; self.height = height }
    }

    public enum CropError: Error, Equatable, LocalizedError {
        case emptyRegion        // 幅か高さが 1 ピクセル未満
        case outOfBounds        // 画像と全く重ならない
        case cannotLoad
        case cannotCrop
        case cannotWrite

        public var errorDescription: String? {
            switch self {
            case .emptyRegion: return "切り抜く範囲の幅と高さは 1 ピクセル以上にしてください。"
            case .outOfBounds: return "切り抜く範囲が画像の外です。"
            case .cannotLoad: return "画像を読み込めませんでした。"
            case .cannotCrop: return "画像を切り抜けませんでした。"
            case .cannotWrite: return "切り抜いた画像を書き出せませんでした。"
            }
        }
    }

    public struct Result: Equatable {
        public var url: URL
        /// 実際に切り出した範囲(クランプ後)。
        public var rect: PixelRect
        /// 指定が画像からはみ出していて、範囲を狭めたか。
        public var clamped: Bool
    }

    /// 指定の矩形を `width × height` の画像の中に収める。幅・高さが 1 未満なら `.emptyRegion`、画像と重ならなければ `.outOfBounds`。
    /// 画像より大きい指定は、画像全体になる(エラーにしない)。
    public static func resolve(_ r: PixelRect, imageWidth: Int, imageHeight: Int) throws -> (rect: PixelRect, clamped: Bool) {
        guard r.width >= 1, r.height >= 1, imageWidth >= 1, imageHeight >= 1 else { throw CropError.emptyRegion }
        // 巨大な値でも桁あふれしないよう、端は Int の範囲に丸めてから比べる
        let x1 = r.x.addingReportingOverflow(r.width)
        let y1 = r.y.addingReportingOverflow(r.height)
        let right = x1.overflow ? Int.max : x1.partialValue
        let bottom = y1.overflow ? Int.max : y1.partialValue
        let l = max(r.x, 0), t = max(r.y, 0)
        let rr = min(right, imageWidth), bb = min(bottom, imageHeight)
        guard rr > l, bb > t else { throw CropError.outOfBounds }
        let out = PixelRect(x: l, y: t, width: rr - l, height: bb - t)
        return (out, out != r)
    }

    /// 表示用の `Crop`(各辺の割合)を、画像のピクセル範囲に直す。インスペクタの crop を初期値にするときに使う。
    /// 割合が空(全部 0)なら画像全体。最低 1×1 は残す。
    public static func pixelRect(from crop: Crop, imageWidth w: Int, imageHeight h: Int) -> PixelRect {
        let c = crop.normalized
        let l = Int((c.l * Double(w)).rounded()), t = Int((c.t * Double(h)).rounded())
        // 右端・下端は Renderer.cropped と同じ round(w - r·w)(r·w がちょうど .5 のときの 1px のずれを防ぐ)
        let right = Int((Double(w) - c.r * Double(w)).rounded()), bottom = Int((Double(h) - c.b * Double(h)).rounded())
        return PixelRect(x: l, y: t, width: max(1, right - l), height: max(1, bottom - t))
    }

    /// 切り抜いた画像を作る(元の画像は変えない)。
    public static func crop(_ image: CGImage, to rect: PixelRect) throws -> (image: CGImage, rect: PixelRect, clamped: Bool) {
        let (r, clamped) = try resolve(rect, imageWidth: image.width, imageHeight: image.height)
        let cg = CGRect(x: r.x, y: r.y, width: r.width, height: r.height)
        guard let out = image.cropping(to: cg) else { throw CropError.cannotCrop }
        return (out, r, clamped)
    }

    /// 画像の大きさ(ピクセル)。読めなければ nil。画像全体を読み込まずにヘッダーだけ見る。
    public static func imageSize(at url: URL) -> (width: Int, height: Int)? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = (p[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let h = (p[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue, w > 0, h > 0 else { return nil }
        return (w, h)
    }

    public static func loadImage(at url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(src) > 0 else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    /// 出力ファイル名 `<元の名前>_crop_<x>_<y>_<幅>x<高さ>.<拡張子>`(`directory` に同名があれば `-2`, `-3`… を付けて上書きしない)。
    public static func outputURL(source: URL, rect: PixelRect, format: StillFormat, in directory: URL) -> URL {
        let stem = source.deletingPathExtension().lastPathComponent
        let base = "\(stem)_crop_\(rect.x)_\(rect.y)_\(rect.width)x\(rect.height)"
        let fm = FileManager.default
        var url = directory.appendingPathComponent(base + "." + format.fileExtension)
        var n = 2
        while fm.fileExists(atPath: url.path) {
            url = directory.appendingPathComponent("\(base)-\(n)." + format.fileExtension)
            n += 1
        }
        return url
    }

    /// 元の画像ファイルを読んで切り抜き、`directory` に書き出す(フォルダが無ければ作る)。
    /// 書き込みは一時ファイル経由(途中で失敗しても壊れた画像を最終パスに残さない)。`writer` はテストで失敗を注入するために差し替える。
    public static func export(source: URL, rect: PixelRect, format: StillFormat, to directory: URL,
                              writer: (CGImage, StillFormat, URL) throws -> Void = { try StillExporter.writeImage($0, format: $1, to: $2) }) throws -> Result {
        guard let image = loadImage(at: source) else { throw CropError.cannotLoad }
        let cropped = try crop(image, to: rect)
        do { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        catch { throw CropError.cannotWrite }
        let url = outputURL(source: source, rect: cropped.rect, format: format, in: directory)
        let fm = FileManager.default
        let part = directory.appendingPathComponent(".part-\(UUID().uuidString).\(format.fileExtension)")
        do { try writer(cropped.image, format, part); try fm.moveItem(at: part, to: url) }
        catch {
            try? fm.removeItem(at: part)
            throw CropError.cannotWrite
        }
        return Result(url: url, rect: cropped.rect, clamped: cropped.clamped)
    }
}
