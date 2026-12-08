import SwiftUI
import AppKit
import UniformTypeIdentifiers
import MovieCutCore

/// プロキシ管理シートが描くための、素材ごとの状態の写し(BC11-08)。
/// 生成済みプロキシの所在確認・ファイルサイズ読み・古い記録の調べは素材数ぶんのファイル I/O になるので、
/// body の評価のたびには走らせず、シートを開いたときと状態が変わる操作の直後にだけ作り直す。
struct ProxySheetSnapshot {
    struct Row {
        var status: ProxyStatus
        var linked: Bool
        var generated: URL?
        var statusLabel: String
        var isStale: Bool
    }
    var items: [ProxySourceInfo] = []
    var rows: [String: Row] = [:]
    var staleCount = 0
    var generatedCount = 0
    var legacyCount = 0

    @MainActor
    static func make(model: ProjectModel, fileSize: (String) -> Int64 = { path in
        ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.int64Value ?? 0
    }) -> ProxySheetSnapshot {
        var snap = ProxySheetSnapshot()
        snap.items = ProxySources.collect(in: model.rootProject)
        let stale = Set(model.staleProxySources)
        snap.staleCount = stale.count
        var generatedCount = stale.count
        for item in snap.items {
            let status = model.proxyStatus(for: item.path)
            let info = model.generatedProxy(for: item.path)
            if info != nil { generatedCount += 1 }
            if info?.location == .app { snap.legacyCount += 1 }
            let isStale = stale.contains(item.path)
            snap.rows[item.path] = Row(status: status,
                                       linked: model.rootProject.proxyLinks[item.path] != nil,
                                       generated: info?.url,
                                       statusLabel: label(status, generated: info, isStale: isStale, fileSize: fileSize),
                                       isStale: isStale)
        }
        snap.generatedCount = generatedCount
        return snap
    }

    /// 状態の文字: 外部を使っているならその名前、無ければ生成済み(サイズ付き)か未作成。
    private static func label(_ status: ProxyStatus, generated: GeneratedProxy?, isStale: Bool, fileSize: (String) -> Int64) -> String {
        switch status {
        case .external(let path):
            return L10n.t("外部プロキシを使用中") + ": " + URL(fileURLWithPath: path).lastPathComponent
        case .generated, .none:
            guard let g = generated else {
                return isStale ? L10n.t("古いプロキシ(元の素材が変わりました。作り直してください)") : L10n.t("未作成")
            }
            let u = g.url
            let place = g.location == .project ? L10n.t("プロジェクト内") : L10n.t("アプリ側")
            return L10n.t("生成済み") + "（" + ByteCountFormatter.string(fromByteCount: fileSize(u.path), countStyle: .file) + "・" + place + ": " + u.path + "）"
        }
    }
}

/// 出力 ▸ プロキシを管理…: 素材ごとのプロキシ(作成・外部の関連付け・削除)と、取り込み時の自動作成の設定。
/// プロキシはプレビュー専用で、書き出しは常に原本。外部のファイルは「削除」の対象にしない(生成したものだけを消す)。
struct ProxyManagementSheet: View {
    @ObservedObject var model: ProjectModel
    @State private var autoCreate = ProxySettings.autoCreateEnabled()
    /// 描画用の写し。開いたときと、状態が変わる操作・変化の直後にだけ作り直す(進捗表示の更新では作り直さない)。
    @State private var snapshot: ProxySheetSnapshot?

    var body: some View {
        let snap = snapshot ?? ProxySheetSnapshot()
        let items = snap.items
        let generatedCount = snap.generatedCount
        let legacyCount = snap.legacyCount
        VStack(alignment: .leading, spacing: MCDesign.Spacing.m) {
            HStack {
                Text(L10n.t("プロキシの管理")).font(MCDesign.Font.title3.bold())
                Spacer()
                Text(String(format: L10n.t("%d 件"), items.count)).foregroundStyle(MCDesign.Color.secondaryLabel).monospacedDigit()
            }
            Text(L10n.t("プロキシはプレビューを軽くするための映像です。書き出しは常に元の素材を使います。"))
                .font(MCDesign.Font.caption).foregroundStyle(MCDesign.Color.secondaryLabel)
            Text(model.projectFolderURL == nil
                 ? L10n.t("この書類は未保存です。作ったプロキシは一時的にアプリ側に置き、保存するとプロジェクトフォルダの proxies/ へコピーします。")
                 : L10n.t("作ったプロキシはプロジェクトフォルダの proxies/ に置き、書類に記録します。フォルダごと移動・共有できます。"))
                .font(MCDesign.Font.caption).foregroundStyle(MCDesign.Color.secondaryLabel)
            if items.isEmpty {
                InspectorGuideCard(symbol: "film", heading: L10n.t("映像の素材がありません"),
                                   message: L10n.t("映像を取り込むと、ここで管理できます。"))
                    .frame(maxWidth: .infinity, minHeight: 160)
            } else {
                List(items, id: \.path) { item in row(item, snap) }
                    .frame(minHeight: 240)
            }
            Toggle(L10n.t("取り込み時にプロキシを自動作成"), isOn: $autoCreate)
                .help(L10n.t("既定はオフです。オンにすると、大きい映像を取り込んだときに背景でプロキシを作ります。"))
                .onChange(of: autoCreate) { _, on in ProxySettings.setAutoCreate(on) }
            HStack {
                Button(L10n.t("アプリ側のプロキシを取り込む")) { _ = model.adoptGeneratedProxies(); refresh() }
                    .disabled(model.isLocked || model.projectFolderURL == nil || legacyCount == 0)
                    .help(L10n.t("アプリ側にある生成済みプロキシを、プロジェクトフォルダの proxies/ へコピーして記録します。元のファイルは残ります。"))
                Button(L10n.t("すべて削除")) { _ = model.deleteGeneratedProxiesForProject(); refresh() }
                    .disabled(model.isLocked || generatedCount == 0)
                    .help(L10n.t("この書類の生成済みプロキシを消します。元の素材と外部のプロキシのファイルは消えません。"))
                Spacer()
                Button(L10n.t("閉じる")) { model.showProxySheet = false }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(MCDesign.Spacing.l)
        .frame(width: 640)
        .onAppear { refresh() }
        // 作成の終わり(忙しい表示が消える)・ロックの変化・書類のプロキシの記録/関連付けが変わったときに作り直す
        .onChange(of: model.busyMessage == nil) { _, _ in refresh() }
        .onChange(of: model.project.proxyAssets) { _, _ in refresh() }
        .onChange(of: model.project.proxyLinks) { _, _ in refresh() }
    }

    private func refresh() { snapshot = ProxySheetSnapshot.make(model: model) }

    private func row(_ item: ProxySourceInfo, _ snap: ProxySheetSnapshot) -> some View {
        let r = snap.rows[item.path]
        let status = r?.status ?? .none
        let linked = r?.linked ?? false
        let generated = r?.generated
        return HStack(alignment: .center, spacing: MCDesign.Spacing.m) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: MCDesign.Spacing.xs) {
                    Text(URL(fileURLWithPath: item.path).lastPathComponent).lineLimit(1)
                    ForEach(contextBadges(item.contexts), id: \.self) { badge in
                        Text(badge).font(MCDesign.Font.badge)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Capsule().fill(MCDesign.Color.control))
                    }
                }
                Text(item.path).font(MCDesign.Font.caption).foregroundStyle(MCDesign.Color.secondaryLabel)
                    .lineLimit(1).truncationMode(.middle)
                Text(r?.statusLabel ?? "")
                    .font(MCDesign.Font.caption).foregroundStyle(MCDesign.Color.secondaryLabel)
            }
            Spacer()
            if case .none = status {
                Button(L10n.t("作成")) { model.makeProxy(source: item.path); refresh() }.disabled(model.isLocked)
            }
            Button(linked ? L10n.t("変更…") : L10n.t("関連付ける…")) { chooseProxy(for: item.path) }
                .disabled(model.isLocked)
            if linked {
                Button(L10n.t("解除")) { _ = model.detachProxyLink(source: item.path); refresh() }.disabled(model.isLocked)
            }
            if generated != nil || (r?.isStale ?? false) {
                Button(L10n.t("削除")) { _ = model.deleteGeneratedProxy(source: item.path); refresh() }
                    .disabled(model.isLocked)
                    .help(L10n.t("生成したプロキシだけを消します。元の素材と外部のプロキシのファイルは消えません。"))
            }
        }
        .padding(.vertical, 2)
    }

    /// 複合・シーンの中で使われている素材に付ける印(トップレベルは印なし)。
    private func contextBadges(_ contexts: Set<ProxySourceContext>) -> [String] {
        var out: [String] = []
        if contexts.contains(.compound) { out.append(L10n.t("複合クリップ内")) }
        if contexts.contains(.scene) { out.append(L10n.t("シーン内")) }
        return out
    }

    /// 関連付けるプロキシの映像をファイルから選ぶ。
    private func chooseProxy(for source: String) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.movie]
        panel.message = L10n.t("プレビューに使う映像を選んでください。書き出しは元の素材を使います。")
        guard FilePanelPresenter.shared.runModal(panel) == .OK, let url = panel.url else { return }
        model.attachProxyLink(source: source, proxyPath: url.path)
        refresh()
    }
}
