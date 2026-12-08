import SwiftUI
import MovieCutCore

/// 出力 ▸ サムネイルを作成…: 元コマ → 大きさ → 文字 → 書き出し。
struct ThumbnailMakerSheet: View {
    @ObservedObject var model: ProjectModel
    /// 背景で描いたプレビュー。body では描かず、入力が変わったときだけ作り直す(BC11-07)。
    @State private var preview: CGImage?

    private var s: ThumbnailMakerSession { model.thumbnailMaker ?? ThumbnailMakerSession(time: 0) }
    private func bind<T>(_ kp: WritableKeyPath<ThumbnailMakerSession, T>) -> Binding<T> {
        Binding(get: { s[keyPath: kp] }, set: { model.thumbnailMaker?[keyPath: kp] = $0 })
    }
    private var color: Binding<Color> {
        Binding(get: { Color(nsColor: NSColor(cgColor: parseHexColor(s.colorHex) ?? .white) ?? .white) },
                set: { c in
                    let n = NSColor(c).usingColorSpace(.sRGB) ?? .white
                    model.thumbnailMaker?.colorHex = String(format: "#%02x%02x%02x", Int(n.redComponent * 255 + 0.5), Int(n.greenComponent * 255 + 0.5), Int(n.blueComponent * 255 + 0.5))
                })
    }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                Text(L10n.t("サムネイルを作成")).font(.title3.bold())
                GroupBox(L10n.t("元のフレーム")) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(L10n.t("時刻(秒)"))
                            TextField("", value: Binding(get: { s.time }, set: { model.setThumbnailMakerTime($0) }), format: .number.precision(.fractionLength(2)))
                                .frame(width: 80)
                            Button(L10n.t("再生位置")) { model.setThumbnailMakerTime(model.currentTime) }
                            Button(L10n.t("候補を探す")) { model.findThumbnailMakerCandidates() }
                        }
                        if !s.candidates.isEmpty {
                            ScrollView(.horizontal) {
                                HStack {
                                    ForEach(Array(s.candidates.enumerated()), id: \.offset) { i, c in
                                        Button(String(format: "%d: %.2fs", i + 1, c.time)) { model.setThumbnailMakerTime(c.time) }
                                    }
                                }
                            }
                        }
                    }.padding(4)
                }
                GroupBox(L10n.t("サイズ")) {
                    VStack(alignment: .leading, spacing: 6) {
                        Picker("", selection: bind(\.size)) { ForEach(ThumbnailSize.allCases, id: \.self) { Text(L10n.t($0.title)).tag($0) } }
                            .pickerStyle(.radioGroup).labelsHidden()
                        Picker(L10n.t("合わないとき"), selection: bind(\.fit)) { ForEach(ThumbnailFit.allCases, id: \.self) { Text(L10n.t($0.title)).tag($0) } }
                    }.padding(4)
                }
                GroupBox(L10n.t("文字")) {
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle(L10n.t("文字を載せる"), isOn: bind(\.useText))
                        TextField(L10n.t("文字(改行で複数行)"), text: bind(\.text), axis: .vertical).lineLimit(1...3)
                        Picker(L10n.t("位置"), selection: bind(\.position)) { ForEach(ThumbnailTextPosition.allCases, id: \.self) { Text(L10n.t($0.title)).tag($0) } }.pickerStyle(.segmented)
                        HStack {
                            Text(L10n.t("大きさ"))
                            Slider(value: bind(\.sizeRatio), in: ThumbnailText.sizeRatioRange)
                        }
                        HStack {
                            ColorPicker(L10n.t("文字色"), selection: color)
                            Toggle(L10n.t("縁取り"), isOn: bind(\.outline))
                        }
                    }.padding(4)
                }
                HStack {
                    Picker(L10n.t("形式"), selection: bind(\.format)) { ForEach(StillFormat.allCases, id: \.self) { Text($0.title).tag($0) } }.frame(width: 160)
                    Spacer()
                    Button(L10n.t("キャンセル")) { model.thumbnailMaker = nil }.keyboardShortcut(.cancelAction)
                    Button(L10n.t("書き出す…")) { model.chooseAndExportMadeThumbnail() }.keyboardShortcut(.defaultAction)
                }
            }
            .frame(width: 380)
            VStack {
                if let img = preview {
                    Image(decorative: img, scale: 1).resizable().aspectRatio(contentMode: .fit)
                        .frame(width: 300, height: 340)
                        .border(Color.secondary.opacity(0.4))
                } else {
                    Text(L10n.t("プレビューを作れません")).foregroundStyle(.secondary).frame(width: 300, height: 340)
                }
                Text("\(s.size.width)×\(s.size.height)").font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .task(id: model.thumbnailMakerPreviewInput) {
            // 連続変化では最後の入力だけ描く(待っている間に入力が変わると task が取り消される)
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled else { return }
            let img = await model.thumbnailMakerPreviewInBackground()
            if !Task.isCancelled { preview = img }
        }
    }
}
