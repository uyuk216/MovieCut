import Foundation

// MARK: - 別ウインドウのフレームを、見えている画面の中へ収める

/// 画面座標の矩形(AppKit と同じ、左下原点・上が正)。UI を持たない純粋な値。
public struct DockScreenRect: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }

    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
    public var area: Double { max(0, width) * max(0, height) }

    /// 重なり(端だけ接しているものは重なり無しとして nil)。
    public func intersection(_ other: DockScreenRect) -> DockScreenRect? {
        let nx = max(x, other.x), ny = max(y, other.y)
        let w = min(maxX, other.maxX) - nx, h = min(maxY, other.maxY) - ny
        guard w > 0, h > 0 else { return nil }
        return DockScreenRect(x: nx, y: ny, width: w, height: h)
    }
}

/// 別ウインドウに出したパネルのフレームが、今の画面配置では見えない場所を指していたときに、メイン画面の中へ収め直す判定。
///
/// 保存されたフレームは、保存したときのディスプレイ配置の座標のまま戻ってくる。ディスプレイを回転させたり
/// つなぎ直したりすると、その座標はどの画面にも無い場所を指すことがある。そういうフレームをそのまま使うと、
/// ウインドウが画面の外に開いて「パネルが消えた」ように見え、戻すボタンもそのウインドウの中なので手が届かない。
/// 開く前にここで判定し、十分見えていないものだけメイン画面の中へ収める(十分見えているものは一切触らない)。
public enum DockFrameFit {
    /// タイトルバーとみなす、上端の帯の高さ。
    public static let titleBarHeight: Double = 28
    /// 「十分見えている」とする割合(面積・タイトルバーの横幅の両方に使う)。
    public static let visibleFraction: Double = 0.5

    /// `frame` が `visibleFrames`(各画面の visibleFrame)のどこかに十分入っているか。
    /// 面積の半分以上が見えていて、かつタイトルバーの帯の横幅の半分以上が見えているときに true。
    public static func isSufficientlyVisible(_ frame: DockScreenRect, visibleFrames: [DockScreenRect]) -> Bool {
        guard frame.width > 0, frame.height > 0, !visibleFrames.isEmpty else { return false }
        var visibleArea: Double = 0
        var titleVisibleWidth: Double = 0
        let title = DockScreenRect(x: frame.x, y: frame.maxY - min(titleBarHeight, frame.height),
                                   width: frame.width, height: min(titleBarHeight, frame.height))
        for v in visibleFrames {
            if let i = frame.intersection(v) { visibleArea += i.area }
            if let i = title.intersection(v) { titleVisibleWidth += i.width }
        }
        return visibleArea >= frame.area * visibleFraction
            && titleVisibleWidth >= frame.width * visibleFraction
    }

    /// 十分見えていれば `frame` をそのまま返す。そうでなければ `mainVisible` の中へ収めた矩形を返す。
    /// 大きさはメイン画面に収まるよう切り詰め、位置は元の位置を保ちつつ内側へ寄せる
    /// (メイン画面と全く重なっていないときは中央)。
    public static func fitted(_ frame: DockScreenRect, visibleFrames: [DockScreenRect], mainVisible: DockScreenRect) -> DockScreenRect {
        if isSufficientlyVisible(frame, visibleFrames: visibleFrames) { return frame }
        let w = min(max(frame.width, 0), mainVisible.width)
        let h = min(max(frame.height, 0), mainVisible.height)
        guard w > 0, h > 0, mainVisible.width > 0, mainVisible.height > 0 else { return frame }
        let x: Double, y: Double
        if frame.intersection(mainVisible) == nil {
            x = mainVisible.x + (mainVisible.width - w) / 2
            y = mainVisible.y + (mainVisible.height - h) / 2
        } else {
            x = min(max(frame.x, mainVisible.x), mainVisible.maxX - w)
            y = min(max(frame.y, mainVisible.y), mainVisible.maxY - h)
        }
        return DockScreenRect(x: x, y: y, width: w, height: h)
    }
}
