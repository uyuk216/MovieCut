import CoreGraphics
import CoreVideo

/// 動画フレームの色空間の正規化(ライン8 M-1)。
///
/// デコード済みフレーム(BGRA)のバイト列は既に正しい RGB 値になっている。ところが
/// BT.601 タグ付き素材では、取り出した CGImage に NTSC／PAL 系の ICC 色空間が付き、
/// そのまま描くと描画側がその色空間から sRGB へ変換して色がずれる(実測: 601 素材の
/// 緑 (0,253,0) が (63,251,0) になる。赤・青・マゼンタ・シアンも同様)。
/// 対策として、素材の色タグが BT.601 のフレームだけ、バイト列はそのままに色空間を
/// sRGB に付け替えた CGImage を作り直して再変換を止める。
///
/// 付け替えるかどうかの判定は色タグ(YCbCr 行列・原色)で行う。CGImage の色空間の
/// 名前では判定しない: ICC 色空間は P3／BT.2020 のものも名前が nil で、名前の有無では
/// 601 系と区別できないため(精査 R1 の実測で確認)。BT.709／P3／BT.2020 のフレームには
/// 触らない。無タグ素材はデコード側(AVFoundation)の既定判定に従い、対象にしない。
enum FrameColorSpace {
    /// 色タグから BT.601 素材かどうかを判定する。行列タグがあればそれで決める。
    /// 行列タグが無い場合は、原色タグが 601 系(SMPTE-C／EBU)のときだけ 601 とみなす。
    static func isBT601(matrix: String?, primaries: String?) -> Bool {
        if let matrix { return matrix == "ITU_R_601_4" }
        guard let primaries else { return false }
        return primaries == "SMPTE_C" || primaries == "EBU_3213"
    }

    /// BT.601 タグ付きフレームの色空間を sRGB に付け替える。それ以外はそのまま返す。
    static func normalized(_ img: CGImage, sourceTaggedBT601: Bool) -> CGImage {
        guard sourceTaggedBT601 else { return img }
        // 念のため: sRGB／709 の名前あり色空間が付いているものは触らない
        if let name = img.colorSpace?.name as String?,
           name == (CGColorSpace.sRGB as String) || name.contains("709") { return img }
        guard let provider = img.dataProvider, let data = provider.data,
              let copy = CGDataProvider(data: data) else { return img }
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        // まず元の画素形式のまま色空間だけ付け替える
        if let rebuilt = CGImage(width: img.width, height: img.height,
                                 bitsPerComponent: img.bitsPerComponent, bitsPerPixel: img.bitsPerPixel,
                                 bytesPerRow: img.bytesPerRow, space: space,
                                 bitmapInfo: img.bitmapInfo, provider: copy,
                                 decode: img.decode, shouldInterpolate: img.shouldInterpolate,
                                 intent: img.renderingIntent) {
            return rebuilt
        }
        // ピクセルバッファ由来の画像は元の形式のままでは作り直せないことがある
        // (実測)。その場合は 32bit BGRA の標準形で作る(バイト列の並びは同じ)。
        // 8bit×4 成分でない形式(10bit 等)は対象にしない(精査 R2)。
        // バイト順が BGRA(32Little)でないものも、並びの前提が崩れるので対象にしない(再精査 Q4)。
        guard img.bitsPerPixel == 32, img.bitsPerComponent == 8,
              (img.bitmapInfo.rawValue & CGBitmapInfo.byteOrderMask.rawValue) == CGBitmapInfo.byteOrder32Little.rawValue
        else { return img }
        // アルファの扱いは元に合わせる: アルファ無しの形式なら「アルファを無視する」形にする
        let origAlpha = CGImageAlphaInfo(rawValue: img.bitmapInfo.rawValue & CGBitmapInfo.alphaInfoMask.rawValue) ?? .premultipliedFirst
        let alpha: CGImageAlphaInfo = (origAlpha == .none || origAlpha == .noneSkipFirst || origAlpha == .noneSkipLast) ? .noneSkipFirst : .premultipliedFirst
        let info = CGBitmapInfo(rawValue: alpha.rawValue
                                | CGBitmapInfo.byteOrder32Little.rawValue)
        return CGImage(width: img.width, height: img.height,
                       bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: img.bytesPerRow, space: space,
                       bitmapInfo: info, provider: copy,
                       decode: nil, shouldInterpolate: img.shouldInterpolate,
                       intent: img.renderingIntent) ?? img
    }

    /// ピクセルバッファの色タグから BT.601 かどうかを判定する(VTCreate の呼び出し側用)。
    static func bufferTaggedBT601(_ pb: CVPixelBuffer) -> Bool {
        let matrix = CVBufferGetAttachment(pb, kCVImageBufferYCbCrMatrixKey, nil)?.takeUnretainedValue() as? String
        let primaries = CVBufferGetAttachment(pb, kCVImageBufferColorPrimariesKey, nil)?.takeUnretainedValue() as? String
        return isBT601(matrix: matrix, primaries: primaries)
    }
}
