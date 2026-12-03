import Foundation
import MovieCutCore

/// 音MAD 向け(X1): 静止画クリップの一部を切り出して、新しい画像素材として素材リストに取り込む(メニュー・シートが呼ぶ)。
/// 計算と書き出しは `ImageCrop`(Core)。ここは対象の解決・Undo(1 操作 = 1 回)・状態表示だけ。
/// クリップの表示だけを切る `Clip.crop` とは別物で、クリップは書き換えない(素材リストへ足すだけ)。
extension ProjectModel {
    static let imageCropUndoName = "画像の切り抜き"

    /// 切り抜きの対象にできる静止画クリップ(1 つだけ選んでいて、画像で、素材がある)。
    var imageCropTarget: Clip? {
        guard selectedClipIDs.count <= 1, let c = selectedClip, c.type == .image, let s = c.src, !s.isEmpty else { return nil }
        return c
    }

    func openImageCropSheet() {
        guard !isLocked, let c = imageCropTarget, let src = c.src else { return }
        let path = MediaResolver.resolve(src: src, projectDir: mirror.projectFolder) ?? src
        let url = URL(fileURLWithPath: path)
        guard let size = ImageCrop.imageSize(at: url) else {
            statusText = "画像を読み込めないので、切り抜けません（素材が見つかるか確認してください）"
            return
        }
        imageCropSource = url
        imageCropSize = size
        // 初期値: クリップに表示用の crop があればその範囲、無ければ画像全体
        imageCropInitial = ImageCrop.pixelRect(from: c.cropOrDefault, imageWidth: size.width, imageHeight: size.height)
        showImageCropSheet = true
    }

    /// 切り抜いて書き出し、素材リストへ取り込む。取り込みは 1 回の Undo(ファイルは残る)。成功したら true。
    @discardableResult
    func applyImageCrop(source: URL, rect: ImageCrop.PixelRect, format: StillFormat, directory: URL? = nil,
                        registerEdit: ((String, (inout Project) -> Void) -> Bool)? = nil) -> Bool {   // registerEdit: テストで取り込みの失敗を注入する
        guard !isLocked else { return false }
        // ファイルを書く前に、`edit` がロックで断る条件(ロックされた複合クリップの中)を見る。断られてからではファイルだけ残る
        if !compoundPath.isEmpty, let root = scopeRoot, CompoundScope.ancestorLocked(root, path: compoundPath) {
            statusText = Self.lockedNotice
            return false
        }
        let r: ImageCrop.Result
        do {
            r = try ImageCrop.export(source: source, rect: rect, format: format, to: directory ?? DataLocations.current.imageCrops)
        } catch {
            statusText = (error as? LocalizedError)?.errorDescription ?? "画像を切り抜けませんでした"
            return false
        }
        let path = r.url.path
        // 同じパスが素材リストに登録済みなら register は何も足さず edit は false になるが、書き直しはできているので成功として扱う
        let changed = (registerEdit ?? { self.edit($0, $1) })(Self.imageCropUndoName, { UnusedMedia.register([path], in: &$0) })
        guard changed || project.mediaPool.contains(path) else {
            // 取り込めなかったなら、書いたファイルを残さない(X2 の区間切り抜きと同じ作法)
            try? FileManager.default.removeItem(at: r.url)
            return false
        }
        var msg = "\(r.url.lastPathComponent) を切り抜いて、素材に取り込みました（\(r.rect.width)×\(r.rect.height)）"
        if r.clamped { msg += "。範囲が画像からはみ出していたので、画像の中に収めました" }
        statusText = msg
        return true
    }
}
