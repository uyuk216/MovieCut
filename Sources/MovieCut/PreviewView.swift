import SwiftUI
import AppKit
import ImageIO
import MovieCutCore

/// プレビュー本体。時刻 t のフレームを背景スレッドで描き、設定した単色の背景の上に本当の縦横比で置く。
struct PreviewView: NSViewRepresentable {
    let project: Project
    let time: Double
    let assets: RenderAssets
    let model: ProjectModel
    /// 同じ時刻・同じ内容でも描き直したいときに増やす(再生を止めたとき、正確なフレームに戻す)。
    var epoch = 0

    func makeCoordinator() -> PreviewCoordinator { PreviewCoordinator(model: model) }

    func makeNSView(context: Context) -> PreviewCanvasView {
        let v = PreviewCanvasView()
        context.coordinator.view = v
        v.setPlaceholder(project: project)
        context.coordinator.request(project: project, time: time, assets: assets, epoch: epoch)
        v.model = model; v.updateOverlay(Self.overlayTarget(model: model, project: project, time: time, assets: assets))
        v.updateMatchGuide(guide: project.matchGuide, shown: model.matchGuideShown,
                           imageShown: model.matchGuideImageShown, opacity: model.matchGuideImageOpacity)
        v.updatePseudoCameraWindow(Self.pseudoCameraTarget(model: model, project: project, time: time, assets: assets))
        return v
    }

    func updateNSView(_ nsView: PreviewCanvasView, context: Context) {
        context.coordinator.request(project: project, time: time, assets: assets, epoch: epoch)
        nsView.model = model; nsView.updateOverlay(Self.overlayTarget(model: model, project: project, time: time, assets: assets))
        nsView.updateMatchGuide(guide: project.matchGuide, shown: model.matchGuideShown,
                                imageShown: model.matchGuideImageShown, opacity: model.matchGuideImageOpacity)
        nsView.updatePseudoCameraWindow(Self.pseudoCameraTarget(model: model, project: project, time: time, assets: assets))
    }

    /// 擬似カメラロールの窓（主プレビューへの重ね表示。仕様 07 M-01）。
    /// 選択中の映像クリップに有効な仮想カメラがあり、再生ヘッドがクリップの中にあり、
    /// その時刻の窓が全体表示でないときだけ出す。ここは表示のみで、窓の編集はシート側で行う。
    @MainActor
    static func pseudoCameraTarget(model: ProjectModel, project: Project, time: Double, assets: RenderAssets) -> PreviewPseudoCameraTarget? {
        guard model.pseudoCameraWindowShown, let c = model.selectedClip, c.type == .video,
              !c.isDisabled, c.planarTrack?.quad(at: time - c.start) == nil,
              let pc = c.pseudoCamera, pc.enabled, !pc.keyframes.isEmpty,
              time >= c.start, time < c.start + c.duration,
              let size = Renderer(project: project, assets: assets).objectSize(of: c, at: time) else { return nil }
        let st = PseudoCameraMath.clamped(pc.state(at: time - c.start), sourceWidth: Double(size.width), sourceHeight: Double(size.height))
        guard !st.isIdentity else { return nil }
        let canvas = CGSize(width: project.width, height: project.height)
        let box = TransformBox.make(clip: c, objectSize: size, at: time - c.start, canvas: canvas)
        return PreviewPseudoCameraTarget(box: PseudoCameraMath.windowBox(in: box, state: st, flipH: c.flipHOrDefault, flipV: c.flipVOrDefault), canvas: canvas)
    }

    /// 選択クリップの枠(直接操作の取っ手)。枠で選べる種類(画像・動画・文字・複合・立ち絵)を選んでいて、再生ヘッドがその中にあり、止まっているときだけ。
    @MainActor
    static func overlayTarget(model: ProjectModel, project: Project, time: Double, assets: RenderAssets) -> PreviewOverlayTarget? {
        guard !model.isPlaying, !model.isLocked, let c = model.selectedClip,
              PreviewPicking.isPickable(c.type), time >= c.start, time < c.start + c.duration,
              let size = Renderer(project: project, assets: assets).objectSize(of: c, at: time) else { return nil }
        let canvas = CGSize(width: project.width, height: project.height)
        var target = PreviewOverlayTarget(clipId: c.id, box: TransformBox.make(clip: c, objectSize: size, at: time - c.start, canvas: canvas), canvas: canvas)
        // メッシュ/パペット変形の取っ手(時刻で評価した位置)。変形が無いクリップでは空で、従来の表示と変わらない
        target.warpHandles = c.warpHandles(at: time - c.start)
        target.meshCols = c.meshWarp?.cols ?? 0
        target.meshRows = c.meshWarp?.rows ?? 0
        // ペンマスクの制御点(キャンバス割合・左上原点)。ペンでなければ空で、従来の表示と変わらない
        if let mask = c.mask, mask.shape == "pen" { target.penPoints = mask.points }
        // 当てはめ(仕様12): 土台クリップの当てはめ先の輪郭と点の取っ手、検出候補の枠。
        // 無ければ空で、従来の表示と変わらない
        for region in c.screenFitRegions ?? [] where region.visible {
            guard let points = region.shapePoints(at: time - c.start) else { continue }
            target.screenFitOutlines.append(previewScreenFitOutline(region: region, points: points))
            for (index, point) in points.enumerated() {
                target.screenFitHandles.append(ScreenFitHandleRef(regionId: region.id, index: index, point: point))
            }
        }
        if model.screenFitCandidateClipId == c.id {
            target.screenFitCandidateOutlines = model.screenFitCandidates.map { $0.quad.corners }
                + model.screenFitContourCandidates.map { $0.points }
                + model.screenFitFaceCandidates.map { $0.points }
        }
        // 経路表示（モーションパス第2段・第2歩）: 経路モードで、制御点が 2 つ以上
        // クリップ区間内にあるときだけ折れ線と制御点を出す。区間外の制御点は
        // 描画・ドラッグの対象外（データ自体は触らない。仕様 5 節 14 項）。
        // 点の座標はサンプラーの評価値 × canvas（TransformBox.make の
        // center と一致する。分離の経緯は下の換算箇所のコメント参照）。
        if c.positionPath == "spline",
           let cps = Animation.motionPathControlPoints(in: c),
           let samples = Animation.motionPathSamples(in: c) {
            let tol = model.keyTolerance
            let inRange = cps.filter { $0.t >= -tol && $0.t <= c.duration + tol }
            if inRange.count >= 2, let first = inRange.first, let last = inRange.last {
                // 中心点は TransformBox.make の center と同一（center は
                // Animation.value("x"/"y") × canvas で決まり、objectSize は
                // 効かない）。経路モードではその値がサンプラーの評価値そのもの
                // であり、samples / cps が既に保持しているため、サンプルごとに
                // make を呼び直さず直接換算する（ラウンド11の実測で分離。
                // ビット一致は MotionPathPerfTests の等価性テストで固定）。
                target.motionPathLine = samples
                    .filter { $0.t >= first.t - 1e-9 && $0.t <= last.t + 1e-9 }
                    .map { CGPoint(x: $0.x * canvas.width, y: $0.y * canvas.height) }
                target.motionPathPoints = inRange.map {
                    MotionPathPointRef(t: $0.t, point: CGPoint(x: $0.x * canvas.width, y: $0.y * canvas.height))
                }
                if let idx = inRange.firstIndex(where: { abs($0.t - (time - c.start)) <= tol }) {
                    target.motionPathCurrentIndex = idx
                }
            }
        }
        return target
    }
}

/// 当てはめ先の輪郭(キャンバス割合の点列)。楕円は近似の多角形、メッシュは外周。
func previewScreenFitOutline(region: ScreenFitRegion, points: [PlanePoint]) -> [PlanePoint] {
        switch region.shapeKind {
        case .ellipse:
            guard points.count == 2 else { return points }
            let rx = abs(points[1].x - points[0].x), ry = abs(points[1].y - points[0].y)
            return (0..<48).map { i in
                let a = Double(i) / 48 * 2 * Double.pi
                return PlanePoint(x: points[0].x + rx * cos(a), y: points[0].y + ry * sin(a))
            }
        case .mesh:
            let cols = region.meshColsOrDefault, rows = region.meshRowsOrDefault
            guard points.count == cols * rows, cols >= 2, rows >= 2 else { return points }
            var outline: [PlanePoint] = []
            for c in 0..<cols { outline.append(points[c]) }
            for r in 1..<rows { outline.append(points[r * cols + cols - 1]) }
            for c in (0..<(cols - 1)).reversed() { outline.append(points[(rows - 1) * cols + c]) }
            for r in (1..<(rows - 1)).reversed() { outline.append(points[r * cols]) }
            return outline
    case .quad, .polygon:
        // 顔領域は顔の範囲の枠も見えるよう、範囲の四角形を輪郭にする
        if region.isFace, let quad = ScreenFitMath.faceRangeQuad(points: points, range: region.faceRange) {
            return quad
        }
        return points
    case .contour:
        return ScreenFitMath.smoothContour(points, amount: region.contourSmoothOrDefault)
    }
}

/// 当てはめ先の点の取っ手(どの領域の何番目の点か。位置はキャンバス割合)。
struct ScreenFitHandleRef: Equatable {
    var regionId: String
    var index: Int
    var point: PlanePoint
}

/// 主プレビューに出す擬似カメラロールの窓: クリップの表示枠内での窓の枠（キャンバスの画素）。
struct PreviewPseudoCameraTarget: Equatable {
    var box: TransformBox
    var canvas: CGSize
}

/// プレビュー上の選択枠: どのクリップの、画面(キャンバスの画素)のどこにあるか。
struct PreviewOverlayTarget: Equatable {
    var clipId: String
    var box: TransformBox
    var canvas: CGSize
    /// 変形の取っ手(メッシュの制御点・パペットのピン)。空なら変形の表示は出ない。
    var warpHandles: [WarpHandle] = []
    var meshCols: Int = 0
    var meshRows: Int = 0
    /// ペンマスクの制御点(キャンバス割合・左上原点)。空ならペンの表示は出ない。
    var penPoints: [MaskPoint] = []
    /// 当てはめ先の輪郭(キャンバス割合の点列の列)。無ければ空。
    var screenFitOutlines: [[PlanePoint]] = []
    /// 当てはめ先の点の取っ手。無ければ空。
    var screenFitHandles: [ScreenFitHandleRef] = []
    /// 自動検出の候補の枠(四隅の列)。無ければ空。
    var screenFitCandidateOutlines: [[PlanePoint]] = []
    /// 経路(モーションパス)の折れ線(キャンバス画素の中心点列、制御点を必ず含む)。空なら経路表示は出ない。
    var motionPathLine: [CGPoint] = []
    /// 経路の制御点(クリップ区間内のみ)。空なら出ない。
    var motionPathPoints: [MotionPathPointRef] = []
    /// 再生ヘッド時刻に一致する制御点の番号(motionPathPoints の添字)。無ければ nil。
    var motionPathCurrentIndex: Int? = nil
}

/// 経路の制御点の取っ手(クリップの頭からの秒と、キャンバス画素の中心)。
struct MotionPathPointRef: Equatable {
    var t: Double
    var point: CGPoint
}

/// 描画要求をまとめる(古い要求は捨てて、最新だけ描く)。
final class PreviewCoordinator {
    weak var view: PreviewCanvasView?
    let model: ProjectModel
    private let queue = DispatchQueue(label: "moviecut.preview.render", qos: .userInitiated)
    private let lock = NSLock()
    private var pending: (project: Project, time: Double, assets: RenderAssets, seq: Int)?
    private var running = false
    // 主スレッドだけで触る
    private var lastProject: Project?
    private var lastTime: Double?
    private var lastAssets: RenderAssets?
    private var lastEpoch = -1
    private var seq = 0

    init(model: ProjectModel) { self.model = model }

    /// 手ぶれ補正の解析が終わった: 同じ時刻をもう一度描く(補正なしで出していたコマを置き換える)。
    private func redrawAfterStabilization() {
        guard let p = lastProject, let t = lastTime, let a = lastAssets else { return }
        lastProject = nil
        request(project: p, time: t, assets: a, epoch: lastEpoch)
    }

    func request(project: Project, time: Double, assets: RenderAssets, epoch: Int = 0) {
        if lastEpoch == epoch && lastTime == time && lastProject == project { return }
        lastProject = project; lastTime = time; lastEpoch = epoch; lastAssets = assets
        seq += 1
        let mySeq = seq
        MainActor.assumeIsolated { model.previewRequested() }
        view?.setPlaceholder(project: project)
        lock.lock()
        // まだ描かれていない古い要求を上書きした = そのフレームは描かれずに落ちた
        if pending != nil { MainActor.assumeIsolated { model.previewDropped += 1 } }
        pending = (project, time, assets, mySeq)
        let start = !running
        running = true
        lock.unlock()
        // 描画は大きいスタックの専用スレッドで(GCD の 512KB だと、入れ子の深い複合クリップで溢れる)
        if start { queue.async { [weak self] in ExportRenderThread.runSync { self?.loop() } } }
    }

    private func loop() {
        while true {
            lock.lock()
            guard let job = pending else { running = false; lock.unlock(); return }
            pending = nil
            lock.unlock()
            let img = Renderer(project: job.project, assets: job.assets, onStabilized: { [weak self] in
                // 解析は背景で終わる: 再描画は主スレッドで
                DispatchQueue.main.async { self?.redrawAfterStabilization() }
            }, missingMediaPlaceholder: true, pluginEffectProviders: AppServices.pluginEffectProviders, previewFrameFallback: true).renderImage(t: job.time)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if let img { self.view?.show(image: img) }
                MainActor.assumeIsolated { self.model.previewDisplayed(idle: job.seq == self.seq) }
            }
        }
    }
}

/// レイヤーで描く NSView。背景は単色(表示 ▸ プレビューの背景。既定は暗い灰色)、中央にフレーム(1pt の枠 + 影)。
final class PreviewCanvasView: NSView {
    private let frameLayer = CALayer()
    private var aspect = CGSize(width: 16, height: 9)
    private var hasImage = false

    weak var model: ProjectModel?

    // 直接操作(選択枠 + 4 つの角 + 回転の取っ手)
    private let outlineLayer = CAShapeLayer()
    private let handleLayer = CAShapeLayer()
    /// 変形の取っ手(格子の線・ピンの元の位置は線レイヤー、動かせる取っ手は塗りレイヤー)。
    private let warpLineLayer = CAShapeLayer()
    private let warpHandleLayer = CAShapeLayer()
    /// ペンマスクの輪郭と取っ手(線レイヤーと塗りレイヤー)。
    private let penLineLayer = CAShapeLayer()
    private let penHandleLayer = CAShapeLayer()
    /// 当てはめ先の輪郭・候補の枠(線レイヤー)と点の取っ手(塗りレイヤー)。
    private let screenFitLineLayer = CAShapeLayer()
    private let screenFitHandleLayer = CAShapeLayer()
    /// 経路(モーションパス)の折れ線・制御点・現在制御点(再生ヘッド一致)。
    private let motionPathLineLayer = CAShapeLayer()
    private let motionPathPointLayer = CAShapeLayer()
    private let motionPathCurrentLayer = CAShapeLayer()
    private(set) var overlay: PreviewOverlayTarget?
    struct ManipulationDrag {
        var kind: DirectManipulation.Kind
        var clipId: String
        var start: CGPoint          // キャンバスの画素
        var base: Clip
        var relTime: Double
        var name: String
        /// 変形の取っ手のドラッグのとき、その取っ手の種類(通常の変形ドラッグでは nil)。
        var warp: WarpKey.Kind? = nil
        /// ペンマスクの取っ手のドラッグのとき、どの点のどの部分か(それ以外では nil)。
        var pen: PenRef? = nil
        /// 当てはめ先の点のドラッグのとき、その点(それ以外では nil)。
        var screenFit: ScreenFitHandleRef? = nil
        /// 経路の制御点のドラッグのとき、その制御点の時刻(クリップの頭からの秒。それ以外では nil)。
        var motionPath: Double? = nil
        /// 経路の制御点のドラッグ開始時の、制御点の中心(キャンバスの画素)。
        var motionPathPoint: CGPoint? = nil
        /// 回転ドラッグのときの累積角度(半周を超えても連続させる)。回転以外では nil。
        var rotationAccumulator: RotationAccumulator? = nil
    }
    /// ペンマスクの取っ手: 点の番号と、アンカー/入るハンドル/出るハンドルの区別。
    struct PenRef: Equatable {
        var index: Int
        var part: Part
        enum Part: Equatable { case anchor, inHandle, outHandle }
    }
    private(set) var manipulation: ManipulationDrag?
    /// ガイド線(表示 ▸ ガイド線)。プレビューの上に重ねるだけで、書き出しには入らない。
    private let guideLayer = CAShapeLayer()
    /// 分割グリッドのガイド線(点線・控えめな濃さで、実線のガイドとは別レイヤー)。
    private let gridGuideLayer = CAShapeLayer()
    /// 位置合わせガイドの基準画像（半透明の重ね。仕様 06）。
    private let matchRefLayer = CALayer()
    /// 位置合わせガイドの線と被写体枠。
    private let matchGuideLayer = CAShapeLayer()
    /// 擬似カメラロールの切り抜き窓（主プレビューへの重ね表示。仕様 07）。
    private let pseudoCameraLayer = CAShapeLayer()
    /// スナップ(吸着)した線をドラッグ中だけ出す専用レイヤー。
    private let snapLineLayer = CAShapeLayer()
    /// ドラッグ開始時に集めたスナップ先(ドラッグ中は固定し、再計算しない)。
    private var snapTargets: PreviewSnap.Targets?
    /// ドラッグ開始時の枠(スナップの移動計算の基準)。
    private var snapBaseBox: TransformBox?
    /// いま吸着している線(キャンバスの画素。縦線は x、横線は y)。
    private var snappedVertical: Double?
    private var snappedHorizontal: Double?
    /// 吸着の閾値(画面の pt)。キャンバス画素へはビューの縮尺で換算する。
    static let snapThresholdPoints: CGFloat = 8

    /// テスト用: いま吸着している線(キャンバスの画素)。
    var snappedLinesForTest: (vertical: Double?, horizontal: Double?) { (snappedVertical, snappedHorizontal) }
    /// 取っ手に反応する半径(ビューの pt)。
    static let handleRadius: CGFloat = 9

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        let root = CALayer()
        root.cornerRadius = 8
        root.masksToBounds = true
        root.backgroundColor = Self.cgColor(for: PreviewBackgroundStore.current)
        layer = root
        rootLayer = root
        NotificationCenter.default.addObserver(self, selector: #selector(backgroundChanged), name: PreviewBackgroundStore.didChange, object: nil)
        frameLayer.contentsGravity = .resize
        frameLayer.magnificationFilter = .linear
        frameLayer.minificationFilter = .trilinear
        frameLayer.borderWidth = 1
        frameLayer.borderColor = NSColor(white: 1, alpha: 0.35).cgColor
        frameLayer.shadowColor = NSColor.black.cgColor
        frameLayer.shadowOpacity = 0.45
        frameLayer.shadowRadius = 8
        frameLayer.shadowOffset = CGSize(width: 0, height: -2)
        frameLayer.masksToBounds = false
        root.addSublayer(frameLayer)
        matchRefLayer.contentsGravity = .resize
        matchRefLayer.isHidden = true
        root.addSublayer(matchRefLayer)
        outlineLayer.fillColor = nil
        outlineLayer.strokeColor = NSColor(srgbRed: 1, green: 0.85, blue: 0.31, alpha: 1).cgColor
        outlineLayer.lineWidth = 1.5
        outlineLayer.isHidden = true
        handleLayer.fillColor = NSColor.white.cgColor
        handleLayer.strokeColor = NSColor(white: 0, alpha: 0.7).cgColor
        handleLayer.lineWidth = 1
        handleLayer.isHidden = true
        guideLayer.fillColor = nil
        guideLayer.strokeColor = NSColor(white: 1, alpha: 0.6).cgColor
        guideLayer.lineWidth = 1
        guideLayer.isHidden = true
        gridGuideLayer.fillColor = nil
        gridGuideLayer.strokeColor = NSColor(white: 1, alpha: 0.35).cgColor
        gridGuideLayer.lineWidth = 1
        gridGuideLayer.lineDashPattern = [4, 4]
        gridGuideLayer.isHidden = true
        snapLineLayer.fillColor = nil
        snapLineLayer.strokeColor = NSColor(srgbRed: 1, green: 0.6, blue: 0.2, alpha: 1).cgColor
        snapLineLayer.lineWidth = 1
        snapLineLayer.isHidden = true
        warpLineLayer.fillColor = nil
        warpLineLayer.strokeColor = NSColor(srgbRed: 0.35, green: 0.8, blue: 1, alpha: 0.9).cgColor
        warpLineLayer.lineWidth = 1
        warpLineLayer.isHidden = true
        warpHandleLayer.fillColor = NSColor.white.cgColor
        warpHandleLayer.strokeColor = NSColor(srgbRed: 0.1, green: 0.45, blue: 0.7, alpha: 1).cgColor
        warpHandleLayer.lineWidth = 1.25
        warpHandleLayer.isHidden = true
        penLineLayer.fillColor = nil
        penLineLayer.strokeColor = NSColor(srgbRed: 1, green: 0.45, blue: 0.75, alpha: 0.95).cgColor
        penLineLayer.lineWidth = 1.25
        penLineLayer.isHidden = true
        penHandleLayer.fillColor = NSColor.white.cgColor
        penHandleLayer.strokeColor = NSColor(srgbRed: 0.75, green: 0.15, blue: 0.45, alpha: 1).cgColor
        penHandleLayer.lineWidth = 1.25
        penHandleLayer.isHidden = true
        screenFitLineLayer.fillColor = nil
        screenFitLineLayer.strokeColor = NSColor(srgbRed: 0.2, green: 0.9, blue: 0.45, alpha: 0.95).cgColor
        screenFitLineLayer.lineWidth = 1.5
        screenFitLineLayer.isHidden = true
        screenFitHandleLayer.fillColor = NSColor.white.cgColor
        screenFitHandleLayer.strokeColor = NSColor(srgbRed: 0.05, green: 0.55, blue: 0.25, alpha: 1).cgColor
        screenFitHandleLayer.lineWidth = 1.25
        screenFitHandleLayer.isHidden = true
        motionPathLineLayer.fillColor = nil
        motionPathLineLayer.strokeColor = NSColor(srgbRed: 0.65, green: 0.5, blue: 1, alpha: 0.95).cgColor
        motionPathLineLayer.lineWidth = 1.5
        motionPathLineLayer.isHidden = true
        motionPathPointLayer.fillColor = NSColor.white.cgColor
        motionPathPointLayer.strokeColor = NSColor(srgbRed: 0.65, green: 0.5, blue: 1, alpha: 1).cgColor
        motionPathPointLayer.lineWidth = 1.25
        motionPathPointLayer.isHidden = true
        motionPathCurrentLayer.fillColor = NSColor(srgbRed: 0.65, green: 0.5, blue: 1, alpha: 1).cgColor
        motionPathCurrentLayer.strokeColor = NSColor.white.cgColor
        motionPathCurrentLayer.lineWidth = 1.25
        motionPathCurrentLayer.isHidden = true
        root.addSublayer(guideLayer)
        root.addSublayer(gridGuideLayer)
        matchGuideLayer.fillColor = nil
        matchGuideLayer.strokeColor = NSColor.systemOrange.cgColor
        matchGuideLayer.lineWidth = 1
        matchGuideLayer.isHidden = true
        root.addSublayer(matchGuideLayer)
        pseudoCameraLayer.fillColor = nil
        pseudoCameraLayer.strokeColor = NSColor(srgbRed: 0.25, green: 0.85, blue: 0.75, alpha: 1).cgColor
        pseudoCameraLayer.lineWidth = 1.5
        pseudoCameraLayer.isHidden = true
        root.addSublayer(pseudoCameraLayer)
        root.addSublayer(snapLineLayer)
        root.addSublayer(outlineLayer)
        root.addSublayer(handleLayer)
        root.addSublayer(warpLineLayer)
        root.addSublayer(warpHandleLayer)
        root.addSublayer(penLineLayer)
        root.addSublayer(penHandleLayer)
        root.addSublayer(screenFitLineLayer)
        root.addSublayer(screenFitHandleLayer)
        root.addSublayer(motionPathLineLayer)
        root.addSublayer(motionPathPointLayer)
        root.addSublayer(motionPathCurrentLayer)
        NotificationCenter.default.addObserver(self, selector: #selector(guidesChanged), name: PreviewGuideStore.didChange, object: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    private var rootLayer: CALayer?

    /// 背景色(単色)。
    static func cgColor(for b: PreviewBackground) -> CGColor {
        parseHexColor(b.hex) ?? NSColor(white: 0.12, alpha: 1).cgColor
    }

    /// 現在の背景色(試験用)。
    var backgroundColorForTest: CGColor? { rootLayer?.backgroundColor }

    @objc private func backgroundChanged() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rootLayer?.backgroundColor = Self.cgColor(for: PreviewBackgroundStore.current)
        CATransaction.commit()
    }

    @objc private func guidesChanged() { redrawGuides() }

    // MARK: 位置合わせガイド（仕様 06）

    /// プレビューに出すガイド一式と表示の状態（アプリ側の表示状態つき）。
    private var matchGuideState: (guide: MatchGuide?, shown: Bool, imageShown: Bool, opacity: Double)?
    /// 基準画像の読み込み済みキャッシュ（base64 文字列が鍵）。
    private var matchRefKey: String?
    private var matchRefImage: CGImage?

    func updateMatchGuide(guide: MatchGuide?, shown: Bool, imageShown: Bool, opacity: Double) {
        matchGuideState = (guide, shown, imageShown, opacity)
        if let b64 = guide?.imageBase64 {
            if b64 != matchRefKey {
                matchRefKey = b64
                matchRefImage = nil
                if let data = Data(base64Encoded: b64),
                   let srcImg = CGImageSourceCreateWithData(data as CFData, nil) {
                    matchRefImage = CGImageSourceCreateImageAtIndex(srcImg, 0, nil)
                }
            }
        } else {
            matchRefKey = nil
            matchRefImage = nil
        }
        redrawMatchGuide()
    }

    /// 線と被写体枠は画面に固定（カメラを通さない）。座標は左上原点・下向き → 画面座標は y を返す。
    private func redrawMatchGuide() {
        guard let st = matchGuideState, let g = st.guide, st.shown else {
            matchGuideLayer.isHidden = true
            matchRefLayer.isHidden = true
            return
        }
        let rect = frameLayer.frame
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if st.imageShown, let img = matchRefImage {
            matchRefLayer.isHidden = false
            matchRefLayer.frame = rect
            matchRefLayer.contents = img
            matchRefLayer.opacity = Float(min(1, max(0, st.opacity)))
        } else {
            matchRefLayer.isHidden = true
        }
        let path = CGMutablePath()
        for x in g.verticalLines {
            let sx = rect.minX + CGFloat(x) * rect.width
            path.move(to: CGPoint(x: sx, y: rect.minY))
            path.addLine(to: CGPoint(x: sx, y: rect.maxY))
        }
        for y in g.horizontalLines {
            let sy = rect.maxY - CGFloat(y) * rect.height
            path.move(to: CGPoint(x: rect.minX, y: sy))
            path.addLine(to: CGPoint(x: rect.maxX, y: sy))
        }
        let b = g.subjectBox
        path.addRect(CGRect(x: rect.minX + CGFloat(b.cx - b.w / 2) * rect.width,
                            y: rect.maxY - CGFloat(b.cy + b.h / 2) * rect.height,
                            width: CGFloat(b.w) * rect.width,
                            height: CGFloat(b.h) * rect.height))
        matchGuideLayer.frame = bounds
        matchGuideLayer.path = path
        matchGuideLayer.isHidden = false
        CATransaction.commit()
    }

    // MARK: 擬似カメラロールの窓（仕様 07。主プレビューへの重ね表示）

    /// 主プレビューに出す窓（キャンバス画素の枠）。nil なら出さない。
    private var pseudoCameraTarget: PreviewPseudoCameraTarget?

    func updatePseudoCameraWindow(_ t: PreviewPseudoCameraTarget?) {
        pseudoCameraTarget = t
        redrawPseudoCameraWindow()
    }

    /// 窓の枠を描く。座標は選択枠と同じくプロジェクトのカメラを通す（viewPoint）。
    private func redrawPseudoCameraWindow() {
        guard let t = pseudoCameraTarget, frameLayer.frame.width > 0 else {
            CATransaction.begin(); CATransaction.setDisableActions(true)
            pseudoCameraLayer.isHidden = true
            CATransaction.commit()
            return
        }
        let corners = t.box.corners.map { viewPoint($0, canvas: t.canvas) }
        let path = CGMutablePath()
        path.addLines(between: corners + [corners[0]])
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pseudoCameraLayer.path = path
        pseudoCameraLayer.isHidden = false
        CATransaction.commit()
    }

    /// ガイド線を描き直す(枠の位置・大きさ・設定が変わったとき)。ガイドが無ければ隠す。
    /// セーフ領域と中心線は実線(guideLayer)、分割グリッド線だけ点線・控えめな濃さの別レイヤー(gridGuideLayer)。
    private func redrawGuides() {
        let guides = PreviewGuide.effective(PreviewGuideStore.current, visible: PreviewGuideStore.isVisible)
        let canvas = aspect
        guard !guides.isEmpty, frameLayer.frame.width > 0 else {
            CATransaction.begin(); CATransaction.setDisableActions(true)
            guideLayer.isHidden = true
            gridGuideLayer.isHidden = true
            CATransaction.commit()
            return
        }
        let solid = CGMutablePath()
        for r in GuideGeometry.safeRects(guides, canvas: canvas) {
            let a = screenViewPoint(CGPoint(x: r.minX, y: r.minY), canvas: canvas), b = screenViewPoint(CGPoint(x: r.maxX, y: r.maxY), canvas: canvas)
            solid.addRect(CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y)))
        }
        for l in GuideGeometry.lines(guides.intersection([.center]), canvas: canvas) {
            solid.move(to: screenViewPoint(l.from, canvas: canvas))
            solid.addLine(to: screenViewPoint(l.to, canvas: canvas))
        }
        let grid = CGMutablePath()
        for l in GuideGeometry.gridLines(guides, canvas: canvas) {
            grid.move(to: screenViewPoint(l.from, canvas: canvas))
            grid.addLine(to: screenViewPoint(l.to, canvas: canvas))
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        guideLayer.path = solid
        guideLayer.isHidden = solid.isEmpty
        gridGuideLayer.path = grid
        gridGuideLayer.isHidden = grid.isEmpty
        CATransaction.commit()
    }

    /// 吸着した線を描き直す(ドラッグ中だけ。吸着が無ければ隠す)。
    private func redrawSnapLines() {
        guard let o = overlay, snappedVertical != nil || snappedHorizontal != nil else {
            CATransaction.begin(); CATransaction.setDisableActions(true)
            snapLineLayer.isHidden = true
            CATransaction.commit()
            return
        }
        let path = CGMutablePath()
        if let x = snappedVertical {
            path.move(to: viewPoint(CGPoint(x: x, y: 0), canvas: o.canvas))
            path.addLine(to: viewPoint(CGPoint(x: x, y: o.canvas.height), canvas: o.canvas))
        }
        if let y = snappedHorizontal {
            path.move(to: viewPoint(CGPoint(x: 0, y: y), canvas: o.canvas))
            path.addLine(to: viewPoint(CGPoint(x: o.canvas.width, y: y), canvas: o.canvas))
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        snapLineLayer.path = path
        snapLineLayer.isHidden = false
        CATransaction.commit()
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        frameLayer.contentsScale = window?.backingScaleFactor ?? 2
    }

    /// 最初のフレームが来るまで(と解像度が変わった直後)は、背景色の枠だけを出す。
    func setPlaceholder(project: Project) {
        if !hasImage {
            aspect = CGSize(width: max(1, project.width), height: max(1, project.height))
            frameLayer.backgroundColor = parseHexColor(project.bg) ?? NSColor.black.cgColor
            relayout()
        }
    }

    func show(image: CGImage) {
        hasImage = true
        aspect = CGSize(width: image.width, height: image.height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frameLayer.contents = image
        frameLayer.backgroundColor = nil
        CATransaction.commit()
        relayout()
    }

    override func layout() {
        super.layout()
        relayout()
    }

    // MARK: 選択枠と直接操作

    /// 出力画面の画素 → ビューの座標(ビューは y 上向き、キャンバスは y 下向き)。カメラは通さない
    /// (ガイド線のように、画面に固定して出すもの用)。
    func screenViewPoint(_ p: CGPoint, canvas: CGSize) -> CGPoint {
        let f = frameLayer.frame
        return CGPoint(x: f.minX + p.x / canvas.width * f.width, y: f.maxY - p.y / canvas.height * f.height)
    }

    func screenCanvasPoint(_ v: CGPoint, canvas: CGSize) -> CGPoint {
        let f = frameLayer.frame
        guard f.width > 0, f.height > 0 else { return .zero }
        return CGPoint(x: (v.x - f.minX) / f.width * canvas.width, y: (f.maxY - v.y) / f.height * canvas.height)
    }

    /// 今のコマのカメラ(既定の状態なら nil)。クリップの位置はカメラ前のキャンバス座標なので、
    /// 枠・取っ手の表示と当たり判定はこれを通す(第6波 B-4: カメラ使用時に見た目とクリック位置がずれていた)。
    var cameraState: CameraState? {
        guard let m = model, let cam = m.project.camera else { return nil }
        let st = cam.state(at: m.currentTime)
        return st.isIdentity ? nil : st
    }

    /// カメラ前のキャンバスの画素 → ビューの座標(カメラ → 画面の順)。
    func viewPoint(_ p: CGPoint, canvas: CGSize) -> CGPoint {
        guard let st = cameraState else { return screenViewPoint(p, canvas: canvas) }
        return screenViewPoint(CameraMath.map(p, state: st, width: Double(canvas.width), height: Double(canvas.height)), canvas: canvas)
    }

    /// ビューの座標 → カメラ前のキャンバスの画素(`viewPoint` の逆)。
    func canvasPoint(_ v: CGPoint, canvas: CGSize) -> CGPoint {
        let q = screenCanvasPoint(v, canvas: canvas)
        guard let st = cameraState, frameLayer.frame.width > 0 else { return q }
        return CameraMath.unmap(q, state: st, width: Double(canvas.width), height: Double(canvas.height))
    }

    /// カメラの拡大率(画面の距離 → キャンバスの距離の換算用)。
    private var cameraZoom: Double { max(1e-6, cameraState?.zoom ?? 1) }

    func updateOverlay(_ t: PreviewOverlayTarget?) {
        if manipulation != nil { overlay = t ?? overlay; redrawOverlay(); return }   // ドラッグ中は枠を作り直さない(動きに追従して描き直すだけ)
        overlay = t
        redrawOverlay()
    }

    private func redrawOverlay() {
        guard let o = overlay, o.canvas.width > 0, frameLayer.frame.width > 0 else {
            outlineLayer.isHidden = true; handleLayer.isHidden = true
            warpLineLayer.isHidden = true; warpHandleLayer.isHidden = true
            penLineLayer.isHidden = true; penHandleLayer.isHidden = true
            screenFitLineLayer.isHidden = true; screenFitHandleLayer.isHidden = true
            motionPathLineLayer.isHidden = true; motionPathPointLayer.isHidden = true; motionPathCurrentLayer.isHidden = true
            return
        }
        redrawWarpHandles(o)
        redrawPenHandles(o)
        redrawScreenFitHandles(o)
        redrawMotionPath(o)
        let corners = o.box.corners.map { viewPoint($0, canvas: o.canvas) }
        let rot = viewPoint(o.box.rotationHandle, canvas: o.canvas)
        let top = viewPoint(CGPoint(x: (o.box.corners[0].x + o.box.corners[1].x) / 2, y: (o.box.corners[0].y + o.box.corners[1].y) / 2), canvas: o.canvas)
        let outline = CGMutablePath()
        outline.addLines(between: corners + [corners[0]])
        outline.move(to: top); outline.addLine(to: rot)
        let handles = CGMutablePath()
        for c in corners { handles.addRect(CGRect(x: c.x - 4, y: c.y - 4, width: 8, height: 8)) }
        handles.addEllipse(in: CGRect(x: rot.x - 5, y: rot.y - 5, width: 10, height: 10))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        outlineLayer.path = outline
        handleLayer.path = handles
        outlineLayer.isHidden = false; handleLayer.isHidden = false
        CATransaction.commit()
    }

    /// 変形の取っ手を描く: 格子の線、ピンの元の位置(小さい丸)と現在位置への線、固定ピンの輪、
    /// 動かせる取っ手(メッシュは四角、ピンは丸)。変形が無ければ両レイヤーを隠す。
    private func redrawWarpHandles(_ o: PreviewOverlayTarget) {
        guard !o.warpHandles.isEmpty else {
            CATransaction.begin(); CATransaction.setDisableActions(true)
            warpLineLayer.isHidden = true; warpHandleLayer.isHidden = true
            CATransaction.commit()
            return
        }
        func vp(_ p: WarpPoint) -> CGPoint { viewPoint(WarpDrag.canvasPoint(p, box: o.box), canvas: o.canvas) }
        let lines = CGMutablePath()
        if o.meshCols > 1, o.meshRows > 1 {
            func meshPt(_ i: Int) -> CGPoint? {
                o.warpHandles.first { $0.kind == .mesh(i) }.map { vp($0.position) }
            }
            for r in 0..<o.meshRows {
                for c in 0..<(o.meshCols - 1) {
                    if let a = meshPt(r * o.meshCols + c), let b = meshPt(r * o.meshCols + c + 1) { lines.move(to: a); lines.addLine(to: b) }
                }
            }
            for c in 0..<o.meshCols {
                for r in 0..<(o.meshRows - 1) {
                    if let a = meshPt(r * o.meshCols + c), let b = meshPt((r + 1) * o.meshCols + c) { lines.move(to: a); lines.addLine(to: b) }
                }
            }
        }
        for h in o.warpHandles {
            guard case .pin = h.kind else { continue }
            let cur = vp(h.position), home = vp(h.home)
            if cur != home { lines.move(to: home); lines.addLine(to: cur) }
            lines.addEllipse(in: CGRect(x: home.x - 3, y: home.y - 3, width: 6, height: 6))
            if h.fixed { lines.addEllipse(in: CGRect(x: cur.x - 6, y: cur.y - 6, width: 12, height: 12)) }
        }
        let handles = CGMutablePath()
        for h in o.warpHandles where !h.fixed {
            let c = vp(h.position)
            switch h.kind {
            case .mesh: handles.addRect(CGRect(x: c.x - 4.5, y: c.y - 4.5, width: 9, height: 9))
            case .pin: handles.addEllipse(in: CGRect(x: c.x - 5.5, y: c.y - 5.5, width: 11, height: 11))
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        warpLineLayer.path = lines
        warpHandleLayer.path = handles
        warpLineLayer.isHidden = false; warpHandleLayer.isHidden = false
        CATransaction.commit()
    }

    /// ペンマスクの輪郭と取っ手を描く: 曲線を平らにした輪郭、アンカー(四角)、
    /// ハンドル(丸。アンカーと違う所にあるときだけ、アンカーからの線と一緒に)。
    /// ペンでなければ両レイヤーを隠す。
    private func redrawPenHandles(_ o: PreviewOverlayTarget) {
        guard !o.penPoints.isEmpty else {
            CATransaction.begin(); CATransaction.setDisableActions(true)
            penLineLayer.isHidden = true; penHandleLayer.isHidden = true
            CATransaction.commit()
            return
        }
        func vp(_ x: Double, _ y: Double) -> CGPoint { viewPoint(CGPoint(x: x * o.canvas.width, y: y * o.canvas.height), canvas: o.canvas) }
        let lines = CGMutablePath()
        let poly = ClipMask(shape: "pen", points: o.penPoints).sampledPolygon()
        if poly.count >= 3 {
            lines.move(to: vp(poly[0].x, poly[0].y))
            for p in poly.dropFirst() { lines.addLine(to: vp(p.x, p.y)) }
            lines.closeSubpath()
        }
        for pt in o.penPoints where !pt.isCorner {
            let a = vp(pt.x, pt.y)
            lines.move(to: a); lines.addLine(to: vp(pt.inX, pt.inY))
            lines.move(to: a); lines.addLine(to: vp(pt.outX, pt.outY))
            let ih = vp(pt.inX, pt.inY), oh = vp(pt.outX, pt.outY)
            lines.addEllipse(in: CGRect(x: ih.x - 3, y: ih.y - 3, width: 6, height: 6))
            lines.addEllipse(in: CGRect(x: oh.x - 3, y: oh.y - 3, width: 6, height: 6))
        }
        let handles = CGMutablePath()
        for pt in o.penPoints {
            let c = vp(pt.x, pt.y)
            handles.addRect(CGRect(x: c.x - 4.5, y: c.y - 4.5, width: 9, height: 9))
            if !pt.isCorner {
                for h in [vp(pt.inX, pt.inY), vp(pt.outX, pt.outY)] {
                    handles.addEllipse(in: CGRect(x: h.x - 5, y: h.y - 5, width: 10, height: 10))
                }
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        penLineLayer.path = lines
        penHandleLayer.path = handles
        penLineLayer.isHidden = false; penHandleLayer.isHidden = false
        CATransaction.commit()
    }

    /// ペンの取っ手へのヒットテスト(キャンバスの画素)。ハンドルをアンカーより優先する。
    private func penHitTest(_ p: CGPoint, target o: PreviewOverlayTarget) -> PenRef? {
        guard !o.penPoints.isEmpty, o.canvas.width > 0, o.canvas.height > 0 else { return nil }
        let r = hitRadius(canvas: o.canvas)
        func cp(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * o.canvas.width, y: y * o.canvas.height) }
        func hit(_ q: CGPoint) -> Bool { hypot(p.x - q.x, p.y - q.y) <= r }
        for (i, pt) in o.penPoints.enumerated() where !pt.isCorner {
            if hit(cp(pt.inX, pt.inY)) { return PenRef(index: i, part: .inHandle) }
            if hit(cp(pt.outX, pt.outY)) { return PenRef(index: i, part: .outHandle) }
        }
        for (i, pt) in o.penPoints.enumerated() {
            if hit(cp(pt.x, pt.y)) { return PenRef(index: i, part: .anchor) }
        }
        return nil
    }

    /// 当てはめ先の輪郭・候補の枠と、点の取っ手を描く。無ければ両レイヤーを隠す。
    private func redrawScreenFitHandles(_ o: PreviewOverlayTarget) {
        guard !o.screenFitOutlines.isEmpty || !o.screenFitCandidateOutlines.isEmpty else {
            CATransaction.begin(); CATransaction.setDisableActions(true)
            screenFitLineLayer.isHidden = true; screenFitHandleLayer.isHidden = true
            CATransaction.commit()
            return
        }
        func vp(_ p: PlanePoint) -> CGPoint {
            viewPoint(CGPoint(x: p.x * o.canvas.width, y: p.y * o.canvas.height), canvas: o.canvas)
        }
        let lines = CGMutablePath()
        for outline in o.screenFitOutlines + o.screenFitCandidateOutlines where outline.count >= 2 {
            lines.move(to: vp(outline[0]))
            for p in outline.dropFirst() { lines.addLine(to: vp(p)) }
            lines.closeSubpath()
        }
        let handles = CGMutablePath()
        for handle in o.screenFitHandles {
            let c = vp(handle.point)
            handles.addEllipse(in: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10))
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        screenFitLineLayer.path = lines
        screenFitHandleLayer.path = handles
        screenFitLineLayer.isHidden = false; screenFitHandleLayer.isHidden = false
        CATransaction.commit()
    }

    /// 当てはめ先の点の取っ手へのヒットテスト(キャンバスの画素)。
    private func screenFitHitTest(_ p: CGPoint, target o: PreviewOverlayTarget) -> ScreenFitHandleRef? {
        guard !o.screenFitHandles.isEmpty, o.canvas.width > 0, o.canvas.height > 0 else { return nil }
        let r = hitRadius(canvas: o.canvas)
        for handle in o.screenFitHandles {
            let q = CGPoint(x: handle.point.x * o.canvas.width, y: handle.point.y * o.canvas.height)
            if hypot(p.x - q.x, p.y - q.y) <= r { return handle }
        }
        return nil
    }

    /// 経路(モーションパス)の折れ線と制御点を描く。制御点は白塗りの丸、
    /// 再生ヘッド時刻に一致する制御点は紫の塗りつぶしで区別する。
    /// 経路が無ければ全レイヤーを隠す。
    private func redrawMotionPath(_ o: PreviewOverlayTarget) {
        guard o.motionPathLine.count >= 2, !o.motionPathPoints.isEmpty else {
            CATransaction.begin(); CATransaction.setDisableActions(true)
            motionPathLineLayer.isHidden = true; motionPathPointLayer.isHidden = true; motionPathCurrentLayer.isHidden = true
            CATransaction.commit()
            return
        }
        let line = CGMutablePath()
        let pts = o.motionPathLine.map { viewPoint($0, canvas: o.canvas) }
        line.move(to: pts[0])
        for p in pts.dropFirst() { line.addLine(to: p) }
        let handles = CGMutablePath()
        for (i, ref) in o.motionPathPoints.enumerated() where i != o.motionPathCurrentIndex {
            let c = viewPoint(ref.point, canvas: o.canvas)
            handles.addEllipse(in: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10))
        }
        let current = CGMutablePath()
        if let idx = o.motionPathCurrentIndex, o.motionPathPoints.indices.contains(idx) {
            let c = viewPoint(o.motionPathPoints[idx].point, canvas: o.canvas)
            current.addEllipse(in: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10))
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        motionPathLineLayer.path = line
        motionPathPointLayer.path = handles
        motionPathCurrentLayer.path = current
        motionPathLineLayer.isHidden = false; motionPathPointLayer.isHidden = false
        motionPathCurrentLayer.isHidden = o.motionPathCurrentIndex == nil
        CATransaction.commit()
    }

    /// 経路の制御点へのヒットテスト(キャンバスの画素)。当たった点のうち最も近いものを返す。
    private func motionPathHitTest(_ p: CGPoint, target o: PreviewOverlayTarget) -> MotionPathPointRef? {
        guard !o.motionPathPoints.isEmpty, o.canvas.width > 0, o.canvas.height > 0 else { return nil }
        let r = hitRadius(canvas: o.canvas)
        var best: MotionPathPointRef? = nil
        var bestDist = Double.greatestFiniteMagnitude
        for ref in o.motionPathPoints {
            let d = hypot(p.x - ref.point.x, p.y - ref.point.y)
            if d <= r, d < bestDist { best = ref; bestDist = d }
        }
        return best
    }

    /// 取っ手に反応する半径をキャンバスの画素に直したもの。
    private func hitRadius(canvas: CGSize) -> Double {
        let f = frameLayer.frame
        return (f.width > 0 ? Double(Self.handleRadius) * canvas.width / f.width : Double(Self.handleRadius)) / cameraZoom
    }

    /// 試験用: 映像の枠(ビューの座標)。
    var frameForTest: CGRect { frameLayer.frame }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        // mouseUp が届かずに残ったドラッグ(ウインドウが閉じた等)があれば、次の操作の前に確定して Undo に載せる
        if manipulation != nil { endManipulation() }
        // 入力欄にフォーカスが残っていると、Delete・Space がクリップに届かない。プレビューを押したら入力を終える
        if KeyRouter.isTextInput(window?.firstResponder) { window?.makeFirstResponder(nil) }
        let v = convert(event.locationInWindow, from: nil)
        // オブジェクトマスクのクリック指定待ち: 押した場所の対象を種にする(他の操作より優先)
        if let m = model, let pickId = m.objectMaskPickingClipId {
            m.cancelObjectMaskPicking()
            if frameLayer.frame.contains(v) {
                let canvas = CGSize(width: m.project.width, height: m.project.height)
                if canvas.width > 0, canvas.height > 0 {
                    let p = canvasPoint(v, canvas: canvas)
                    m.seedObjectMask(clipId: pickId, atNormalizedPoint: CGPoint(x: p.x / canvas.width, y: p.y / canvas.height))
                }
            }
            return
        }
        // ダブルクリック: 選択中のクリップの中なら、その場所にパペットのピンを打つ(Shift で固定ピン)
        if event.clickCount == 2, addPuppetPinAt(atViewPoint: v, fixed: event.modifierFlags.contains(.shift)) { return }
        // ⌥ クリック: その場所に重なったクリップを手前から奥へ巡回して選ぶ(ドラッグは始めない)
        if event.modifierFlags.contains(.option), pickOverlapping(atViewPoint: v) { return }
        // 選んでいる枠の上なら、そのままドラッグ(移動・拡大・回転)。外なら、押した場所のいちばん手前(枠で選べる種類)を選び、続けてドラッグできる
        if beginManipulation(atViewPoint: v) { return }
        selectTopmost(atViewPoint: v)
    }

    /// 押した場所のいちばん手前(枠で選べる種類: 画像・動画・文字・複合・立ち絵)を選び、その枠でドラッグを始める。
    /// 立ち絵の透明な所は当たらない(奥のクリップを選べる。当たり判定は PreviewPicking.hits が担保する)。何も無ければ選択は変えない。
    @discardableResult
    func selectTopmost(atViewPoint v: CGPoint) -> Bool {
        guard let m = model, !m.isLocked, frameLayer.frame.contains(v) else { return false }
        let canvas = CGSize(width: m.project.width, height: m.project.height)
        guard canvas.width > 0, canvas.height > 0,
              let id = PreviewPicking.hits(in: m.project, at: canvasPoint(v, canvas: canvas), time: m.currentTime, assets: m.assets).first else { return false }
        if m.selectedClipId != id || m.selectedClipIDs.count > 1 { m.selectOnly(id) }
        overlay = PreviewView.overlayTarget(model: m, project: m.project, time: m.currentTime, assets: m.assets)
        redrawOverlay()
        beginManipulation(atViewPoint: v)
        return true
    }

    /// ⌥ クリック: 押した場所(映像の枠の中)に重なるクリップを巡回して選ぶ。選べたら true(重なりが無ければ false で、通常のクリックに戻る)。
    @discardableResult
    func pickOverlapping(atViewPoint v: CGPoint) -> Bool {
        guard let m = model, !m.isLocked, frameLayer.frame.contains(v) else { return false }
        let canvas = CGSize(width: m.project.width, height: m.project.height)
        guard canvas.width > 0, canvas.height > 0 else { return false }
        return m.pickPreviewClip(atCanvasPoint: canvasPoint(v, canvas: canvas))
    }
    /// ダブルクリックした場所(選択中のクリップの中)にパペットのピンを打つ。打てたら true。Undo は 1 回。
    @discardableResult
    func addPuppetPinAt(atViewPoint v: CGPoint, fixed: Bool = false) -> Bool {
        guard let o = overlay, let m = model, !m.isLocked, let c = m.clip(o.clipId), Clip.supportsWarp(c.type) else { return false }
        let p = canvasPoint(v, canvas: o.canvas)
        guard o.box.hitTest(p, radius: 0) != .none else { return false }
        let wp = WarpDrag.warpPoint(canvas: p, box: o.box)
        guard wp.x >= -0.001, wp.x <= 1.001, wp.y >= -0.001, wp.y <= 1.001 else { return false }
        m.addPuppetPin(fixed: fixed, atX: wp.x, atY: wp.y, clipId: c.id)
        return m.clip(c.id)?.puppetWarp != nil
    }

    override func mouseDragged(with event: NSEvent) { dragManipulation(toViewPoint: convert(event.locationInWindow, from: nil), snapRotation: event.modifierFlags.contains(.shift), snapDisabled: event.modifierFlags.contains(.command)) }
    override func mouseUp(with event: NSEvent) { endManipulation() }

    /// 押した: 枠の本体・角・回転の取っ手に当たれば、ドラッグを始める(元のクリップを覚える)。当たらなければ false。
    @discardableResult
    func beginManipulation(atViewPoint v: CGPoint) -> Bool {
        guard let o = overlay, let m = model, !m.isLocked, let c = m.clip(o.clipId) else { return false }
        let p = canvasPoint(v, canvas: o.canvas)
        // ペンマスクの取っ手が一番手前(掴んだら、その点・ハンドルを動かす)
        if let ref = penHitTest(p, target: o) {
            m.beginGesture()
            manipulation = ManipulationDrag(kind: .move, clipId: c.id, start: p, base: c, relTime: min(max(m.currentTime - c.start, 0), c.duration), name: "プレビューでペンマスク", pen: ref)
            return true
        }
        // 当てはめ先の点が次に手前(掴んだら、その点を動かして形を合わせる)
        if let ref = screenFitHitTest(p, target: o) {
            m.beginGesture()
            m.screenFitSelectedRegionId = ref.regionId
            manipulation = ManipulationDrag(kind: .move, clipId: c.id, start: p, base: c, relTime: min(max(m.currentTime - c.start, 0), c.duration), name: "当てはめ先の形", screenFit: ref)
            return true
        }
        // 変形の取っ手が次に手前(掴んだら、その点・ピンを動かす。通常の移動・拡大・回転より優先)
        if let h = WarpDrag.hitTest(p, handles: o.warpHandles, box: o.box, radius: hitRadius(canvas: o.canvas)) {
            m.beginGesture()
            manipulation = ManipulationDrag(kind: .move, clipId: c.id, start: p, base: c, relTime: min(max(m.currentTime - c.start, 0), c.duration), name: "プレビューで変形", warp: h.kind)
            return true
        }
        // 経路の制御点が次に手前(掴んだら、その制御点の値を両軸同時に動かす。時刻は動かさない)。
        // 制御点が枠の角・回転ハンドルと重なる場合も経路側が勝つ(制御点は小さい点対象で意図が明確なため)
        if let mp = motionPathHitTest(p, target: o) {
            m.beginGesture()
            manipulation = ManipulationDrag(kind: .move, clipId: c.id, start: p, base: c, relTime: min(max(m.currentTime - c.start, 0), c.duration), name: "プレビューで経路の制御点", motionPath: mp.t, motionPathPoint: mp.point)
            snapTargets = collectSnapTargets(excluding: c.id, canvas: o.canvas)
            snapBaseBox = nil
            snappedVertical = nil; snappedHorizontal = nil; redrawSnapLines()
            return true
        }
        let kind: DirectManipulation.Kind, name: String
        switch o.box.hitTest(p, radius: hitRadius(canvas: o.canvas)) {
        case .body: kind = .move; name = "プレビューで移動"
        case .corner: kind = .scale; name = "プレビューで拡大"
        case .rotation: kind = .rotate; name = "プレビューで回転"
        case .none: return false
        }
        m.beginGesture()           // 再生を止め、元の状態を覚える
        var acc: RotationAccumulator? = nil
        if kind == .rotate { var a = RotationAccumulator(); a.add(point: p, center: o.box.center); acc = a }
        manipulation = ManipulationDrag(kind: kind, clipId: c.id, start: p, base: c, relTime: min(max(m.currentTime - c.start, 0), c.duration), name: name, rotationAccumulator: acc)
        // スナップ先はドラッグ開始時に一度だけ集めて固定する(移動・拡縮のみ。回転は従来の Shift 15 度刻みだけ)
        if kind == .move || kind == .scale {
            snapTargets = collectSnapTargets(excluding: c.id, canvas: o.canvas)
            snapBaseBox = o.box
        } else {
            snapTargets = nil; snapBaseBox = nil
        }
        snappedVertical = nil; snappedHorizontal = nil; redrawSnapLines()
        return true
    }

    /// スナップ先を集める(ドラッグ開始時に一度だけ): キャンバスの端・中心、表示中のガイド線、
    /// 同じ時刻に見えている他のクリップ(枠で選べる種類で、不透明なもの)の枠。集める計算は Core の PreviewSnap。
    private func collectSnapTargets(excluding clipId: String, canvas: CGSize) -> PreviewSnap.Targets {
        guard let m = model else { return PreviewSnap.targets(canvas: canvas, guides: PreviewGuide.effective(PreviewGuideStore.current, visible: PreviewGuideStore.isVisible)) }
        let renderer = Renderer(project: m.project, assets: m.assets)
        var boxes: [TransformBox] = []
        for id in PreviewPicking.stack(in: m.project, at: m.currentTime) where id != clipId {
            guard let loc = ClipEditing.locate(id, in: m.project) else { continue }
            let c = m.project.tracks[loc.track].clips[loc.index]
            guard PreviewPicking.isPickable(c.type),
                  Animation.value(of: "opacity", in: c, at: m.currentTime - c.start) > 0.001,
                  let size = renderer.objectSize(of: c, at: m.currentTime) else { continue }
            boxes.append(TransformBox.make(clip: c, objectSize: size, at: m.currentTime - c.start, canvas: canvas))
        }
        return PreviewSnap.targets(canvas: canvas, guides: PreviewGuide.effective(PreviewGuideStore.current, visible: PreviewGuideStore.isVisible), otherBoxes: boxes, camera: cameraState)
    }

    /// 吸着の閾値をキャンバスの画素に直したもの(画面の 8pt 相当)。
    private func snapThreshold(canvas: CGSize) -> Double {
        let f = frameLayer.frame
        return (f.width > 0 ? Double(Self.snapThresholdPoints) * canvas.width / f.width : Double(Self.snapThresholdPoints)) / cameraZoom
    }

    func dragManipulation(toViewPoint v: CGPoint, snapRotation: Bool = false, snapDisabled: Bool = false) {
        guard let d = manipulation, let o = overlay, let m = model, let base = m.gestureBase,
              let loc = ClipEditing.locate(d.clipId, in: base) else { return }
        var p = canvasPoint(v, canvas: o.canvas)
        let c: Clip
        if let ref = d.screenFit {
            // ドラッグ開始時のクリップから毎回計算する(その時刻にキーフレームを打って形を直す)
            var cc = d.base
            if var regions = cc.screenFitRegions,
               let i = regions.firstIndex(where: { $0.id == ref.regionId }),
               o.canvas.width > 0, o.canvas.height > 0 {
                let point = PlanePoint(x: p.x / o.canvas.width, y: p.y / o.canvas.height)
                regions[i] = ScreenFitEditing.settingPoint(regions[i], index: ref.index, to: point,
                                                           at: d.relTime, tolerance: m.keyTolerance)
                cc.screenFitRegions = regions
            }
            c = cc
        } else if let pref = d.pen {
            // ドラッグ開始時のクリップから毎回計算する(アンカーはハンドルごと、ハンドルは単独で動く)
            var cc = d.base
            if var mask = cc.mask, mask.shape == "pen", mask.points.indices.contains(pref.index), o.canvas.width > 0, o.canvas.height > 0 {
                let nx = min(max(p.x / o.canvas.width, 0), 1), ny = min(max(p.y / o.canvas.height, 0), 1)
                var pt = mask.points[pref.index]
                switch pref.part {
                case .anchor:
                    let dx = nx - pt.x, dy = ny - pt.y
                    pt.x = nx; pt.y = ny
                    pt.inX += dx; pt.inY += dy; pt.outX += dx; pt.outY += dy
                case .inHandle: pt.inX = nx; pt.inY = ny
                case .outHandle: pt.outX = nx; pt.outY = ny
                }
                mask.points[pref.index] = pt.normalized
                cc.mask = mask
            }
            c = cc
        } else if let wk = d.warp {
            c = WarpDrag.apply(wk, to: d.base, at: d.relTime, tolerance: m.keyTolerance, canvas: p, box: o.box)
        } else if let tau = d.motionPath, let startPt = d.motionPathPoint {
            // 経路の制御点: 開始時の制御点位置 + ポインタ移動量が目標点。
            // 点のスナップは PreviewSnap.snapPoint(拡縮ドラッグと同じ入口)。
            // 書き込みの意味論(事前補完・変わった軸だけ・実効 Ease の引き継ぎ)は
            // Core の MotionPathEditing が担保する。
            if o.canvas.width > 0, o.canvas.height > 0 {
                var target = CGPoint(x: startPt.x + (p.x - d.start.x), y: startPt.y + (p.y - d.start.y))
                var vLine: Double?, hLine: Double?
                if PreviewSnapStore.current, !snapDisabled, let targets = snapTargets {
                    let r = PreviewSnap.snapPoint(target, targets: targets, threshold: snapThreshold(canvas: o.canvas))
                    target = r.point
                    vLine = r.verticalLine; hLine = r.horizontalLine
                }
                snappedVertical = vLine; snappedHorizontal = hLine
                redrawSnapLines()
                let startPos = Animation.position(in: d.base, at: tau)
                // 「値が変わった」判定の閾値: 画面の 1pt 相当を位置値の単位へ換算
                // (1pt はキャンバス画素で canvas/frame、その割合は 1/frame の寸法)
                let f = frameLayer.frame
                let thX = (f.width > 0 ? 1 / Double(f.width) : 0) / cameraZoom
                let thY = (f.height > 0 ? 1 / Double(f.height) : 0) / cameraZoom
                c = MotionPathEditing.movedControlPoint(
                    in: d.base, at: tau, start: startPos,
                    toX: startPos.x + (target.x - startPt.x) / o.canvas.width,
                    toY: startPos.y + (target.y - startPt.y) / o.canvas.height,
                    thresholdX: thX, thresholdY: thY, tolerance: m.keyTolerance)
            } else {
                c = d.base
            }
        } else {
            // スナップ: ポインタ位置を補正してから DirectManipulation.apply に渡す(設定 ON のときだけ。⌘ 押下中は一時無効)
            var vLine: Double?, hLine: Double?
            if PreviewSnapStore.current, !snapDisabled, let targets = snapTargets, let baseBox = snapBaseBox {
                let threshold = snapThreshold(canvas: o.canvas)
                switch d.kind {
                case .move:
                    let r = PreviewSnap.snapMove(box: baseBox, delta: CGPoint(x: p.x - d.start.x, y: p.y - d.start.y), targets: targets, threshold: threshold)
                    p = CGPoint(x: d.start.x + r.delta.x, y: d.start.y + r.delta.y)
                    vLine = r.verticalLine; hLine = r.horizontalLine
                case .scale:
                    let r = PreviewSnap.snapPoint(p, targets: targets, threshold: threshold)
                    p = r.point
                    vLine = r.verticalLine; hLine = r.horizontalLine
                case .rotate:
                    break   // 回転は吸着しない(Shift の 15 度刻みだけ)
                }
            }
            snappedVertical = vLine; snappedHorizontal = hLine
            redrawSnapLines()
            if d.kind == .rotate, var acc = d.rotationAccumulator {
                // 回転の中心はドラッグ中に動かないので o.box.center(開始時と同じ値)を使う。累積は本体へ書き戻す。
                acc.add(point: p, center: o.box.center)
                manipulation?.rotationAccumulator = acc
                c = DirectManipulation.applyRotationDelta(acc.totalDegrees, to: d.base, at: d.relTime, tolerance: m.keyTolerance, snapRotation: snapRotation)
            } else {
                c = DirectManipulation.apply(d.kind, to: d.base, at: d.relTime, tolerance: m.keyTolerance, from: d.start, to: p, canvas: o.canvas, snapRotation: snapRotation)
            }
        }
        var pr = base
        pr.tracks[loc.track].clips[loc.index] = c
        m.updateGesture(pr)
    }

    func endManipulation() {
        guard let d = manipulation else { return }
        manipulation = nil
        snapTargets = nil; snapBaseBox = nil
        snappedVertical = nil; snappedHorizontal = nil; redrawSnapLines()   // 吸着の線はドラッグ終了で消す
        model?.commitGesture(d.name)       // 変わっていれば 1 回の Undo
    }

    private func relayout() {
        let avail = bounds.insetBy(dx: 12, dy: 12)
        guard avail.width > 4, avail.height > 4, aspect.width > 0, aspect.height > 0 else { return }
        let k = min(avail.width / aspect.width, avail.height / aspect.height)
        let w = (aspect.width * k).rounded(), h = (aspect.height * k).rounded()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frameLayer.frame = CGRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h)
        CATransaction.commit()
        redrawOverlay()
        redrawGuides()
        redrawMatchGuide()
        redrawPseudoCameraWindow()
    }
}
