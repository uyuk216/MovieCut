import Foundation
import CoreImage

// MARK: - ミラー(境界の片側を、反対側へ鏡像で複写する)

/// ミラー(音MAD向け): 境界線の片側の絵を、反対側へ鏡像にして埋める。
/// - 方向(引数 `direction`、0〜3): 左→右(左側を右へ)・右→左・上→下(上側を下へ)・下→上。
/// - 分割位置(引数 `split`、0〜1): 境界の位置。左右は左端から、上下は上端からの割合。
/// 境界は画素の格子に丸める(`round(split × 幅 or 高さ)`、さらに bounds の原点が小数でも格子に丸める)ので、境界をまたいで画素単位で正確に対称になる。
/// 丸めた境界が端になり、残す側の絵が空になるとき(左→右・上→下の分割位置 0、右→左・下→上の分割位置 1 付近)は何もしない。
/// 鏡像側が元の絵より広くなる(分割位置が 0.5 から離れる)と、元の絵の外は端の画素を延ばして埋める。
public enum MirrorEffect {
    public enum Direction: Int, CaseIterable, Sendable {
        case leftToRight = 0, rightToLeft = 1, topToBottom = 2, bottomToTop = 3

        public var label: String {
            switch self {
            case .leftToRight: return "左→右"
            case .rightToLeft: return "右→左"
            case .topToBottom: return "上→下"
            case .bottomToTop: return "下→上"
            }
        }
        var isHorizontal: Bool { self == .leftToRight || self == .rightToLeft }
        /// 鏡像で埋める側が、座標の大きい側(CI 座標で右/上)か。左→右は右、下→上は上を埋める。
        var fillsHighSide: Bool { self == .leftToRight || self == .bottomToTop }
    }

    /// 引数の値から方向を作る。数でない・範囲外は左→右(範囲に収める)。
    public static func direction(value: Double) -> Direction {
        guard value.isFinite else { return .leftToRight }
        return Direction(rawValue: min(max(Int(value.rounded()), 0), 3)) ?? .leftToRight
    }

    /// 鏡像側が空(= 絵が変わらない)か。左→右・上→下は分割位置が端(1)、右→左・下→上は分割位置が 0。
    public static func isIdentity(direction value: Double, split: Double) -> Bool {
        let s = split.isFinite ? min(max(split, 0), 1) : 0.5
        switch direction(value: value) {
        case .leftToRight, .topToBottom: return s >= 1 - 1e-9
        case .rightToLeft, .bottomToTop: return s <= 1e-9
        }
    }

    public static func apply(_ image: CIImage, bounds: CGRect, direction: Direction, split: Double) -> CIImage {
        let rect = image.extent
        guard !rect.isInfinite, !rect.isEmpty, !bounds.isEmpty, !bounds.isInfinite else { return image }
        let s = split.isFinite ? min(max(split, 0), 1) : 0.5
        let src = image.clampedToExtent()
        let horizontal = direction.isHorizontal
        let length = horizontal ? bounds.width : bounds.height
        let offset = CGFloat((s * Double(length)).rounded())   // 境界までの画素数(画面の左端/上端から)
        // 残す側(左→右・上→下は端から境界まで、右→左・下→上は境界から反対の端まで)が空なら何もしない。
        let kept = (direction == .leftToRight || direction == .topToBottom) ? offset : CGFloat(length) - offset
        guard kept > 0 else { return image }
        // CI 座標(左下原点・y 上向き)での境界線。上下は上端(maxY)から数える。
        // bounds の原点は小数のことがある(Renderer が中心位置から作る)ので、境界線自体も画素の格子に丸める。
        // 軸が格子からずれると反転先が画素中心を外れ、補間で鏡像側がぼける。
        let line: CGFloat = (horizontal ? bounds.minX + offset : bounds.maxY - offset).rounded()
        // x' = 2·line − x(上下は y)の反転。整数の境界なら画素 p は画素 2·line − 1 − p に写る。
        let flip: CGAffineTransform = horizontal
            ? CGAffineTransform(translationX: 2 * line, y: 0).scaledBy(x: -1, y: 1)
            : CGAffineTransform(translationX: 0, y: 2 * line).scaledBy(x: 1, y: -1)
        let mirrored = src.transformed(by: flip)
        // 鏡像で埋める側(絵の外へは出さない)。残す側はそのまま下に敷く。
        let filled: CGRect
        switch (horizontal, direction.fillsHighSide) {
        case (true, true): filled = CGRect(x: line, y: rect.minY, width: max(0, rect.maxX - line), height: rect.height)
        case (true, false): filled = CGRect(x: rect.minX, y: rect.minY, width: max(0, line - rect.minX), height: rect.height)
        case (false, true): filled = CGRect(x: rect.minX, y: line, width: rect.width, height: max(0, rect.maxY - line))
        case (false, false): filled = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: max(0, line - rect.minY))
        }
        guard !filled.isEmpty else { return image }
        return mirrored.cropped(to: filled).composited(over: src.cropped(to: rect)).cropped(to: rect)
    }
}
