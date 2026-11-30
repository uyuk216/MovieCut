import AppKit
import MovieCutCore

/// ファイルパネル(NSOpenPanel / NSSavePanel)の提示を一手に引き受ける。
/// - 同時に 1 枚しか出さない(PanelPresentationGate)。
/// - 非同期提示は必ずホストウィンドウへのシートにする(浮動パネルは何もブロックせず重なるため禁止)。
/// - テスト/検証文脈ではパネルを一切出さない。
final class FilePanelPresenter {
    static let shared = FilePanelPresenter()
    private let gate = PanelPresentationGate()

    /// テスト/検証文脈ではパネルを一切出さない
    nonisolated static var isEnvironmentSuppressed: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
            || DebugHooks.isQuiet
    }

    /// 非同期提示。必ずホストウィンドウへのシートにする(浮動パネル禁止)。
    /// 提示できない場合(環境抑止・ウィンドウなし・提示中)は completion(.cancel) をメインキューで非同期に返す。
    func present(_ panel: NSSavePanel, window: NSWindow?, completion: @escaping (NSApplication.ModalResponse) -> Void) {
        // メインスレッド上でなければ、ガード判定+beginSheetModal の本体全体をメインへ載せ替える。
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [self] in
                present(panel, window: window, completion: completion)
            }
            return
        }
        let host = window ?? NSApp.keyWindow ?? NSApp.mainWindow
        guard PanelPresentationGate.shouldPresent(userInitiated: true, hasHostWindow: host != nil,
                                                  alreadyPresenting: gate.isPresenting,
                                                  environmentSuppressed: Self.isEnvironmentSuppressed),
              let host else {
            DispatchQueue.main.async { completion(.cancel) }
            return
        }
        // 文書ウィンドウに SwiftUI のシートが付いていると、AppKit は 1 ウィンドウ 1 枚のため後から来たパネルを順番待ちにし、
        // シートが閉じても出さない(完了処理が呼ばれず gate が詰まる)。いちばん上のシートへ付ける。
        let target = PanelHostResolver.attachTarget(for: host, attachedSheet: { $0.attachedSheet })
        var observers: [NSObjectProtocol] = []
        var completed = false   // 完了(通常・付け先の消滅)のどちらが先でも completion は 1 回だけ
        let started = gate.present { finish in
            // 付け先が先に閉じられても(シートの取り消しなど)パネルを片付けて gate を解放する
            let complete: (NSApplication.ModalResponse) -> Void = { resp in
                guard !completed else { return }
                completed = true
                observers.forEach { NotificationCenter.default.removeObserver($0) }
                observers = []
                finish()
                completion(resp)
            }
            observers.append(NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: target, queue: .main) { [weak panel] _ in
                guard let panel else { return }
                if panel.sheetParent != nil { target.endSheet(panel, returnCode: .cancel) }
                else { complete(.cancel) }
            })
            // 付け先が endSheet/orderOut で片付けられ willClose が来ない経路への防御。
            // 自分のパネルの通常完了でも届くので、次のランループまで待ち(通常完了の応答を優先)、
            // まだ未完了でパネルが付け先から外れていたときだけ .cancel で片付ける。
            observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didEndSheetNotification, object: target, queue: .main) { [weak panel] _ in
                DispatchQueue.main.async {
                    guard !completed, let panel, panel.sheetParent == nil else { return }
                    panel.orderOut(nil)
                    complete(.cancel)
                }
            })
            panel.beginSheetModal(for: target) { resp in complete(resp) }
            return true
        }
        if !started { DispatchQueue.main.async { completion(.cancel) } }
    }

    /// 同期モーダル提示(従来 panel.runModal() だった箇所用)。提示できない場合は .cancel を即返す(ブロックしない)。
    /// 同期モーダルのためメインへ移さず、呼び出し側スレッドで実行する(元コードの panel.runModal() 直呼びと同じ)。
    func runModal(_ panel: NSSavePanel) -> NSApplication.ModalResponse {
        guard !Self.isEnvironmentSuppressed, let token = gate.tryAcquire() else { return .cancel }
        defer { gate.release(token) }
        return panel.runModal()
    }
}
