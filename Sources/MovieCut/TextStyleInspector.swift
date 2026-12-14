import SwiftUI
import MovieCutCore

/// 文字クリップ(と字幕)の装飾・保存したスタイル・文字アニメーションの欄。計算は MovieCutCore、Undo はモデルに任せる。
/// 数値のスライダーは、ドラッグの間は Undo に積まず、離したときに 1 回だけ登録する。
struct TextStyleInspector: View {
    @ObservedObject var model: ProjectModel
    @ObservedObject var store: TextStyleStore
    let clipId: String
    /// 撮影・試験用: 折りたたまずに全部開く。
    static var expandAll = false

    @State private var showSave = false
    @State private var draftName = ""
    @State private var renamingId: String?
    /// 文字ごとの装飾: 足す対象の文字列の入力欄。
    @State private var draftSpanBase = ""

    private var clip: Clip? { model.clip(clipId) }
    private static let pct: (Double) -> String = { "\(Int(($0 * 100).rounded()))%" }
    private static let px: (Double) -> String = { "\(Int($0.rounded()))px" }

    var body: some View {
        if let c = clip {
            if c.type == .text { styleSection(c) }
            decorationSections(c)
            if c.type == .text { bubbleSection(c); animationSection(c); counterSection(c); valueRefSection(c) }
            else if c.type == .voice { animationSection(c) }
        }
    }

    // MARK: 吹き出し(B-2)

    @ViewBuilder private func bubbleSection(_ c: Clip) -> some View {
        InspectorSubsection("inspector.textStyle.balloon") {
        Toggle(L10n.t("吹き出しを付ける"), isOn: Binding(get: { c.bubble != nil }, set: { on in
            model.setBubble(on ? Bubble() : nil, name: on ? "吹き出しを付ける" : "吹き出しを外す", clipId: clipId)
        }))
        .toggleStyle(.checkbox).font(MCDesign.Font.callout).disabled(model.isLocked)
        if let b = c.bubble {
            VStack(alignment: .leading, spacing: 6) {
                InspectorField(label: L10n.t("形")) {
                    Picker("", selection: Binding(get: { b.shape }, set: { v in model.editBubble({ $0.shape = v }, name: "吹き出しの形の変更", clipId: clipId) })) {
                        Text(L10n.t("丸角")).tag("rounded"); Text(L10n.t("雲")).tag("cloud"); Text(L10n.t("四角")).tag("rect")
                    }
                    .pickerStyle(.segmented).labelsHidden()
                }
                ColorField(label: "塗り", hex: b.fill) { h in model.coalescedBubble({ $0.fill = h }, name: "吹き出しの塗りの変更", clipId: clipId) }
                ColorField(label: "縁の色", hex: b.stroke) { h in model.coalescedBubble({ $0.stroke = h }, name: "吹き出しの縁の色の変更", clipId: clipId) }
                LiveSlider(label: "縁の太さ（px）", key: nil, value: b.strokeWidth, range: 0...40, step: 1,
                           format: Self.px,
                           begin: { model.beginGesture() },
                           change: { v in model.liveClipProperty({ if $0.bubble != nil { $0.bubble?.strokeWidth = v } }, name: "吹き出しの縁の変更", clipId: clipId) },
                           end: { model.commitGesture("吹き出しの縁の変更") })
                Toggle(L10n.t("尾を付ける"), isOn: Binding(get: { b.tail }, set: { on in model.editBubble({ $0.tail = on }, name: "尾の切り替え", clipId: clipId) }))
                    .toggleStyle(.checkbox).font(MCDesign.Font.callout)
                if b.tail { bubbleTailControls(b) }
            }
            .padding(.leading, 10)
            .disabled(model.isLocked)
        }
        }
    }

    /// 尾の先: 画面上の点(正規化した x・y)か、キャラの位置(＋ずれ)。
    @ViewBuilder private func bubbleTailControls(_ b: Bubble) -> some View {
        InspectorField(label: L10n.t("尾の先")) {
            Picker("", selection: Binding(get: { b.tailChar == nil ? "point" : "char" }, set: { v in
                model.editBubble({ $0.tailChar = v == "char" ? model.project.characters.first?.id : nil }, name: "尾の先の変更", clipId: clipId)
            })) {
                Text(L10n.t("画面上の点")).tag("point"); Text(L10n.t("キャラ")).tag("char")
            }
            .pickerStyle(.segmented).labelsHidden()
        }
        if let cid = b.tailChar {
            InspectorField(label: L10n.t("キャラ")) {
                Picker("", selection: Binding(get: { cid }, set: { v in model.editBubble({ $0.tailChar = v }, name: "尾の先の変更", clipId: clipId) })) {
                    ForEach(model.project.characters, id: \.id) { Text($0.name).tag($0.id) }
                }
                .labelsHidden()
            }
            HStack(spacing: 10) {
                bubbleNum("ずれ・横", b.tailDX) { v in model.coalescedBubble({ $0.tailDX = v }, name: "尾の先のずれの変更", clipId: clipId) }
                bubbleNum("ずれ・縦", b.tailDY) { v in model.coalescedBubble({ $0.tailDY = v }, name: "尾の先のずれの変更", clipId: clipId) }
            }
        } else {
            HStack(spacing: 10) {
                bubbleNum("点・横", b.tailX) { v in model.coalescedBubble({ $0.tailX = v }, name: "尾の先の変更", clipId: clipId) }
                bubbleNum("点・縦", b.tailY) { v in model.coalescedBubble({ $0.tailY = v }, name: "尾の先の変更", clipId: clipId) }
            }
        }
    }

    private func bubbleNum(_ label: String, _ value: Double, _ set: @escaping (Double) -> Void) -> some View {
        InspectorField(label: label) {
            NumField(value: value, step: 0.01, decimals: 2, clamp: { min(2, max(-1, $0)) }, onCommit: set, onStep: set)
        }
    }

    // MARK: スタイル

    @ViewBuilder private func styleSection(_ c: Clip) -> some View {
        InspectorSubsection("inspector.textStyle.style") {
        HStack(spacing: 8) {
            Menu {
                ForEach(TextStyleLibrary.builtins.filter { !$0.id.hasPrefix(TextStyleLibrary.titlePrefix) }) { s in Button(s.name) { model.applyTextStyle(id: s.id, clipId: clipId) } }
                Divider()
                Menu(L10n.t("アニメ付きタイトル")) {
                    ForEach(TextStyleLibrary.animatedTitles) { s in Button(s.name) { model.applyTextStyle(id: s.id, clipId: clipId) } }
                }
                if !store.user.isEmpty {
                    Divider()
                    ForEach(store.user) { s in Button(s.name) { model.applyTextStyle(id: s.id, clipId: clipId) } }
                }
            } label: { Text(L10n.t("スタイルを適用")) }
                .menuStyle(.button).fixedSize().disabled(model.isLocked)
            Button(L10n.t("現在の見た目を保存…")) { draftName = ""; showSave = true }
                .disabled(model.isLocked)
            Spacer()
        }
        .controlSize(.small)
        if !store.user.isEmpty {
            HStack(spacing: 8) {
                Menu {
                    ForEach(store.user) { s in
                        Menu(s.name) {
                            Button(L10n.t("名前を変更…")) { draftName = s.name; renamingId = s.id }
                            Button(L10n.t("削除"), role: .destructive) { model.deleteTextStyle(id: s.id) }
                        }
                    }
                } label: { Text(L10n.t("保存したスタイルの管理")) }
                    .menuStyle(.button).fixedSize()
                Spacer()
            }
            .controlSize(.small)
        }
        Color.clear.frame(height: 0)
            .alert(L10n.t("スタイルの名前"), isPresented: $showSave) {
                TextField(L10n.t("名前"), text: $draftName)
                Button(L10n.t("保存")) { model.saveCurrentTextStyle(named: draftName, clipId: clipId) }
                Button(L10n.t("キャンセル"), role: .cancel) {}
            } message: { Text(L10n.t("色・縁・書体と、影や箱などの装飾を保存します。")) }
            .alert(L10n.t("名前を変更"), isPresented: Binding(get: { renamingId != nil }, set: { if !$0 { renamingId = nil } })) {
                TextField(L10n.t("名前"), text: $draftName)
                Button(L10n.t("変更")) { if let id = renamingId { model.renameTextStyle(id: id, to: draftName) }; renamingId = nil }
                Button(L10n.t("キャンセル"), role: .cancel) { renamingId = nil }
            }
        }
    }

    // MARK: 装飾

    private func edit(_ name: String, _ f: @escaping (inout TextStyle) -> Void) {
        model.setTextStyle(f, name: name, clipId: clipId)
    }

    private func slider(_ label: String, value: Double, range: ClosedRange<Double>, step: Double, format: @escaping (Double) -> String, name: String,
                        _ f: @escaping (inout TextStyle, Double) -> Void) -> some View {
        LiveSlider(label: label, key: nil, value: value, range: range, step: step, format: format,
                   begin: { model.beginGesture() },
                   change: { v in model.liveClipProperty({ _ = TextStyleEditing.update(&$0) { s in f(&s, v) } }, name: name, clipId: clipId) },
                   end: { model.commitGesture(name) })
    }

    private func color(_ label: String, hex: String, name: String, _ f: @escaping (inout TextStyle, String) -> Void) -> some View {
        ColorField(label: label, hex: hex) { h in model.coalescedTextStyle({ f(&$0, h) }, name: name, clipId: clipId) }
    }

    private func toggle(_ label: String, isOn: Bool, name: String, _ f: @escaping (inout TextStyle, Bool) -> Void) -> some View {
        Toggle(label, isOn: Binding(get: { isOn }, set: { on in edit(name) { f(&$0, on) } }))
            .toggleStyle(.checkbox).font(MCDesign.Font.callout).disabled(model.isLocked)
    }

    @ViewBuilder private func decorationSections(_ c: Clip) -> some View {
        let st = c.textStyle ?? TextStyle()
        InspectorSubsection("inspector.textStyle.decoration", title: c.type == .voice ? "字幕の装飾" : "装飾") {
        // 影
        toggle("影", isOn: st.shadow != nil, name: "影の変更") { $0.shadow = $1 ? TextStyle.Shadow() : nil }
        if let sh = st.shadow {
            VStack(alignment: .leading, spacing: 6) {
                color("影の色", hex: sh.color, name: "影の色の変更") { $0.shadow?.color = $1 }
                slider("横のずれ（px）", value: sh.dx, range: -100...100, step: 1, format: Self.px, name: "影の変更") { $0.shadow?.dx = $1 }
                slider("縦のずれ（px）", value: sh.dy, range: -100...100, step: 1, format: Self.px, name: "影の変更") { $0.shadow?.dy = $1 }
                slider("ぼかし（px）", value: sh.blur, range: 0...50, step: 1, format: Self.px, name: "影の変更") { $0.shadow?.blur = $1 }
                slider("濃さ", value: sh.opacity, range: 0...1, step: 0.01, format: Self.pct, name: "影の変更") { $0.shadow?.opacity = $1 }
            }
            .padding(.leading, 10)
        }
        // 縁取りの太さ(未設定 = 従来の 0.22)
        slider("縁取りの太さ（文字の大きさに対して）", value: st.outlineWidthOrDefault, range: TextStyle.outlineWidthRange, step: 0.01,
               format: { String(format: "%.2f", $0) }, name: "縁取りの太さの変更") {
            $0.outlineWidth = abs($1 - TextStyle.defaultOutlineWidth) < 0.001 ? nil : $1
        }
        // 外縁(縁取りのさらに外に、色の帯。1 段目 + 2 段目以降で多重縁取り)
        toggle("外側の縁（二重縁取り）", isOn: st.outer != nil, name: "外縁の変更") { $0.outer = $1 ? TextStyle.Outer() : nil; if !$1 { $0.outers = nil } }
        if let o = st.outer {
            VStack(alignment: .leading, spacing: 6) {
                color("縁の色", hex: o.color, name: "外縁の色の変更") { $0.outer?.color = $1 }
                slider("太さ（文字の大きさに対して）", value: o.widthOrDefault, range: 0...TextStyle.Outer.maxWidth, step: 0.01,
                       format: { String(format: "%.2f", $0) }, name: "外縁の変更") { $0.outer?.width = $1 }
                ForEach(Array((st.outers ?? []).enumerated()), id: \.offset) { i, ob in
                    Divider()
                    HStack {
                        Text(L10n.t("\(i + 2) 段目")).font(MCDesign.Font.callout)
                        Spacer()
                        Button(L10n.t("削除")) { edit("外縁の段の削除") { if $0.outers?.indices.contains(i) == true { $0.outers?.remove(at: i) } } }
                            .controlSize(.small).disabled(model.isLocked)
                    }
                    color("縁の色", hex: ob.color, name: "外縁の色の変更") { if $0.outers?.indices.contains(i) == true { $0.outers?[i].color = $1 } }
                    slider("太さ（文字の大きさに対して）", value: ob.widthOrDefault, range: 0...TextStyle.Outer.maxWidth, step: 0.01,
                           format: { String(format: "%.2f", $0) }, name: "外縁の変更") { if $0.outers?.indices.contains(i) == true { $0.outers?[i].width = $1 } }
                }
                if 1 + (st.outers?.count ?? 0) < 1 + TextStyle.maxOuters {
                    Button(L10n.t("段を追加")) { edit("外縁の段の追加") { $0.outers = ($0.outers ?? []) + [TextStyle.Outer(color: "#000000", width: 0.03)] } }
                        .controlSize(.small).disabled(model.isLocked)
                }
            }
            .padding(.leading, 10)
        }
        // 押し出し(立体シャドウ。向きへ文字の形を重ねて、斜めに伸びる影にする)
        toggle("押し出し（立体シャドウ）", isOn: st.extrude != nil, name: "押し出しの変更") { $0.extrude = $1 ? TextStyle.Extrude() : nil }
        if let e = st.extrude {
            VStack(alignment: .leading, spacing: 6) {
                color("押し出しの色", hex: e.color, name: "押し出しの色の変更") { $0.extrude?.color = $1 }
                slider("長さ（文字の大きさに対して）", value: e.lengthOrDefault, range: 0...TextStyle.Extrude.maxLength, step: 0.01,
                       format: { String(format: "%.2f", $0) }, name: "押し出しの変更") { $0.extrude?.length = $1 }
                slider("角度（°。0 = 右、90 = 下）", value: e.angle, range: -180...180, step: 1,
                       format: { "\(Int($0.rounded()))°" }, name: "押し出しの変更") { $0.extrude?.angle = $1 }
            }
            .padding(.leading, 10)
        }
        // 中点ストレッチ(基準点からの距離で字形を放射状に伸ばす。基準点は文字ブロック全体に対する割合)
        toggle("中点ストレッチ（基準点から放射状に伸ばす）", isOn: st.stretch != nil, name: "中点ストレッチの変更") { $0.stretch = $1 ? TextStyle.Stretch() : nil }
        if let sx = st.stretch {
            VStack(alignment: .leading, spacing: 6) {
                slider("基準点 横（0 = 左端、1 = 右端）", value: sx.anchorX, range: 0...1, step: 0.01, format: { String(format: "%.2f", $0) }, name: "中点ストレッチの変更") { $0.stretch?.anchorX = $1 }
                slider("基準点 縦（0 = 上端、1 = 下端）", value: sx.anchorY, range: 0...1, step: 0.01, format: { String(format: "%.2f", $0) }, name: "中点ストレッチの変更") { $0.stretch?.anchorY = $1 }
                slider("強さ（正で外へ伸び、負で縮む）", value: sx.strengthOrDefault, range: TextStyle.Stretch.strengthRange, step: 0.01, format: { String(format: "%.2f", $0) }, name: "中点ストレッチの変更") { $0.stretch?.strength = $1 }
            }
            .padding(.leading, 10)
        }
        // 文字ごとの装飾(本文の中の指定した文字列だけ、色・回転・拡大・傾けを変える)
        if c.type == .text { charDecorEditor(c) }
        // カラオケ字幕(文字クリップだけ。話している部分の色を、クリップの時間で増やす)
        if c.type == .text {
            toggle("カラオケ字幕（話した部分の色を変える）", isOn: st.highlight != nil, name: "カラオケ字幕の変更") { $0.highlight = $1 ? Highlight() : nil }
            if let h = st.highlight {
                VStack(alignment: .leading, spacing: 6) {
                    color("色", hex: h.colorOrDefault, name: "カラオケの色の変更") { $0.highlight?.color = $1 }
                    InspectorField(label: L10n.t("単位")) {
                        Picker("", selection: Binding(get: { h.isWordMode ? "word" : "char" }, set: { v in edit("カラオケの単位の変更") { $0.highlight?.mode = v } })) {
                            Text(L10n.t("1 文字")).tag("char"); Text(L10n.t("単語")).tag("word")
                        }
                        .pickerStyle(.segmented).labelsHidden()
                    }
                }
                .padding(.leading, 10)
                .disabled(model.isLocked)
            }
        }
        // 箱
        toggle("文字の後ろに箱", isOn: st.box != nil, name: "箱の変更") { $0.box = $1 ? TextStyle.Box() : nil }
        if let b = st.box {
            VStack(alignment: .leading, spacing: 6) {
                color("箱の色", hex: b.color, name: "箱の色の変更") { $0.box?.color = $1 }
                slider("濃さ", value: b.opacity, range: 0...1, step: 0.01, format: Self.pct, name: "箱の変更") { $0.box?.opacity = $1 }
                slider("左右の余白（px）", value: b.paddingX, range: 0...200, step: 1, format: Self.px, name: "箱の変更") { $0.box?.paddingX = $1 }
                slider("上下の余白（px）", value: b.paddingY, range: 0...200, step: 1, format: Self.px, name: "箱の変更") { $0.box?.paddingY = $1 }
                slider("角の丸み（px）", value: b.cornerRadius, range: 0...100, step: 1, format: Self.px, name: "箱の変更") { $0.box?.cornerRadius = $1 }
                toggle("行ごとの帯（各行の文字幅に合わせる）", isOn: b.perLineOrDefault, name: "箱の変更") { $0.box?.perLine = $1 ? true : nil }
            }
            .padding(.leading, 10)
        }
        // グラデーション
        toggle("グラデーションの塗り", isOn: st.gradient != nil, name: "グラデーションの変更") { $0.gradient = $1 ? TextStyle.Gradient() : nil }
        if let g = st.gradient {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 10) {
                    color("色 1", hex: g.color1, name: "グラデーションの色の変更") { $0.gradient?.color1 = $1 }
                    color("色 2", hex: g.color2, name: "グラデーションの色の変更") { $0.gradient?.color2 = $1 }
                }
                slider("角度（°）", value: g.angle, range: -180...180, step: 1, format: { "\(Int($0.rounded()))°" }, name: "グラデーションの変更") { $0.gradient?.angle = $1 }
            }
            .padding(.leading, 10)
        }
        // 字間・行間・揃え・太さ・太字・斜体
        slider("字間（px）", value: st.letterSpacingOrDefault, range: -20...60, step: 1, format: Self.px, name: "字間の変更") { $0.letterSpacing = $1 == 0 ? nil : $1 }
        slider("行間（倍）", value: st.lineHeightOrDefault, range: 0.8...2.5, step: 0.05, format: { String(format: "%.2f", $0) }, name: "行間の変更") {
            $0.lineHeight = abs($1 - TextStyle.defaultLineHeight) < 0.001 ? nil : $1
        }
        InspectorField(label: L10n.t("揃え")) {
            Picker("", selection: Binding(get: { st.alignOrDefault }, set: { a in edit("文字の揃えの変更") { $0.align = a == .center ? nil : a.rawValue } })) {
                ForEach(TextStyle.Align.allCases, id: \.rawValue) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
        }
        toggle("縦書き（右の列から左へ）", isOn: st.verticalOrDefault, name: "縦書きの変更") { $0.vertical = $1 ? true : nil }
        InspectorField(label: L10n.t("太さ")) {
            Picker("", selection: Binding<String>(get: { st.weightValue?.rawValue ?? "" }, set: { v in
                edit("太さの変更") { $0.weight = v.isEmpty ? nil : v }
            })) {
                Text(L10n.t("自動")).tag("")
                ForEach(TextStyle.FontWeight.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
            }
            .labelsHidden().disabled(model.isLocked)
        }
        HStack(spacing: 14) {
            // 太さを選んでいる間は、その太さが優先される(太字は効かない)
            toggle("太字", isOn: st.boldOrDefault, name: "太字の変更") { $0.bold = $1 ? nil : false }
                .disabled(st.weightValue != nil)
            toggle("斜体", isOn: st.italicOrDefault, name: "斜体の変更") { $0.italic = $1 ? true : nil }
            Spacer()
        }
        Button { model.setTextStyle({ $0 = TextStyle() }, name: "装飾をリセット", clipId: clipId) } label: { Text(L10n.t("装飾をリセット")).frame(maxWidth: .infinity) }
            .controlSize(.small)
            .disabled(model.isLocked || c.textStyle == nil)
        }
    }

    // MARK: 文字ごとの装飾(第2弾)

    private func spanSlider(_ label: String, index i: Int, value: Double, range: ClosedRange<Double>, step: Double, format: @escaping (Double) -> String,
                            name: String, _ f: @escaping (inout CharStyleSpan, Double) -> Void) -> some View {
        LiveSlider(label: label, key: nil, value: value, range: range, step: step, format: format,
                   begin: { model.beginGesture() },
                   change: { v in model.liveCharDecor({ if $0.indices.contains(i) { f(&$0[i], v) } }, name: name, clipId: clipId) },
                   end: { model.commitGesture(name) })
    }

    private struct SpanRow: Identifiable { let id: String; let index: Int; let span: CharStyleSpan }

    private func statusText(_ st: CharDecor.Status) -> String? {
        switch st {
        case .applied: return nil
        case .notFound: return L10n.t("本文に見つからないので、描かれません")
        case .beforePrevious: return L10n.t("前の指定より前（または重なり）にあるので、描かれません。指定は本文の順に当たります")
        case .noEffect: return L10n.t("色も変形も未設定なので、何も変わりません")
        }
    }

    @ViewBuilder private func charDecorEditor(_ c: Clip) -> some View {
        let status = CharDecor.diagnose(c.charDecor, in: c.text ?? "")
        Text(L10n.t("文字ごとの装飾（指定した文字列だけ、色・回転・拡大・傾き）")).font(MCDesign.Font.callout)
        VStack(alignment: .leading, spacing: 6) {
            // 行の鍵は編集中だけ安定な開始位置(添字だと、追加・削除で別の span にスライダー・色ピッカーの状態が移る)
            let keys = CharDecorEditing.rowKeys(c.charDecor, in: c.text ?? "")
            ForEach(Array(zip(keys, c.charDecor).enumerated()).map { SpanRow(id: $1.0, index: $0, span: $1.1) }) { row in
                let i = row.index, sp = row.span
                Divider()
                HStack {
                    Text("「\(sp.base)」").font(MCDesign.Font.callout)
                    Spacer()
                    Button(L10n.t("削除")) { model.editCharDecor({ if $0.indices.contains(i) { $0.remove(at: i) } }, name: "文字ごとの装飾の削除", clipId: clipId) }
                        .controlSize(.small).disabled(model.isLocked)
                }
                if i < status.count, let msg = statusText(status[i]) {
                    Text(msg).font(MCDesign.Font.caption).foregroundStyle(.orange)
                }
                Toggle(L10n.t("文字色を変える"), isOn: Binding(get: { sp.colorOrNil != nil }, set: { on in
                    model.editCharDecor({ if $0.indices.contains(i) { $0[i].color = on ? "#ffd400" : nil } }, name: "文字ごとの色の変更", clipId: clipId)
                })).toggleStyle(.checkbox).font(MCDesign.Font.callout).disabled(model.isLocked)
                if let col = sp.colorOrNil {
                    ColorField(label: L10n.t("文字色"), hex: col) { h in
                        model.coalescedCharDecor({ if $0.indices.contains(i) { $0[i].color = h } }, name: "文字ごとの色の変更", clipId: clipId)
                    }
                }
                spanSlider("回転（°。正 = 時計回り）", index: i, value: sp.rotationOrDefault, range: CharStyleSpan.rotationRange, step: 1,
                           format: { "\(Int($0.rounded()))°" }, name: "文字ごとの回転の変更") { $0.rotation = $1 }
                spanSlider("拡大（倍）", index: i, value: sp.scaleOrDefault, range: CharStyleSpan.scaleRange, step: 0.05,
                           format: { String(format: "%.2f", $0) }, name: "文字ごとの拡大の変更") { $0.scale = $1 }
                spanSlider("傾き（°。正 = 上が右へ）", index: i, value: sp.skewOrDefault, range: CharStyleSpan.skewRange, step: 1,
                           format: { "\(Int($0.rounded()))°" }, name: "文字ごとの傾きの変更") { $0.skew = $1 }
            }
            HStack(spacing: 8) {
                TextField(L10n.t("対象の文字列（本文の一部）"), text: $draftSpanBase)
                    .textFieldStyle(.roundedBorder).font(MCDesign.Font.callout)
                    .onSubmit { addSpanFromDraft() }
                Button(L10n.t("追加")) { addSpanFromDraft() }
                    .controlSize(.small)
                    .disabled(draftSpanBase.isEmpty || c.charDecor.count >= CharDecorEditing.maxSpans)
            }
            .disabled(model.isLocked)
            if !c.charDecor.isEmpty {
                Text(L10n.t("縦書き・文字アニメ・タグ付きの文では効きません"))
                    .font(MCDesign.Font.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.leading, 10)
    }

    private func addSpanFromDraft() {
        if model.addCharDecor(base: draftSpanBase, clipId: clipId) { draftSpanBase = "" }
    }

    // MARK: カウントダウン(文字クリップ)

    @ViewBuilder private func counterSection(_ c: Clip) -> some View {
        InspectorSubsection("inspector.textStyle.countdown") {
        Toggle(L10n.t("カウントダウンを付ける"), isOn: Binding(get: { c.counter != nil }, set: { on in
            model.setCounter(on ? TextCounter() : nil, name: on ? "カウントダウンにする" : "カウントダウンを外す", clipId: clipId)
        }))
        .toggleStyle(.checkbox).font(MCDesign.Font.callout).disabled(model.isLocked)
        if let k = c.counter {
            VStack(alignment: .leading, spacing: 6) {
                InspectorField(label: L10n.t("開始（秒）")) {
                    NumField(value: k.from, step: 1, decimals: 0, clamp: { min(max($0.rounded(), 0), 3600) },
                             onCommit: { v in model.editCounter({ $0.from = v }, name: "カウントダウンの開始の変更", clipId: clipId) },
                             onStep: { v in model.coalescedCounter({ $0.from = v }, name: "カウントダウンの開始の変更", clipId: clipId) })
                }
                InspectorField(label: L10n.t("終わり（秒）")) {
                    NumField(value: k.to, step: 1, decimals: 0, clamp: { min(max($0.rounded(), 0), 3600) },
                             onCommit: { v in model.editCounter({ $0.to = v }, name: "カウントダウンの終わりの変更", clipId: clipId) },
                             onStep: { v in model.coalescedCounter({ $0.to = v }, name: "カウントダウンの終わりの変更", clipId: clipId) })
                }
                InspectorField(label: L10n.t("表示")) {
                    Picker("", selection: Binding(get: { k.format }, set: { v in model.editCounter({ $0.format = v }, name: "カウントダウンの表示の変更", clipId: clipId) })) {
                        Text(L10n.t("分:秒")).tag("mm:ss"); Text(L10n.t("秒だけ")).tag("ss")
                    }
                    .pickerStyle(.segmented).labelsHidden()
                }
            }
            .padding(.leading, 10)
            .disabled(model.isLocked)
            Text(L10n.t("クリップの頭から終わりまで、開始から終わりへ直線に変わります。文字は「テキスト」の後ろに続きます。")).font(MCDesign.Font.subheadline).foregroundStyle(.secondary)
        }
        }
    }

    // MARK: 他のクリップの値(文字クリップ)

    @ViewBuilder private func valueRefSection(_ c: Clip) -> some View {
        let cands = model.valueRefCandidates(for: c.id)
        InspectorSubsection("inspector.textStyle.otherClips") {
        Toggle(L10n.t("他のクリップの値を表示"), isOn: Binding(get: { c.valueRef != nil }, set: { on in
            if on {
                guard let first = cands.first else { return }
                model.setValueRef(ValueRef(clipId: first.id), name: "他のクリップの値を表示", clipId: clipId)
            } else {
                model.setValueRef(nil, name: "値の表示を外す", clipId: clipId)
            }
        }))
        .toggleStyle(.checkbox).font(MCDesign.Font.callout).disabled(model.isLocked || (c.valueRef == nil && cands.isEmpty))
        if let r = c.valueRef {
            VStack(alignment: .leading, spacing: 6) {
                InspectorField(label: L10n.t("クリップ")) {
                    Picker("", selection: Binding(get: { r.clipId }, set: { v in model.editValueRef({ $0.clipId = v }, name: "参照クリップの変更", clipId: clipId) })) {
                        ForEach(cands, id: \.id) { Text(Self.candidateLabel($0)).tag($0.id) }
                        if !cands.contains(where: { $0.id == r.clipId }) { Text(L10n.t("（見つかりません）")).tag(r.clipId) }
                    }
                    .labelsHidden()
                }
                InspectorField(label: L10n.t("項目")) {
                    Picker("", selection: Binding(get: { r.param }, set: { v in model.editValueRef({ $0.param = v }, name: "参照する項目の変更", clipId: clipId) })) {
                        ForEach(ValueRef.params, id: \.self) { Text(ValueRef.label(of: $0)).tag($0) }
                    }
                    .labelsHidden()
                }
                InspectorField(label: L10n.t("表示")) {
                    Picker("", selection: Binding(get: { r.format }, set: { v in model.editValueRef({ $0.format = v }, name: "値の表示形式の変更", clipId: clipId) })) {
                        ForEach(ValueRef.formats, id: \.self) { Text(ValueRef.formatLabel($0)).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden()
                }
                InspectorField(label: L10n.t("小数の桁")) {
                    NumField(value: Double(r.decimals), step: 1, decimals: 0, clamp: { min(max($0.rounded(), 0), 4) },
                             onCommit: { v in model.editValueRef({ $0.decimals = Int(v) }, name: "値の桁数の変更", clipId: clipId) },
                             onStep: { v in model.editValueRef({ $0.decimals = Int(v) }, name: "値の桁数の変更", clipId: clipId) })
                }
            }
            .padding(.leading, 10)
            .disabled(model.isLocked)
            Text(L10n.t("再生位置での値(キーフレーム反映)が「テキスト」の後ろに続きます。参照先が無いときは「—」。カウントダウンがあるときはそちらが先です。")).font(MCDesign.Font.subheadline).foregroundStyle(.secondary)
        }
        }
    }

    private static func candidateLabel(_ k: Clip) -> String {
        let name: String
        switch k.type {
        case .text, .voice: name = (k.text ?? "").prefix(12).description
        default: name = k.src.map { ($0 as NSString).lastPathComponent } ?? k.type.rawValue
        }
        return "\(k.type.rawValue) \(name) @\(String(format: "%.1f", k.start))s"
    }

    // MARK: アニメーション

    @ViewBuilder private func animationSection(_ c: Clip) -> some View {
        animPhaseSection(c, phase: .entrance, sectionId: "inspector.textStyle.animation")
        animPhaseSection(c, phase: .exit, sectionId: "inspector.textStyle.animationOut")
        animPhaseSection(c, phase: .loop, sectionId: "inspector.textStyle.animationLoop")
    }

    /// 入場・退場・ループ共通のアニメーション欄。
    @ViewBuilder private func animPhaseSection(_ c: Clip, phase: TextAnimPhase, sectionId: String) -> some View {
        let a = TextStyleEditing.anim(c, phase: phase)
        let kind = a?.known ?? .none
        InspectorSubsection(sectionId) {
        InspectorField(label: L10n.t("種類")) {
            Picker("", selection: Binding(get: { a == nil ? TextAnimKind.none.rawValue : a!.kind },
                                          set: { v in model.setTextAnimPhase(phase, kind: TextAnimKind(rawValue: v) ?? .none, clipId: clipId) })) {
                ForEach(animKindChoices(c, phase: phase), id: \.rawValue) { Text($0.label).tag($0.rawValue) }
                if let a, a.known == nil { Text(String(format: L10n.t("（未対応: %@）"), a.kind)).tag(a.kind) }
            }
            .labelsHidden()
        }
        if phase == .entrance, kind.isScroll {
            InspectorField(label: L10n.t("速さ（/秒）")) {
                NumField(value: a?.speedOrDefault ?? TextAnim.defaultSpeed, step: 0.01, decimals: 2, clamp: { TextAnim.clampSpeed($0) },
                         onCommit: { model.setTextAnim(kind, speed: $0, clipId: clipId) },
                         onStep: { model.coalescedTextAnimSpeed($0, clipId: clipId) })
            }
            Text(L10n.t("画面の高さ（上へ）・幅（左へ）に対する割合。クリップの終わりまで流れます。位置は基準の位置から、下端（右端）の外へ入ります。")).font(MCDesign.Font.subheadline).foregroundStyle(.secondary)
        } else if kind != .none {
            InspectorField(label: L10n.t(phase == .loop ? "周期（秒）" : "長さ（秒）")) {
                NumField(value: phase == .loop ? (a?.periodOrDefault ?? TextAnim.defaultPeriod) : (a?.durationOrDefault ?? 1), step: 0.1, decimals: 2,
                         clamp: { phase == .loop ? TextAnim.clampPeriod($0) : TextAnim.clampDuration($0) },
                         onCommit: { model.setTextAnimPhase(phase, kind: kind, duration: $0, clipId: clipId) },
                         onStep: { model.coalescedTextAnimPhaseDuration(phase, $0, clipId: clipId) })
            }
            if kind == .slide {
                InspectorField(label: L10n.t("方向")) {
                    Picker("", selection: Binding(get: { a?.directionOrDefault ?? "left" },
                                                  set: { v in model.setTextAnimDirection(phase, v, clipId: clipId) })) {
                        Text(L10n.t("左から")).tag("left")
                        Text(L10n.t("右から")).tag("right")
                        Text(L10n.t("上から")).tag("up")
                        Text(L10n.t("下から")).tag("down")
                    }
                    .labelsHidden()
                }
            }
            Toggle(L10n.t("ずらして動かす"), isOn: Binding(get: { a?.perCharOrNil != nil },
                                                   set: { on in model.setTextAnimStagger(phase, on ? TextAnim.defaultPerChar : nil, clipId: clipId) }))
                .toggleStyle(.checkbox).font(MCDesign.Font.callout).disabled(model.isLocked)
            if let g = a?.perCharOrNil {
                InspectorField(label: L10n.t("単位")) {
                    Picker("", selection: Binding(get: { a?.staggerUnit ?? .char },
                                                  set: { v in model.setTextAnimUnit(phase, v, clipId: clipId) })) {
                        ForEach(TextAnimUnit.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .labelsHidden()
                }
                InspectorField(label: L10n.t("間隔（秒）")) {
                    NumField(value: g, step: 0.01, decimals: 2, clamp: { TextAnim.clampPerChar($0) },
                             onCommit: { model.setTextAnimStagger(phase, $0, clipId: clipId) },
                             onStep: { model.coalescedTextAnimStagger(phase, $0, clipId: clipId) })
                }
                .padding(.leading, 10)
                Text(L10n.t("単位ごとに、この間隔だけ遅れて同じ動きを始めます（縦書きでは文字単位・上の文字から）。退場は最後の単位から消えます。")).font(MCDesign.Font.subheadline).foregroundStyle(.secondary)
            } else {
                Text(animPhaseNote(phase)).font(MCDesign.Font.subheadline).foregroundStyle(.secondary)
            }
        }
        }
    }

    private func animKindChoices(_ c: Clip, phase: TextAnimPhase) -> [TextAnimKind] {
        TextAnimKind.allCases.filter { k in
            switch phase {
            case .entrance: return !k.isLoopOnly && (c.type == .text || !k.isScroll)
            case .exit: return !k.isLoopOnly && !k.isScroll
            case .loop: return k == .none || k.isLoopOnly
            }
        }
    }

    private func animPhaseNote(_ phase: TextAnimPhase) -> String {
        switch phase {
        case .entrance: return L10n.t("クリップの頭からこの長さだけ動きます。")
        case .exit: return L10n.t("クリップの終わりに向けて、この長さだけ逆向きに動いて消えます（バウンス・ポップは逆再生の見た目になります）。")
        case .loop: return L10n.t("クリップの間ずっと、周期で繰り返します。")
        }
    }
}
