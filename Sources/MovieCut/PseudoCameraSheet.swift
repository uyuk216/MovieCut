import SwiftUI
import MovieCutCore

/// 擬似カメラロール（被写体追従の仮想カメラ。仕様 07）のシート。
/// 上のフレーム（クリップ自身のコマ）で追従対象の枠と仮想カメラの窓を直し、
/// 下で生成パラメータ・追従の生成・カメラキーフレームの数値編集を行う。
/// 書き込みは ProjectModel 経由で、操作の区切りごとに 1 回の Undo。
struct PseudoCameraSheet: View {
    @ObservedObject var model: ProjectModel
    @Environment(\.dismiss) private var dismiss
    /// 今のコマ（クリップ自身の映像）。
    @State private var frame: CGImage?
    /// 0 = 対象指定 / 1 = 窓の編集。
    @State private var mode = 0
    /// 追従対象の枠の下書き（MatchGuideBox で編集し、確定時に TrackRect へ変換して保存）。
    @State private var subjectBox = MatchGuideBox(cx: 0.5, cy: 0.5, w: 0.3, h: 0.3)
    /// 窓のドラッグ中の状態（離したときにキーフレームへ書き込む）。
    @State private var windowDrag: PseudoCameraState? = nil
    /// 数値編集の下書き（「この時刻のキーを設定」で書き込む）。
    @State private var editState = PseudoCameraState()
    /// 再生成の確認（C-06）。
    @State private var confirmRegenerate = false
    // 生成パラメータの下書き（操作の区切りでまとめて書き込む）
    @State private var pTarget = 0.7
    @State private var pSmooth = 0.5
    @State private var pLag = 0.12
    @State private var pHand = 0.0

    private var clip: Clip? { model.selectedClip }
    private var pc: PseudoCamera? { clip?.pseudoCamera }
    /// 再生ヘッドのクリップ内時刻（秒）。
    private var localTime: Double {
        guard let c = clip else { return 0 }
        return min(max(model.currentTime - c.start, 0), c.duration)
    }
    /// いま表示すべき窓の状態（ドラッグ中はドラッグ値、平時はキーフレーム補間。手ブレは含めない）。
    private var displayState: PseudoCameraState {
        windowDrag ?? pc?.keyframeState(at: localTime) ?? PseudoCameraState()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("擬似カメラロール").font(.headline)
                if let c = clip {
                    Text(clipLabel(c)).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if pc != nil, let c = clip {
                    Button("解除", role: .destructive) { model.removePseudoCamera(clipId: c.id) }
                }
                Button("閉じる") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }

            if let c = clip, !model.canApplyPseudoCamera(c) {
                Text("擬似カメラロールは映像クリップにだけ付けられます。タイムラインで映像クリップを選んでください。")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if clip == nil {
                Text("タイムラインで映像クリップを選んでください。")
                    .foregroundStyle(.secondary)
            } else if pc == nil {
                VStack(alignment: .leading, spacing: 8) {
                    Text("固定カメラの映像に、被写体を追いかける仮想カメラを付けます。付けた直後は全体表示のままで、見た目は変わりません。")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("このクリップに適用") { if let c = clip { model.applyPseudoCamera(clipId: c.id); syncFromClip() } }
                }
            } else {
                mainContent
            }
        }
        .padding(16)
        .frame(width: 740)
        .onAppear { syncFromClip(); refreshFrame() }
        .onChange(of: model.selectedClipId) { _, _ in syncFromClip(); refreshFrame() }
        .onChange(of: model.currentTime) { _, _ in if windowDrag == nil { editState = displayState } }
    }

    // MARK: 本体

    private var mainContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 16) {
                Toggle("有効", isOn: enabledBinding)
                Toggle("主プレビューに窓を表示", isOn: $model.pseudoCameraWindowShown)
                Picker("", selection: $mode) {
                    Text("対象指定").tag(0)
                    Text("窓の編集").tag(1)
                }
                .pickerStyle(.segmented)
                .frame(width: 200)
                Spacer()
                Button("今のコマを取り直す") { refreshFrame() }
                    .controlSize(.small)
            }
            .font(.callout)

            PseudoCameraCanvasEditor(
                image: frame,
                subjectBox: $subjectBox,
                windowState: clampedDisplayState,
                mode: mode,
                onSubjectCommit: commitSubject,
                onWindowChange: { windowDrag = $0 },
                onWindowCommit: commitWindow
            )
            .frame(height: 250)

            HStack(spacing: 12) {
                Text(mode == 0 ? "追いかけたい物を枠で囲んでください（ドラッグで移動、右下で拡縮）"
                               : "窓はドラッグで移動、右下の隅で寄り・引き。離すとこの時刻のキーになります")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(String(format: "実効解像度 %.0f%%（拡大率 %.2f）", PseudoCameraMath.effectiveResolution(zoom: displayState.zoom) * 100, displayState.zoom))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Divider()
            windowEditor
            Divider()
            parameterEditors
            Divider()
            generationArea
            if let pc, !pc.keyframes.isEmpty {
                Divider()
                keyframeList(pc)
            }
            Text("静止クロップと一緒に使うと、クロップした後の絵に仮想カメラがかかります。拡大率を上げすぎると画質が落ちるので、実効解像度が目安になります。")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// 描画用に素材へ収めた窓の状態。
    private var clampedDisplayState: PseudoCameraState {
        guard let frame else { return displayState }
        return PseudoCameraMath.clamped(displayState, sourceWidth: Double(frame.width), sourceHeight: Double(frame.height))
    }

    private var enabledBinding: Binding<Bool> {
        Binding(get: { pc?.enabled ?? true },
                set: { v in
                    guard let c = clip else { return }
                    model.updatePseudoCamera(clipId: c.id, "擬似カメラロールのオン・オフ") { $0.enabled = v }
                })
    }

    // MARK: 窓の数値編集（M-02）

    private var windowEditor: some View {
        HStack(spacing: 10) {
            Text(String(format: "窓（%.2f 秒）", localTime)).font(.caption).foregroundStyle(.secondary)
            numField("中心X", pctBinding(\.cx), "%")
            numField("中心Y", pctBinding(\.cy), "%")
            numField("拡大率", $editState.zoom, "")
            numField("回転", $editState.rotation, "°")
            Button("この時刻のキーを設定") {
                guard let c = clip else { return }
                model.setPseudoCameraKeyframe(clipId: c.id, at: localTime, state: editState)
            }
            .controlSize(.small)
        }
        .font(.callout)
    }

    private func pctBinding(_ key: WritableKeyPath<PseudoCameraState, Double>) -> Binding<Double> {
        Binding(get: { editState[keyPath: key] * 100 },
                set: { editState[keyPath: key] = $0.isFinite ? $0 / 100 : 0 })
    }

    private func numField(_ label: String, _ value: Binding<Double>, _ unit: String) -> some View {
        HStack(spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextField("", value: value, format: .number.precision(.fractionLength(1)))
                .frame(width: 52)
            if !unit.isEmpty { Text(unit).font(.caption).foregroundStyle(.secondary) }
        }
    }

    // MARK: 生成パラメータ（P-01〜P-05）

    private var parameterEditors: some View {
        VStack(alignment: .leading, spacing: 6) {
            paramRow("寄り（被写体の大きさ）", value: $pTarget, range: 0.1...1, text: String(format: "画面の高さの %.0f%%", pTarget * 100))
            paramRow("滑らかさ", value: $pSmooth, range: 0...1, text: String(format: "%.0f%%", pSmooth * 100))
            paramRow("遅れ", value: $pLag, range: 0...2, text: String(format: "%.2f 秒", pLag))
            paramRow("手ブレ感", value: $pHand, range: 0...1, text: String(format: "%.0f%%", pHand * 100))
        }
    }

    private func paramRow(_ label: String, value: Binding<Double>, range: ClosedRange<Double>, text: String) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.callout).frame(width: 150, alignment: .leading)
            Slider(value: value, in: range, onEditingChanged: { editing in if !editing { commitParams() } })
            Text(text).font(.callout).frame(width: 110, alignment: .trailing)
        }
    }

    // MARK: 追従の生成（C-03 / C-06）

    @ViewBuilder
    private var generationArea: some View {
        if let progress = model.pseudoCameraProgress {
            HStack(spacing: 10) {
                ProgressView(value: progress).frame(width: 220)
                Text(String(format: "生成中 %.0f%%", progress * 100)).font(.callout)
                Button("中止") { model.cancelPseudoCameraGeneration() }
                    .controlSize(.small)
            }
        } else if confirmRegenerate {
            HStack(spacing: 10) {
                Text("既存のカメラキーフレームを全部置き換えます。よろしいですか？").font(.callout)
                Button("置き換えて生成") { confirmRegenerate = false; model.generatePseudoCamera() }
                Button("やめる") { confirmRegenerate = false }
            }
        } else {
            HStack(spacing: 10) {
                Button(pc?.keyframes.isEmpty == false ? "追従を再生成" : "追従を生成") {
                    if pc?.keyframes.isEmpty == false { confirmRegenerate = true }
                    else { model.generatePseudoCamera() }
                }
                .keyboardShortcut(.defaultAction)
                Text("「対象指定」で囲んだ物を、クリップの頭から終わりまで追いかけます")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: キーフレーム一覧（M-02）

    private func keyframeList(_ pc: PseudoCamera) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("カメラキーフレーム（\(pc.keyframes.count) 件）").font(.subheadline).bold()
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(pc.keyframes.enumerated()), id: \.offset) { _, k in
                        HStack(spacing: 10) {
                            Text(String(format: "%.2f 秒", k.t)).frame(width: 64, alignment: .leading)
                            Text(String(format: "中心 %.0f%%, %.0f%%", k.cx * 100, k.cy * 100)).frame(width: 130, alignment: .leading)
                            Text(String(format: "拡大率 %.2f", k.zoom)).frame(width: 76, alignment: .leading)
                            Text(String(format: "回転 %.1f°", k.rotation)).frame(width: 70, alignment: .leading)
                            Spacer()
                            Button("削除") {
                                if let c = clip { model.deletePseudoCameraKeyframe(clipId: c.id, at: k.t) }
                            }
                            .controlSize(.small)
                        }
                        .font(.callout)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if let c = clip { model.currentTime = c.start + k.t }
                            editState = PseudoCameraState(cx: k.cx, cy: k.cy, zoom: k.zoom, rotation: k.rotation)
                        }
                    }
                }
            }
            .frame(maxHeight: 110)
        }
    }

    // MARK: 同期と確定

    private func syncFromClip() {
        if let r = pc?.subjectRect {
            subjectBox = MatchGuideBox(cx: r.centerX, cy: r.centerY, w: r.w, h: r.h)
        } else {
            subjectBox = MatchGuideBox(cx: 0.5, cy: 0.5, w: 0.3, h: 0.3)
        }
        if let pc {
            pTarget = pc.targetHeight; pSmooth = pc.smoothness; pLag = pc.lag; pHand = pc.handheld
        }
        editState = displayState
        confirmRegenerate = false
    }

    private func refreshFrame() {
        guard let c = clip else { frame = nil; return }
        frame = model.pseudoCameraFrame(of: c, at: model.currentTime)
    }

    private func commitSubject() {
        guard let c = clip else { return }
        let b = subjectBox.normalized
        let rect = TrackRect(x: b.cx - b.w / 2, y: b.cy - b.h / 2, w: b.w, h: b.h)
        if pc?.subjectRect != rect {
            model.updatePseudoCamera(clipId: c.id, "追従対象の指定") { $0.subjectRect = rect }
        }
    }

    private func commitWindow() {
        guard let c = clip, let s = windowDrag else { return }
        windowDrag = nil
        model.setPseudoCameraKeyframe(clipId: c.id, at: localTime, state: s)
        editState = s
    }

    private func commitParams() {
        guard let c = clip, let pc else { return }
        if pc.targetHeight != pTarget || pc.smoothness != pSmooth || pc.lag != pLag || pc.handheld != pHand {
            model.updatePseudoCamera(clipId: c.id, "擬似カメラロールの設定") { cam in
                cam.targetHeight = pTarget; cam.smoothness = pSmooth; cam.lag = pLag; cam.handheld = pHand
            }
        }
    }

    private func clipLabel(_ c: Clip) -> String {
        if let s = c.src, !s.isEmpty { return (s as NSString).lastPathComponent }
        return "クリップ"
    }
}

// MARK: - フレーム上の編集部品

/// 素材コマの上に追従対象の枠（水色）と仮想カメラの窓（橙・回転つき）を重ねる編集部品。
/// 座標はすべて 0...1 の正規化（左上原点・下向き）。モードでドラッグできる対象が切り替わる。
struct PseudoCameraCanvasEditor: View {
    let image: CGImage?
    @Binding var subjectBox: MatchGuideBox
    /// 表示する窓の状態（呼び出し側で素材へ収めたもの）。
    let windowState: PseudoCameraState
    /// 0 = 対象指定（枠が動く）/ 1 = 窓の編集（窓が動く）。
    let mode: Int
    var onSubjectCommit: () -> Void
    var onWindowChange: (PseudoCameraState) -> Void
    var onWindowCommit: () -> Void

    @State private var moveStart: MatchGuideBox?
    @State private var windowMoveStart: PseudoCameraState?
    @State private var windowZoomStart: (state: PseudoCameraState, distance: Double)?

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
                // 追従対象の枠
                let b = boxRect(subjectBox, in: rect)
                Rectangle().stroke(Color.cyan, lineWidth: 1.5)
                    .frame(width: b.width, height: b.height)
                    .position(x: b.midX, y: b.midY)
                    .gesture(subjectMoveDrag(rect: rect))
                    .allowsHitTesting(mode == 0)
                if mode == 0 {
                    Rectangle().fill(Color.cyan)
                        .frame(width: 12, height: 12)
                        .position(x: b.maxX, y: b.maxY)
                        .gesture(subjectResizeDrag(rect: rect))
                }
                // 仮想カメラの窓（回転を反映した四角形）
                let corners = windowCorners(in: rect)
                Path { p in
                    guard corners.count == 4 else { return }
                    p.move(to: corners[0])
                    for i in 1...3 { p.addLine(to: corners[i]) }
                    p.closeSubpath()
                }
                .stroke(Color.orange, lineWidth: 1.5)
                .contentShape(Path { p in
                    guard corners.count == 4 else { return }
                    p.move(to: corners[0])
                    for i in 1...3 { p.addLine(to: corners[i]) }
                    p.closeSubpath()
                })
                .gesture(windowMoveDrag(rect: rect))
                .allowsHitTesting(mode == 1)
                if mode == 1 {
                    Rectangle().fill(Color.orange)
                        .frame(width: 12, height: 12)
                        .position(x: corners.count == 4 ? corners[2].x : rect.midX,
                                  y: corners.count == 4 ? corners[2].y : rect.midY)
                        .gesture(windowZoomDrag(rect: rect))
                }
            }
            .contentShape(Rectangle())
        }
        .clipped()
        .border(Color.secondary.opacity(0.4))
    }

    private var aspect: CGFloat {
        guard let image, image.height > 0 else { return 16.0 / 9.0 }
        return CGFloat(image.width) / CGFloat(image.height)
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

    /// 窓の 4 隅（表示座標）。回転は画素空間で計算する（縦横の割合が違うため）。
    /// 絵が時計回りに θ 傾くとき、切り出す窓は反時計回りに θ 傾く。
    private func windowCorners(in rect: CGRect) -> [CGPoint] {
        guard rect.width > 0, rect.height > 0 else { return [] }
        let s = windowState
        let rad = s.rotation * Double.pi / 180
        let co = cos(rad), si = sin(rad)
        let hw = rect.width / CGFloat(2 * s.zoom), hh = rect.height / CGFloat(2 * s.zoom)
        let cx = rect.minX + CGFloat(s.cx) * rect.width, cy = rect.minY + CGFloat(s.cy) * rect.height
        return [(-1.0, -1.0), (1.0, -1.0), (1.0, 1.0), (-1.0, 1.0)].map { (sx, sy) in
            let dx = sx * Double(hw), dy = sy * Double(hh)
            return CGPoint(x: cx + CGFloat(co * dx + si * dy), y: cy + CGFloat(-si * dx + co * dy))
        }
    }

    // MARK: 対象枠のドラッグ

    private func subjectMoveDrag(rect: CGRect) -> some Gesture {
        DragGesture()
            .onChanged { v in
                guard rect.width > 0, rect.height > 0 else { return }
                if moveStart == nil { moveStart = subjectBox }
                guard var b = moveStart else { return }
                b.cx += Double(v.translation.width / rect.width)
                b.cy += Double(v.translation.height / rect.height)
                subjectBox = b.normalized
            }
            .onEnded { _ in moveStart = nil; onSubjectCommit() }
    }

    private func subjectResizeDrag(rect: CGRect) -> some Gesture {
        DragGesture()
            .onChanged { v in
                guard rect.width > 0, rect.height > 0 else { return }
                var b = subjectBox
                b.w = (Double((v.location.x - rect.minX) / rect.width) - b.cx) * 2
                b.h = (Double((v.location.y - rect.minY) / rect.height) - b.cy) * 2
                subjectBox = b.normalized
            }
            .onEnded { _ in onSubjectCommit() }
    }

    // MARK: 窓のドラッグ

    private func windowMoveDrag(rect: CGRect) -> some Gesture {
        DragGesture()
            .onChanged { v in
                guard rect.width > 0, rect.height > 0 else { return }
                if windowMoveStart == nil { windowMoveStart = windowState }
                guard var s = windowMoveStart else { return }
                s.cx += Double(v.translation.width / rect.width)
                s.cy += Double(v.translation.height / rect.height)
                onWindowChange(clampedToImage(s))
            }
            .onEnded { _ in windowMoveStart = nil; onWindowCommit() }
    }

    private func windowZoomDrag(rect: CGRect) -> some Gesture {
        DragGesture()
            .onChanged { v in
                guard rect.width > 0 else { return }
                let center = CGPoint(x: rect.minX + CGFloat(windowState.cx) * rect.width,
                                     y: rect.minY + CGFloat(windowState.cy) * rect.height)
                let d = Double(hypot(v.location.x - center.x, v.location.y - center.y))
                if windowZoomStart == nil { windowZoomStart = (windowState, max(d, 1)) }
                guard let start = windowZoomStart, d > 1 else { return }
                var s = start.state
                s.zoom = min(max(start.state.zoom * start.distance / d, 1), PseudoCamera.maxZoom)
                onWindowChange(clampedToImage(s))
            }
            .onEnded { _ in windowZoomStart = nil; onWindowCommit() }
    }

    /// ドラッグ中の窓が素材の外へ出ないよう収める（画素寸法が分かる時だけ）。
    private func clampedToImage(_ s: PseudoCameraState) -> PseudoCameraState {
        guard let image else { return s }
        return PseudoCameraMath.clamped(s, sourceWidth: Double(image.width), sourceHeight: Double(image.height))
    }
}
