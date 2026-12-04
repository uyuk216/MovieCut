import SwiftUI
import MovieCutCore

/// 位置合わせガイド（マッチカット支援、仕様 06）のシート。
/// 左 = 基準（登録した静止画の上で線と被写体枠を決める）、右 = 対象（今のクリップの被写体に枠を置いて、ずれを見て、合わせる）。
/// ガイドの変更はドラフトで受けて、操作の区切りごとに 1 回の Undo でプロジェクトへ書く。対象枠は保存しない作業中の状態。
struct MatchGuideSheet: View {
    @ObservedObject var model: ProjectModel
    @Environment(\.dismiss) private var dismiss
    /// 編集中のガイドの下書き（登録前は nil）。
    @State private var draft: MatchGuide?
    /// 基準の登録に失敗したときの案内(BC11-27)。
    @State private var registerError: String?
    /// 対象ペインに出す今のコマ。
    @State private var targetStill: CGImage?
    /// 基準ペインに出す登録済みの静止画（本体はガイドの中）。
    @State private var referenceStill: CGImage?
    /// 対象枠の下書き（モデル側の作業状態と同期する）。
    @State private var targetBox = MatchGuideBox(cx: 0.5, cy: 0.5, w: 0.3, h: 0.3)

    private var guide: MatchGuide? { model.matchGuide }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("位置合わせガイド").font(.headline)
                Spacer()
                if guide != nil {
                    Button("ガイドを削除", role: .destructive) {
                        model.clearMatchGuide()
                        draft = nil
                    }
                }
                Button("閉じる") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            Text("基準のコマを登録して、動かしたくない物の位置に線と枠を置きます。次のクリップでは被写体に枠を置くと、ずれが見えて、ボタン 1 つで位置と大きさを基準に合わせられます。回転は直しません。")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let d = draft {
                HStack(alignment: .top, spacing: 16) {
                    referencePane(d)
                    targetPane(d)
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("まだ基準が登録されていません。タイムラインで基準にしたいコマを表示してから登録してください。")
                        .foregroundStyle(.secondary)
                    Button("今のフレームを基準に登録") { register() }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8)
            }

            if let registerError {
                Text(registerError).font(.callout).foregroundStyle(.red)
            }

            Divider()
            HStack(spacing: 16) {
                Toggle("プレビューにガイドを表示", isOn: $model.matchGuideShown)
                Toggle("基準画像を重ねる", isOn: $model.matchGuideImageShown)
                    .disabled(guide == nil)
                HStack(spacing: 6) {
                    Text("重ねの濃さ")
                    Slider(value: $model.matchGuideImageOpacity, in: 0...1)
                        .frame(width: 110)
                        .disabled(!model.matchGuideImageShown)
                }
                Spacer()
            }
            .font(.callout)
        }
        .padding(16)
        .frame(width: 780)
        .onAppear {
            draft = guide
            referenceStill = model.matchGuideReferenceImage()
            if let t = model.matchGuideTargetBox { targetBox = t }
            refreshTargetStill()
        }
        .onChange(of: targetBox) { _, new in model.matchGuideTargetBox = new }
    }

    // MARK: 基準ペイン

    private func referencePane(_ d: MatchGuide) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("基準").font(.subheadline).bold()
                Spacer()
                Button("基準を取り直す") { register() }
                    .controlSize(.small)
            }
            MatchGuideCanvasEditor(
                image: referenceStill,
                aspect: aspect,
                box: boxBinding(d),
                verticalLines: linesBinding(d, vertical: true),
                horizontalLines: linesBinding(d, vertical: false),
                accent: .orange,
                onCommit: commit
            )
            .frame(height: 240)
            HStack(spacing: 8) {
                Button("縦線を追加") { addLine(vertical: true) }
                    .disabled(d.verticalLines.count >= MatchGuide.maxLines)
                Button("横線を追加") { addLine(vertical: false) }
                    .disabled(d.horizontalLines.count >= MatchGuide.maxLines)
                Spacer()
                Text("線はドラッグ、枠は中をドラッグで移動・右下で拡縮")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .controlSize(.small)
            lineEditors(d, vertical: true)
            lineEditors(d, vertical: false)
            boxEditors(boxBinding(d), title: "被写体枠")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func lineEditors(_ d: MatchGuide, vertical: Bool) -> some View {
        let lines = vertical ? d.verticalLines : d.horizontalLines
        return ForEach(Array(lines.enumerated()), id: \.offset) { i, _ in
            HStack(spacing: 6) {
                Text(vertical ? "縦線\(i + 1)" : "横線\(i + 1)").font(.caption).frame(width: 40, alignment: .leading)
                Slider(value: lineBinding(d, vertical: vertical, index: i), in: 0...1,
                       onEditingChanged: { editing in if !editing { commit() } })
                TextField("", value: linePercentBinding(d, vertical: vertical, index: i), format: .number.precision(.fractionLength(1)))
                    .frame(width: 52)
                    .onSubmit { commit() }
                Text("%").font(.caption).foregroundStyle(.secondary)
                Button("削除") { removeLine(vertical: vertical, index: i) }
                    .controlSize(.small)
            }
            .font(.callout)
        }
    }

    // MARK: 対象ペイン

    private func targetPane(_ d: MatchGuide) -> some View {
        let offset = MatchGuideMath.offset(target: targetBox, guide: d.subjectBox)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("対象（今のクリップ）").font(.subheadline).bold()
                Spacer()
                Button("今のコマを取り直す") { refreshTargetStill() }
                    .controlSize(.small)
            }
            MatchGuideCanvasEditor(
                image: targetStill,
                aspect: aspect,
                box: $targetBox,
                verticalLines: nil,
                horizontalLines: nil,
                accent: .cyan,
                onCommit: {}
            )
            .frame(height: 240)
            if let sel = model.selectedClip {
                Text("選択中: \(clipLabel(sel))（再生ヘッドの位置で合わせます）")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("タイムラインで合わせたいクリップを選んでください。")
                    .font(.caption).foregroundStyle(.orange)
            }
            boxEditors($targetBox, title: "対象枠")
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 2) {
                GridRow {
                    Text("中心のずれ（横）").foregroundStyle(.secondary)
                    Text(String(format: "%+.1f %%", offset.dxPercent))
                }
                GridRow {
                    Text("中心のずれ（縦）").foregroundStyle(.secondary)
                    Text(String(format: "%+.1f %%", offset.dyPercent))
                }
                GridRow {
                    Text("大きさ（対象 ÷ 基準）").foregroundStyle(.secondary)
                    Text(String(format: "%.2f 倍", offset.sizeRatio))
                }
            }
            .font(.callout)
            Button("基準に合わせる") {
                if model.alignSelectedClipToMatchGuide() { refreshTargetStill() }
            }
            .disabled(model.selectedClip == nil)
            .keyboardShortcut(.defaultAction)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: 数値入力（枠）

    private func boxEditors(_ box: Binding<MatchGuideBox>, title: String) -> some View {
        HStack(spacing: 10) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            pctField("中心X", box.cx)
            pctField("中心Y", box.cy)
            pctField("幅", box.w)
            pctField("高さ", box.h)
        }
        .font(.callout)
    }

    private func pctField(_ label: String, _ value: Binding<Double>) -> some View {
        MatchGuidePercentField(label: label, value: value, onCommit: { commit() })
    }

    /// クリップの表示名（文字クリップは中身、それ以外は素材のファイル名）。
    private func clipLabel(_ c: Clip) -> String {
        if let t = c.text, !t.isEmpty { return t }
        if let s = c.src, !s.isEmpty { return (s as NSString).lastPathComponent }
        return "クリップ"
    }

    // MARK: ドラフトの受け渡し

    private var aspect: CGFloat {
        let w = max(1, model.project.width), h = max(1, model.project.height)
        return CGFloat(w) / CGFloat(h)
    }

    private func register() {
        Task { @MainActor in
            if await model.registerMatchGuideReference() {
                registerError = nil
                draft = model.matchGuide
                referenceStill = model.matchGuideReferenceImage()
                refreshTargetStill()
            } else {
                registerError = "基準を登録できませんでした(コマを描画できないか、編集できない状態です)"
            }
        }
    }

    private func commit() {
        guard let d = draft, d.normalized != model.matchGuide else { return }   // 変化が無ければ Undo を積まない
        model.updateMatchGuide("位置合わせガイドの変更") { $0 = d }
        draft = model.matchGuide
    }

    private func refreshTargetStill() {
        targetStill = Renderer(project: model.project, assets: model.assets).renderImage(t: model.currentTime)
    }

    private func boxBinding(_ d: MatchGuide) -> Binding<MatchGuideBox> {
        Binding(get: { draft?.subjectBox ?? d.subjectBox },
                set: { draft?.subjectBox = $0 })
    }

    private func linesBinding(_ d: MatchGuide, vertical: Bool) -> Binding<[Double]> {
        Binding(get: { (vertical ? draft?.verticalLines : draft?.horizontalLines) ?? [] },
                set: { if vertical { draft?.verticalLines = $0 } else { draft?.horizontalLines = $0 } })
    }

    private func lineBinding(_ d: MatchGuide, vertical: Bool, index: Int) -> Binding<Double> {
        Binding(get: {
            let lines = vertical ? (draft?.verticalLines ?? []) : (draft?.horizontalLines ?? [])
            return lines.indices.contains(index) ? lines[index] : 0
        }, set: { v in
            // 下書きだけ更新する。プロジェクトへの書き込みは操作の区切り（commit）で行う
            guard var dd = draft else { return }
            if vertical { if dd.verticalLines.indices.contains(index) { dd.verticalLines[index] = v } }
            else { if dd.horizontalLines.indices.contains(index) { dd.horizontalLines[index] = v } }
            draft = dd
        })
    }

    private func linePercentBinding(_ d: MatchGuide, vertical: Bool, index: Int) -> Binding<Double> {
        let b = lineBinding(d, vertical: vertical, index: index)
        return Binding(get: { b.wrappedValue * 100 }, set: { b.wrappedValue = $0 / 100 })
    }

    private func addLine(vertical: Bool) {
        guard var dd = draft else { return }
        if vertical { dd.verticalLines.append(0.5) } else { dd.horizontalLines.append(0.5) }
        draft = dd
        commit()
    }

    private func removeLine(vertical: Bool, index: Int) {
        guard var dd = draft else { return }
        if vertical { if dd.verticalLines.indices.contains(index) { dd.verticalLines.remove(at: index) } }
        else { if dd.horizontalLines.indices.contains(index) { dd.horizontalLines.remove(at: index) } }
        draft = dd
        commit()
    }
}

private extension Double {
    /// 数値入力の暴走を抑える（枠の中心・大きさは画面の少し外まで許す）。
    var clamped01ish: Double { isFinite ? Swift.min(2, Swift.max(-1, self)) : 0 }
}

/// 画像の上に枠と線を重ね、ドラッグで直せる編集部品。
/// 座標はすべて 0...1 の正規化（左上原点・下向き）。ドラッグ中は下書きを更新し、離したときに onCommit を呼ぶ。
struct MatchGuideCanvasEditor: View {
    let image: CGImage?
    let aspect: CGFloat
    @Binding var box: MatchGuideBox
    var verticalLines: Binding<[Double]>?
    var horizontalLines: Binding<[Double]>?
    var accent: Color
    var onCommit: () -> Void
    /// 枠の移動ドラッグの開始時点の枠（移動量は開始からの差分で効かせる）。
    @State private var moveStart: MatchGuideBox?

    var body: some View {
        GeometryReader { geo in
            let rect = fittedRect(in: geo.size)
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Color.black.opacity(0.85))
                    .frame(width: geo.size.width, height: geo.size.height)
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                }
                // 線
                if let vLines = verticalLines {
                    ForEach(Array(vLines.wrappedValue.enumerated()), id: \.offset) { i, x in
                        Rectangle().fill(accent)
                            .frame(width: 1.5, height: rect.height)
                            .position(x: rect.minX + CGFloat(x) * rect.width, y: rect.midY)
                            .gesture(lineDrag(rect: rect, vertical: true, index: i))
                    }
                }
                if let hLines = horizontalLines {
                    ForEach(Array(hLines.wrappedValue.enumerated()), id: \.offset) { i, y in
                        Rectangle().fill(accent)
                            .frame(width: rect.width, height: 1.5)
                            .position(x: rect.midX, y: rect.minY + CGFloat(y) * rect.height)
                            .gesture(lineDrag(rect: rect, vertical: false, index: i))
                    }
                }
                // 枠
                let b = boxRect(box, in: rect)
                Rectangle().stroke(accent, lineWidth: 1.5)
                    .frame(width: b.width, height: b.height)
                    .position(x: b.midX, y: b.midY)
                    .gesture(boxMoveDrag(rect: rect))
                // 中心の十字
                Path { p in
                    p.move(to: CGPoint(x: b.midX - 6, y: b.midY)); p.addLine(to: CGPoint(x: b.midX + 6, y: b.midY))
                    p.move(to: CGPoint(x: b.midX, y: b.midY - 6)); p.addLine(to: CGPoint(x: b.midX, y: b.midY + 6))
                }.stroke(accent, lineWidth: 1)
                // 右下の拡縮つまみ（中心は固定）
                Rectangle().fill(accent)
                    .frame(width: 12, height: 12)
                    .position(x: b.maxX, y: b.maxY)
                    .gesture(boxResizeDrag(rect: rect))
            }
            .contentShape(Rectangle())
        }
        .clipped()
        .border(Color.secondary.opacity(0.4))
    }

    private func fittedRect(in size: CGSize) -> CGRect {
        guard size.width > 0, size.height > 0, aspect > 0 else { return .zero }
        let w = min(size.width, size.height * aspect)
        let h = w / aspect
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }

    private func boxRect(_ b: MatchGuideBox, in rect: CGRect) -> CGRect {
        CGRect(x: rect.minX + CGFloat(b.cx - b.w / 2) * rect.width,
               y: rect.minY + CGFloat(b.cy - b.h / 2) * rect.height,
               width: CGFloat(b.w) * rect.width,
               height: CGFloat(b.h) * rect.height)
    }

    private func boxMoveDrag(rect: CGRect) -> some Gesture {
        DragGesture()
            .onChanged { v in
                guard rect.width > 0, rect.height > 0 else { return }
                if moveStart == nil { moveStart = box }
                guard var b = moveStart else { return }
                b.cx += Double(v.translation.width / rect.width)
                b.cy += Double(v.translation.height / rect.height)
                box = b.normalized
            }
            .onEnded { _ in moveStart = nil; onCommit() }
    }

    private func boxResizeDrag(rect: CGRect) -> some Gesture {
        DragGesture()
            .onChanged { v in
                guard rect.width > 0, rect.height > 0 else { return }
                var b = box
                let px = (Double((v.location.x - rect.minX) / rect.width) - b.cx) * 2
                let py = (Double((v.location.y - rect.minY) / rect.height) - b.cy) * 2
                b.w = px; b.h = py
                box = b.normalized
            }
            .onEnded { _ in onCommit() }
    }

    private func lineDrag(rect: CGRect, vertical: Bool, index: Int) -> some Gesture {
        DragGesture()
            .onChanged { v in
                if vertical, let lines = verticalLines, lines.wrappedValue.indices.contains(index) {
                    var ls = lines.wrappedValue
                    ls[index] = Double((v.location.x - rect.minX) / rect.width)
                    lines.wrappedValue = ls
                }
                if !vertical, let lines = horizontalLines, lines.wrappedValue.indices.contains(index) {
                    var ls = lines.wrappedValue
                    ls[index] = Double((v.location.y - rect.minY) / rect.height)
                    lines.wrappedValue = ls
                }
            }
            .onEnded { _ in onCommit() }
    }
}


/// 位置合わせガイドの % 入力欄。Return でもフォーカスが外れたときでも確定する(NumField と同じ作法: BC11-19)。
/// 値は 0...1 の割合で持ち、欄には % で出す。入力していない(表示のままの)ときは確定せず、不正な入力は元の値に戻す。
struct MatchGuidePercentField: View {
    let label: String
    @Binding var value: Double
    let onCommit: () -> Void

    @State private var text = ""
    @State private var shown = ""
    @FocusState private var focused: Bool

    static func format(_ fraction: Double) -> String { String(format: "%.1f", fraction * 100) }

    /// 入力文字列から新しい割合を決める(nil: 変更なし/不正なので元に戻す)。
    static func resolve(text: String, shown: String) -> NumField.CommitResolution {
        NumField.resolveCommit(text: text, shown: shown, clamp: { $0 })
    }

    private func commit() {
        switch Self.resolve(text: text, shown: shown) {
        case .unchanged:
            return
        case .invalid:
            text = Self.format(value)
        case .value(let pct):
            value = (pct / 100).clamped01ish
            text = Self.format(value)
            onCommit()
        }
        shown = text
    }

    var body: some View {
        HStack(spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextField("", text: $text)
                .frame(width: 50)
                .focused($focused)
                .onSubmit { commit() }
                .onChange(of: focused) { _, now in if !now { commit() } }
            Text("%").font(.caption).foregroundStyle(.secondary)
        }
        .onAppear { text = Self.format(value); shown = text }
        .onChange(of: value) { _, v in if !focused { text = Self.format(v); shown = text } }
    }
}
