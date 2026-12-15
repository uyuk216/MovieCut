import AppKit
import UniformTypeIdentifiers
import MovieCutCore

/// ファイル ▸ PSDを読み込む…(と、素材の追加・ドロップで .psd を受けたとき)。
/// 見えるレイヤーを 1 枚ずつ画像クリップにする(または統合して 1 枚)。画像は Application Support の PSDCache に、
/// パス + 更新日時 + サイズで決まるフォルダへ PNG で書く。Undo は 1 回。
extension ProjectModel {
    static var psdCacheRoot: URL? {
        DataLocations.current.psdCache
    }

    func chooseAndImportPSD() {
        guard !isLocked else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        if let t = UTType(filenameExtension: "psd") { panel.allowedContentTypes = [t] }
        panel.title = L10n.t("PSDを読み込む")
        let run: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
            guard resp == .OK else { return }
            let urls = panel.urls
            Task { @MainActor in _ = await self?.importPSDFiles(urls: urls) }
        }
        FilePanelPresenter.shared.present(panel, window: window, completion: run)
    }

    /// 選択肢のシートを出して取り込む(ファイルごと)。置いたクリップの id を返す。
    @discardableResult
    func importPSDFiles(urls: [URL], at time: Double? = nil) async -> [String] {
        var all: [String] = []
        for u in urls where PSDImporter.isPSD(path: u.path) {
            guard !isLocked else { break }
            let doc: PSDDocument
            let fileAttributes: (modified: Date?, size: Int64?)
            do { (doc, fileAttributes) = try await Self.loadPSD(u) } catch {
                errorTitle = "PSDを読み込めませんでした"
                errorMessage = "\(u.lastPathComponent): \((error as? PSDError)?.description ?? error.localizedDescription)"
                continue
            }
            let chosen: PSDImportMode?
            if let ov = psdModeOverride { chosen = ov(u, doc) } else { chosen = await askPSDMode(url: u, doc: doc) }
            guard let mode = chosen else { continue }
            all += await importPSD(document: doc, url: u, mode: mode, at: time, fileAttributes: fileAttributes)
        }
        return all
    }

    nonisolated static func loadPSD(_ url: URL) async throws -> (document: PSDDocument, fileAttributes: (modified: Date?, size: Int64?)) {
        try await Task.detached {
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            let doc = try PSDParser.parse(Data(contentsOf: url, options: .mappedIfSafe))
            return (document: doc, fileAttributes: (modified: attrs?[.modificationDate] as? Date, size: (attrs?[.size] as? NSNumber)?.int64Value))
        }.value
    }

    /// シートなしで取り込む(テスト・自動化用)。
    @discardableResult
    func importPSD(url: URL, mode: PSDImportMode, at time: Double? = nil, cacheRoot: URL? = nil) async -> [String] {
        guard !isLocked else { return [] }
        do {
            let (doc, fileAttributes) = try await Self.loadPSD(url)
            return await importPSD(document: doc, url: url, mode: mode, at: time, cacheRoot: cacheRoot, fileAttributes: fileAttributes)
        } catch {
            errorTitle = "PSDを読み込めませんでした"
            errorMessage = "\(url.lastPathComponent): \((error as? PSDError)?.description ?? error.localizedDescription)"
            return []
        }
    }

    @discardableResult
    func importPSD(document doc: PSDDocument, url: URL, mode: PSDImportMode, at time: Double? = nil, cacheRoot: URL? = nil, fileAttributes: (modified: Date?, size: Int64?)? = nil) async -> [String] {
        guard !isLocked else { return [] }
        guard let root = cacheRoot ?? psdCacheRootOverride ?? Self.psdCacheRoot else { statusText = "PSDの画像を置く場所を作れませんでした"; return [] }
        // モード選択中に保存されても、読み込んだ世代の属性で鍵を作る(渡された場合)。未指定のときだけ現在の属性を使う。
        let attributes: (modified: Date?, size: Int64?)
        if let fileAttributes {
            attributes = fileAttributes
        } else {
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            attributes = (modified: attrs?[.modificationDate] as? Date, size: (attrs?[.size] as? NSNumber)?.int64Value)
        }
        let key = PSDImporter.cacheKey(path: url.path, modified: attributes.modified, size: attributes.size)
        let dir = root.appendingPathComponent(key, isDirectory: true)
        let (w, h) = (project.width, project.height)
        let plan: PSDImportPlan
        do {
            plan = try await Task.detached { try PSDImporter.prepare(doc, mode: mode, canvasWidth: w, canvasHeight: h, cacheDir: dir) }.value
        } catch {
            errorTitle = "PSDを読み込めませんでした"
            errorMessage = "\(url.lastPathComponent): \((error as? PSDError)?.description ?? error.localizedDescription)"
            return []
        }
        guard !plan.items.isEmpty else {
            statusText = plan.hiddenSkipped > 0 ? "見えるレイヤーがありません(非表示 \(plan.hiddenSkipped) 枚)" : "読み込めるレイヤーがありません"
            return []
        }
        let t = max(0, time ?? currentTime)
        var ids: [String] = []
        let applied = edit("PSDの読み込み") { p in
            ids = PSDImporter.place(plan.items, at: t, in: &p)
            UnusedMedia.register(plan.items.map(\.path), in: &p)
        }
        // edit は本文を実行してから断ることがある(ロック違反)。そのとき ids は代入済みでも配置されていない。
        // 断った理由(状態欄)は edit が出しているので、成功文言で上書きしない
        guard applied, !ids.isEmpty else { return [] }
        selectedClipId = ids.last
        var s = mode == .flattened ? "PSDを統合して 1 枚で読み込みました" : "PSDのレイヤーを \(ids.count) 枚読み込みました"
        if plan.usedComposite { s += "(レイヤーを読めなかったため統合画像で代用)" }
        if plan.hiddenSkipped > 0 { s += "。非表示 \(plan.hiddenSkipped) 枚は読み込みませんでした" }
        statusText = s
        return ids
    }

    /// 「レイヤーを分けて読み込む」「統合して1枚」を選ぶシート。キャンセルは nil。
    private func askPSDMode(url: URL, doc: PSDDocument) async -> PSDImportMode? {
        let layers = doc.contentLayers
        let hidden = layers.filter { !$0.effectivelyVisible }.count
        let alert = NSAlert()
        alert.messageText = L10n.t("PSDを読み込む")
        var info = "\(url.lastPathComponent)(\(doc.width)×\(doc.height))"
        if layers.isEmpty {
            info += "\nレイヤーを読み取れなかったため、統合した 1 枚で読み込みます。"
        } else {
            info += "\nレイヤー \(layers.count) 枚(うち非表示 \(hidden) 枚は読み込みません)"
        }
        alert.informativeText = info
        alert.addButton(withTitle: layers.isEmpty ? "読み込む" : "レイヤーを分けて読み込む")
        if !layers.isEmpty { alert.addButton(withTitle: L10n.t("統合して1枚")) }
        alert.addButton(withTitle: L10n.t("キャンセル"))
        let resp: NSApplication.ModalResponse
        if let w = window {
            resp = await withCheckedContinuation { c in alert.beginSheetModal(for: w) { c.resume(returning: $0) } }
        } else {
            resp = alert.runModal()
        }
        if layers.isEmpty { return resp == .alertFirstButtonReturn ? .flattened : nil }
        switch resp {
        case .alertFirstButtonReturn: return .layers
        case .alertSecondButtonReturn: return .flattened
        default: return nil
        }
    }
}
