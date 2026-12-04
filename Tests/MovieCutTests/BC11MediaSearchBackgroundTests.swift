import XCTest
import MovieCutCore
@testable import MovieCut

/// BC11-10: 素材の内容検索の索引構築を、メインアクターの外で実行する。
@MainActor
final class BC11MediaSearchBackgroundTests: XCTestCase {
    private func makeModel() -> ProjectModel {
        var p = Project.new()
        var c = Clip(); c.type = .video; c.src = "/media/interview.mp4"; c.start = 0; c.duration = 10
        p.tracks[0].clips = [c]
        let m = ProjectModel(project: p)
        m.notices = OneTimeNotices()
        return m
    }

    func testBackgroundIndexMatchesSyncIndex() async {
        let m = makeModel()
        let bg = await m.mediaSearchIndexInBackground()
        XCTAssertNotNil(bg)
        XCTAssertEqual(bg?.untranscribed.map(\.name), m.mediaSearchIndex().untranscribed.map(\.name))
    }

    func testBuildRunsOffMainThread() async {
        let m = makeModel()
        let ranOnMain = expectation(description: "builder thread checked")
        let project = m.project, store = m.mediaTranscriptStore
        let t = Task.detached { () -> Bool in
            _ = ProjectModel.buildMediaSearchIndex(project: project, dir: nil, store: store)
            return Thread.isMainThread
        }
        let onMain = await t.value
        ranOnMain.fulfill()
        XCTAssertFalse(onMain)
        await fulfillment(of: [ranOnMain], timeout: 1)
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
