import Foundation
import CoreGraphics

/// 素材が見つからないクリップの表示(プレビューの代わりの札・タイムラインの赤い斜線)。画面に依存しない判断と配置。
public enum MissingMediaPlaceholder {
    public static let title = "メディアが見つかりません"
    public static let timelineHelp = "メディアが見つかりません。素材の場所を再指定してください(ファイル ▸ 素材の場所を再指定…)"
    /// 札の色(暗い赤)・縁・文字。
    public static let cardHex = "#5a1010"
    public static let borderHex = "#c43a3a"
    public static let textHex = "#ffffff"

    /// 札の配置(左上原点・ピクセル)。キャンバスの中央に置く。
    public struct Layout: Equatable {
        public var card: CGRect
        public var titleSize: Double
        public var nameSize: Double
        public var titleY: Double
        public var nameY: Double
        public var nameText: String
    }

    public static func layout(canvasWidth W: Double, canvasHeight H: Double, fileName: String, centerX: Double = 0.5, centerY: Double = 0.5) -> Layout {
        let cw = W * 0.62, ch = H * 0.34
        let cx = W * centerX, cy = H * centerY
        let card = CGRect(x: cx - cw / 2, y: cy - ch / 2, width: cw, height: ch)
        let titleSize = max(8, H * 0.055), nameSize = max(6, H * 0.04)
        return Layout(card: card, titleSize: titleSize, nameSize: nameSize,
                      titleY: cy - ch * 0.12, nameY: cy + ch * 0.2, nameText: shortName(fileName, limit: 32))
    }

    /// 長いファイル名は真ん中を省く(拡張子を残す)。
    public static func shortName(_ name: String, limit: Int) -> String {
        guard name.count > limit, limit > 4 else { return name }
        let head = (limit - 1) * 2 / 3, tail = limit - 1 - head
        return String(name.prefix(head)) + "…" + String(name.suffix(tail))
    }

    /// 札を描く(左上原点の ctx)。文字は呼び出し側が `drawText` で重ねる。
    public static func drawCard(_ l: Layout, in ctx: CGContext) {
        guard let fill = parseHexColor(cardHex), let border = parseHexColor(borderHex) else { return }
        ctx.saveGState()
        let r = min(l.card.width, l.card.height) * 0.06
        let path = CGPath(roundedRect: l.card, cornerWidth: r, cornerHeight: r, transform: nil)
        ctx.setFillColor(fill)
        ctx.addPath(path); ctx.fillPath()
        ctx.setStrokeColor(border)
        ctx.setLineWidth(max(2, l.card.height * 0.02))
        ctx.addPath(path); ctx.strokePath()
        ctx.restoreGState()
    }

    /// 素材が見つからないクリップか(`src` が空のものは数えない)。
    public static func isMissing(_ c: Clip, exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> Bool {
        guard let src = c.src, !src.isEmpty else { return false }
        return !exists(src)
    }

    /// 区間 [start, end) にかかる、素材が見つからないクリップのファイル名一覧(ライン8 B-1)。
    /// 書き出し前に検出して失敗させるために使う。対象はレンダラーが実際に描く条件に
    /// そろえる: 隠しトラックは除く、無効化されたクリップは除く。compound／scene は
    /// 中身の子クリップを再帰的に見る(プレビューでは中身にも札が出るため。子クリップの
    /// 時刻は親の時間軸へ変換する)。循環・深さの上限はレンダラーと同じ。
    /// 音声系(audio／voice)は対象外: 欠落しても映像は黒くならず、聞こえるかどうかは
    /// ミックス側の可聴判定(ミュート・ソロ・ルーティング)で決まるため、ここで一律に
    /// 失敗させると聞こえない素材で書き出しが止まる。重複は素材のパス単位で除く。
    public static func missingFileNames(in project: Project, from start: Double, to end: Double,
                                         exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> [String] {
        var names: [String] = []
        var seen: Set<String> = []
        scan(project: project, tracks: project.tracks, from: start, to: end, stack: [], exists: exists) { src in
            if seen.insert(src).inserted { names.append((src as NSString).lastPathComponent) }
        }
        return names
    }

    private static func scan(project: Project, tracks: [Track], from start: Double, to end: Double,
                             stack: [String], exists: (String) -> Bool, add: (String) -> Void) {
        for track in tracks where !track.isHidden {
            for c in track.clips where !c.isDisabled && c.start < end && c.start + c.duration > start {
                switch c.type {
                case .audio, .voice:
                    continue
                case .compound:
                    guard let kids = c.tracks, !kids.isEmpty,
                          !stack.contains(c.id), stack.count < CompoundEditing.maxDepth else { continue }
                    // 子は親クリップの区間の中でしか描かれないので、走査範囲を親の区間で切る
                    let lo = max(start, c.start), hi = min(end, c.start + c.duration)
                    guard lo < hi else { continue }
                    scan(project: project, tracks: kids,
                         from: lo - c.start + c.offset, to: hi - c.start + c.offset,
                         stack: stack + [c.id], exists: exists, add: add)
                case .scene:
                    guard let sid = c.sceneId, let scene = project.scene(withId: sid), !scene.tracks.isEmpty else { continue }
                    let key = "scene:\(sid)"
                    guard !stack.contains(key), stack.count < SceneEditing.maxDepth else { continue }
                    let lo = max(start, c.start), hi = min(end, c.start + c.duration)
                    guard lo < hi else { continue }
                    scan(project: project, tracks: scene.tracks,
                         from: lo - c.start + c.offset, to: hi - c.start + c.offset,
                         stack: stack + [key], exists: exists, add: add)
                default:
                    if isMissing(c, exists: exists), let src = c.src { add(src) }
                }
            }
        }
    }

    /// タイムラインのクリップの印。素材が無ければ赤い斜線と ⚠ とヘルプ文。細いクリップでは ⚠ を出さない。
    public struct TimelineMark: Equatable {
        public var hatch: Bool
        public var showsBadge: Bool
        public var help: String
    }

    public static func timelineMark(for c: Clip, width: Double, exists: (String) -> Bool) -> TimelineMark? {
        guard isMissing(c, exists: exists) else { return nil }
        return TimelineMark(hatch: width >= 2, showsBadge: width >= 22, help: timelineHelp)
    }
}
