import XCTest
import MovieCutCore
@testable import MovieCut

/// BC11-10: 素材の内容検索の索引構築を、メインアクターの外で実行する。
@MainActor
final class BC11MediaSearchBackgroundTests: XCTestCase {
    private func makeModel() -> ProjectModel { makeModel(sourceCount: 1) }

    func testBackgroundIndexMatchesSyncIndex() async {
        let m = makeModel()
        let bg = await m.mediaSearchIndexInBackground()
        XCTAssertNotNil(bg)
        XCTAssertEqual(bg?.untranscribed.map(\.name), m.mediaSearchIndex().untranscribed.map(\.name))
    }

    /// 背景の構築が数えるための入れ物(別スレッドから触るので鍵つき)。
    private final class Probe: @unchecked Sendable {
        private let lock = NSLock()
        private var _calls = 0
        private var _mainFlags: [Bool] = []
        func hit() { lock.lock(); _calls += 1; _mainFlags.append(Thread.isMainThread); lock.unlock() }
        var calls: Int { lock.lock(); defer { lock.unlock() }; return _calls }
        var mainFlags: [Bool] { lock.lock(); defer { lock.unlock() }; return _mainFlags }
    }

    private func makeModel(sourceCount: Int) -> ProjectModel {
        var p = Project.new()
        p.tracks[0].clips = (0..<sourceCount).map { i in
            var c = Clip(); c.id = "v\(i)"; c.type = .video; c.src = "/media/interview\(i).mp4"; c.start = Double(i) * 10; c.duration = 10
            return c
        }
        let m = ProjectModel(project: p)
        m.notices = OneTimeNotices()
        return m
    }

    /// 実際の経路(mediaSearchIndexInBackground)が、メインスレッドの外で素材ごとの処理を回す。
    func testBackgroundPathRunsOffMainThread() async {
        let m = makeModel(sourceCount: 3)
        let probe = Probe()
        let index = await m.mediaSearchIndexInBackground(beforeEachSource: { probe.hit() })
        XCTAssertNotNil(index)
        XCTAssertEqual(probe.calls, 3)
        XCTAssertFalse(probe.mainFlags.contains(true), "素材ごとの処理がメインスレッドで走っている")
    }

    /// 構築の途中(最初の素材の処理中)で取り消すと、残りの素材は処理されず、結果も使われない。
    func testCancelMidBuildStopsWorkAndDropsResult() async {
        let m = makeModel(sourceCount: 5)
        let probe = Probe()
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let task = Task { @MainActor in
            await m.mediaSearchIndexInBackground(beforeEachSource: {
                probe.hit()
                if probe.calls == 1 { entered.signal(); release.wait() }
            })
        }
        // 背景が最初の素材に入るのを待つ(メインは塞がない)
        await Task.detached { entered.wait() }.value
        task.cancel()
        // 取り消しがワーカーへ伝わる猶予をおいてから解放する
        try? await Task.sleep(nanoseconds: 100_000_000)
        release.signal()
        let result = await task.value
        XCTAssertNil(result, "取り消された構築の結果は使わない")
        XCTAssertEqual(probe.calls, 1, "取り消し後は残りの素材を処理しない")
    }

    /// 取り消し済みのタスクで構築を始めると、素材を処理する前に CancellationError で止まる。
    func testBuildThrowsWhenCancelledBeforeStart() async {
        let m = makeModel(sourceCount: 2)
        let project = m.project, store = m.mediaTranscriptStore
        let t = Task.detached { () -> Bool in
            withUnsafeCurrentTask { $0?.cancel() }
            do { _ = try ProjectModel.buildMediaSearchIndex(project: project, dir: nil, store: store); return false }
            catch is CancellationError { return true } catch { return false }
        }
        let threw = await t.value
        XCTAssertTrue(threw)
    }

    func testCancelledCallerGetsNil() async {
        let m = makeModel()
        let task = Task { @MainActor in
            // 取り消し済みの状態で始める
            withUnsafeCurrentTask { $0?.cancel() }
            return await m.mediaSearchIndexInBackground()
        }
        let r = await task.value
        XCTAssertNil(r, "取り消されたら結果は使わない")
    }
}
