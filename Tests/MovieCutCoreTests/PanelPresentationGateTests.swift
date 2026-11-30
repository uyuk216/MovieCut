import XCTest
@testable import MovieCutCore

/// ファイルパネルの同時提示ゲート。
final class PanelPresentationGateTests: XCTestCase {
    func testAcquireReleaseReacquire() {
        let gate = PanelPresentationGate()
        XCTAssertFalse(gate.isPresenting)
        let t = gate.tryAcquire()
        XCTAssertNotNil(t)
        XCTAssertTrue(gate.isPresenting)
        gate.release(t!)
        XCTAssertFalse(gate.isPresenting)
        XCTAssertNotNil(gate.tryAcquire())
    }

    func testSecondAcquireWhilePresentingIsNil() {
        let gate = PanelPresentationGate()
        XCTAssertNotNil(gate.tryAcquire())
        XCTAssertNil(gate.tryAcquire())
        XCTAssertTrue(gate.isPresenting)
    }

    func testReleaseWithOtherTokenDoesNotUnlock() {
        let gate = PanelPresentationGate()
        let stale = gate.tryAcquire()!
        gate.release(stale)
        let held = gate.tryAcquire()!
        XCTAssertNotEqual(stale, held)
        // 古い token(前回の保持者)では解除されない
        gate.release(stale)
        XCTAssertTrue(gate.isPresenting)
        gate.release(held)
        XCTAssertFalse(gate.isPresenting)
    }

    func testDoubleReleaseIsHarmless() {
        let gate = PanelPresentationGate()
        let t = gate.tryAcquire()!
        gate.release(t)
        gate.release(t)
        XCTAssertFalse(gate.isPresenting)
        // 二重 release の後に取得した新しい保持者を巻き込まない
        let t2 = gate.tryAcquire()!
        gate.release(t)
        XCTAssertTrue(gate.isPresenting)
        gate.release(t2)
        XCTAssertFalse(gate.isPresenting)
    }

    func testShouldPresentTruthTable() {
        for bits in 0..<16 {
            let userInitiated = bits & 1 != 0
            let hasHost = bits & 2 != 0
            let already = bits & 4 != 0
            let suppressed = bits & 8 != 0
            let expected = userInitiated && hasHost && !already && !suppressed
            XCTAssertEqual(
                PanelPresentationGate.shouldPresent(userInitiated: userInitiated, hasHostWindow: hasHost,
                                                    alreadyPresenting: already, environmentSuppressed: suppressed),
                expected, "bits=\(bits)")
        }
        XCTAssertTrue(PanelPresentationGate.shouldPresent(userInitiated: true, hasHostWindow: true,
                                                          alreadyPresenting: false, environmentSuppressed: false))
    }

    func testConcurrentAcquireHasExactlyOneWinner() {
        let gate = PanelPresentationGate()
        let lock = NSLock()
        var winners = 0
        DispatchQueue.concurrentPerform(iterations: 200) { _ in
            if gate.tryAcquire() != nil {
                lock.lock(); winners += 1; lock.unlock()
            }
        }
        XCTAssertEqual(winners, 1)
        XCTAssertTrue(gate.isPresenting)
    }
}

/// シートが付いたウィンドウへパネルを出すと詰まる問題(最終チェック修正B)の回帰テスト。
/// AppKit のシート順番待ち(1 ウィンドウ 1 枚・順番待ちはシートが閉じても出てこない)を FakeWindow で再現する。
final class PanelPresentationSheetTests: XCTestCase {
    private final class FakeWindow {
        var sheet: FakeWindow?
        var queuedFinish: (() -> Void)?     // 順番待ちのパネルの完了処理(AppKit では二度と呼ばれない)
        var shown: [() -> Void] = []        // 実際に出ているパネルの完了処理
    }

    /// 呼び出し側(FilePanelPresenter)と同じ手順で提示する。
    private func request(_ gate: PanelPresentationGate, host: FakeWindow) -> Bool {
        gate.present { finish in
            let target = PanelHostResolver.attachTarget(for: host, attachedSheet: { $0.sheet })
            if target.sheet != nil { target.queuedFinish = finish }     // 順番待ち: 出ない
            else { target.shown.append(finish) }
            return true
        }
    }

    func testResolverPicksTopmostSheet() {
        let host = FakeWindow(), s1 = FakeWindow(), s2 = FakeWindow()
        XCTAssertTrue(PanelHostResolver.attachTarget(for: host, attachedSheet: { $0.sheet }) === host)
        host.sheet = s1; s1.sheet = s2
        XCTAssertTrue(PanelHostResolver.attachTarget(for: host, attachedSheet: { $0.sheet }) === s2)
    }

    func testResolverSurvivesCyclicSheets() {
        let a = FakeWindow(), b = FakeWindow()
        a.sheet = b; b.sheet = a
        _ = PanelHostResolver.attachTarget(for: a, attachedSheet: { $0.sheet })   // 戻ってくればよい
    }

    func testRequestOnWindowWithSheetPresentsAndDoesNotJamGate() {
        let gate = PanelPresentationGate()
        let host = FakeWindow(), sheet = FakeWindow()
        host.sheet = sheet
        XCTAssertTrue(request(gate, host: host))
        XCTAssertNil(host.queuedFinish, "順番待ちにせず、シート側に出す")
        XCTAssertEqual(sheet.shown.count, 1)
        sheet.shown[0]()                       // パネルを閉じる
        XCTAssertFalse(gate.isPresenting)
        XCTAssertTrue(request(gate, host: host), "後続のパネル要求が捨てられない")
    }

    func testFailedBeginReleasesGate() {
        let gate = PanelPresentationGate()
        XCTAssertFalse(gate.present { _ in false })
        XCTAssertFalse(gate.isPresenting, "出せなかったのに提示中のまま残らない")
        XCTAssertNotNil(gate.tryAcquire())
    }

    func testFinishIsIdempotentAndDoesNotReleaseNewHolder() {
        let gate = PanelPresentationGate()
        var first: (() -> Void)?
        XCTAssertTrue(gate.present { f in first = f; return true })
        first?()
        var second: (() -> Void)?
        XCTAssertTrue(gate.present { f in second = f; return true })
        first?()                               // 古い完了処理の二重呼び出し
        XCTAssertTrue(gate.isPresenting, "新しい保持者を解放しない")
        second?()
        XCTAssertFalse(gate.isPresenting)
    }

    func testBusyGateRejectsWithoutCallingBegin() {
        let gate = PanelPresentationGate()
        _ = gate.tryAcquire()
        var called = false
        XCTAssertFalse(gate.present { _ in called = true; return true })
        XCTAssertFalse(called)
    }
}
