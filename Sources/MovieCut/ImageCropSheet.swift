import SwiftUI
import MovieCutCore

/// クリップ ▸ 画像を切り抜いて素材にする…(X1)。数値(x / y / 幅 / 高さ。元画像のピクセル、左上が原点)で範囲を決める。
struct ImageCropSheet: View {
    @ObservedObject var model: ProjectModel
    @State private var x = 0
    @State private var y = 0
    @State private var width = 1
    @State private var height = 1
    @State private var format: StillFormat = .png

    private var size: (width: Int, height: Int) { model.imageCropSize }
    private var rect: ImageCrop.PixelRect { .init(x: x, y: y, width: width, height: height) }
    private var resolved: (rect: ImageCrop.PixelRect, clamped: Bool)? { try? ImageCrop.resolve(rect, imageWidth: size.width, imageHeight: size.height) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.t("画像を切り抜いて素材にする")).font(.headline)
            Text(L10n.t("選んだ画像の一部を切り出して、新しい画像ファイルとして素材に取り込みます。クリップの見た目だけを切る「切り抜き(トリミング)」とは別で、元の画像もクリップも変わりません。"))
                .font(.callout).foregroundStyle(.secondary)
            if let name = model.imageCropSource?.lastPathComponent {
                Text(String(format: L10n.t("元の画像: %@（%d × %d ピクセル）"), name, size.width, size.height)).font(.callout)
            }
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                GridRow { field("x（左から）", $x); field("y（上から）", $y) }
                GridRow { field("幅", $width); field("高さ", $height) }
            }
            Picker(L10n.t("形式"), selection: $format) {
                ForEach(StillFormat.allCases, id: \.self) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented).frame(width: 220)
            HStack {
                Button(L10n.t("画像全体")) { set(.init(x: 0, y: 0, width: size.width, height: size.height)) }
                if let i = model.imageCropInitial { Button(L10n.t("クリップの表示範囲")) { set(i) } }
            }
            Group {
                if let resolved {
                    Text(String(format: L10n.t("切り出す範囲: x %d, y %d, %d × %d"), resolved.rect.x, resolved.rect.y, resolved.rect.width, resolved.rect.height)
                         + (resolved.clamped ? L10n.t("（画像からはみ出す分は切り詰めます）") : ""))
                } else {
                    Text(width < 1 || height < 1 ? L10n.t("幅と高さは 1 以上にしてください。") : L10n.t("範囲が画像の外です。")).foregroundStyle(.orange)
                }
            }.font(.callout)
            HStack {
                Spacer()
                Button(L10n.t("キャンセル")) { model.showImageCropSheet = false }.keyboardShortcut(.cancelAction)
                Button(L10n.t("切り抜いて取り込む")) { commit() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(resolved == nil)
            }
        }
        .padding(20).frame(width: 460)
        .onAppear { set(Self.initialRect(initial: model.imageCropInitial, size: size)) }
    }

    private func field(_ label: String, _ value: Binding<Int>) -> some View {
        HStack {
            Text(L10n.t(label)).frame(width: 80, alignment: .trailing)
            TextField("", value: value, format: .number).textFieldStyle(.roundedBorder).frame(width: 90).multilineTextAlignment(.trailing)
        }
    }

    /// 開いたときの範囲。クリップに表示範囲があればそれ、無ければ画像全体(1×1 のまま確定されないように)。
    static func initialRect(initial: ImageCrop.PixelRect?, size: (width: Int, height: Int)) -> ImageCrop.PixelRect {
        initial ?? .init(x: 0, y: 0, width: max(1, size.width), height: max(1, size.height))
    }

    private func set(_ r: ImageCrop.PixelRect) { x = r.x; y = r.y; width = r.width; height = r.height }

    private func commit() {
        guard let src = model.imageCropSource else { return }
        if model.applyImageCrop(source: src, rect: rect, format: format) { model.showImageCropSheet = false }
    }
}
