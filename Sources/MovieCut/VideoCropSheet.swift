import SwiftUI
import MovieCutCore

/// クリップ ▸ 動画の区間を切り出して素材にする…(X2)。素材(ソース)の開始・終了を秒の数値で決める。
struct VideoCropSheet: View {
    @ObservedObject var model: ProjectModel
    @State private var start = 0.0
    @State private var end = 1.0
    @State private var cropping = false

    private var total: Double { model.videoCropSourceDuration }
    private var resolved: Result<(start: Double, end: Double, clamped: Bool), VideoCrop.CropError> {
        do { return .success(try VideoCrop.resolve(start: start, end: end, sourceDuration: total)) }
        catch { return .failure(error as? VideoCrop.CropError ?? .invalidRange) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.t("動画の区間を切り出して素材にする")).font(.headline)
            Text(L10n.t("選んだ動画の素材ファイルから指定した区間だけを取り出し、新しい動画ファイルとして素材に取り込みます。エフェクト・速度・逆再生・他のレイヤーは入りません。クリップも元の素材も変わりません。"))
                .font(.callout).foregroundStyle(.secondary)
            if let name = model.videoCropSource?.lastPathComponent {
                Text(String(format: L10n.t("元の動画: %@（長さ %.2f 秒）"), name, total)).font(.callout)
            }
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                GridRow { field("開始（秒）", $start); field("終了（秒）", $end) }
            }
            HStack {
                Button(L10n.t("素材全体")) { set(0, total) }
                if let i = model.videoCropInitial { Button(L10n.t("クリップのトリム範囲")) { set(i.start, i.end) } }
            }
            Group {
                switch resolved {
                case .success(let r):
                    Text(String(format: L10n.t("切り出す区間: %.3f〜%.3f 秒（%.3f 秒）"), r.start, r.end, r.end - r.start)
                         + (r.clamped ? L10n.t("（素材からはみ出す分は切り詰めます）") : ""))
                case .failure(let e):
                    Text(e.errorDescription ?? "").foregroundStyle(.orange)
                }
            }.font(.callout)
            Text(L10n.t("再エンコードなしで切り出しても、アプリ内では開始位置が保たれます。編集リストを無視するプレーヤーでは、頭に数コマ余分に見えることがあります。")).font(.caption).foregroundStyle(.secondary)
            if let why = model.videoCropFailure {
                Text(why).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button(L10n.t("キャンセル")) { model.showVideoCropSheet = false }.keyboardShortcut(.cancelAction)
                Button(L10n.t("切り出して取り込む")) { commit() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(cropping || { if case .failure = resolved { return true } else { return false } }())
            }
        }
        .padding(20).frame(width: 480)
        .onAppear { if let i = model.videoCropInitial { set(i.start, i.end) } }
    }

    private func field(_ label: String, _ value: Binding<Double>) -> some View {
        HStack {
            Text(L10n.t(label)).frame(width: 90, alignment: .trailing)
            TextField("", value: value, format: .number.precision(.fractionLength(0...3))).textFieldStyle(.roundedBorder).frame(width: 100).multilineTextAlignment(.trailing)
        }
    }

    private func set(_ s: Double, _ e: Double) { start = s; end = e }

    private func commit() {
        // 実行中は再入させない(二度押しで切り出しが並行して 2 回走り、素材と Undo が二重になる)
        guard !cropping, let src = model.videoCropSource else { return }
        cropping = true
        let s = start, e = end
        Task { @MainActor in
            defer { cropping = false }
            if await model.applyVideoCrop(source: src, start: s, end: e) { model.showVideoCropSheet = false }
        }
    }
}
