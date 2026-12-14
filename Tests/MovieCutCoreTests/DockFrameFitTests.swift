import XCTest
@testable import MovieCutCore

/// 別ウインドウに出したパネルの保存フレームを、今の画面配置へ収め直す判定。
/// 画面配置は実機(内蔵 + 縦置き外部 + 左の外部)の visibleFrame を使う。
final class DockFrameFitTests: XCTestCase {

    /// 内蔵ディスプレイ(メイン)。
    private let mainVisible = DockScreenRect(x: 0, y: 63, width: 2294, height: 1378)
    /// 縦置きの外部ディスプレイ(右)。
    private let portraitVisible = DockScreenRect(x: 2294, y: 0, width: 1200, height: 1920)
    /// 左の外部ディスプレイ。
    private let leftVisible = DockScreenRect(x: -2560, y: 50, width: 2560, height: 1440)
    private var allVisible: [DockScreenRect] { [mainVisible, portraitVisible, leftVisible] }

    private func fit(_ f: DockScreenRect) -> DockScreenRect {
        DockFrameFit.fitted(f, visibleFrames: allVisible, mainVisible: mainVisible)
    }

    func testFullyVisibleFrameIsUntouched() {
        let f = DockScreenRect(x: 100, y: 100, width: 300, height: 760)
        XCTAssertTrue(DockFrameFit.isSufficientlyVisible(f, visibleFrames: allVisible))
        XCTAssertEqual(fit(f), f, "十分見えているフレームは一切触らない")
    }

    func testFrameStraddlingTwoScreensIsUntouched() {
        // 実際に保存されていたプロパティのフレーム(内蔵と縦置き外部にまたがる)。今の配置では全部見えている
        let f = DockScreenRect(x: 1853, y: 230, width: 1135, height: 677)
        XCTAssertTrue(DockFrameFit.isSufficientlyVisible(f, visibleFrames: allVisible))
        XCTAssertEqual(fit(f), f)
    }

    func testIncidentFrameIsNotVisibleWhenJudgedAgainstMainScreenOnly() {
        // 2026-12-15 の実機報告のフレーム(内蔵と縦置き外部にまたがり、大半が縦置き側)。
        // 全画面の合算では「見えている」になるが、書類のある画面(内蔵)だけで判定すると見えていない扱いになり、
        // 復元時に内蔵の中へ収め直される。縦置き側は席から見えないため、これが復元の正しい判定。
        let f = DockScreenRect(x: 1853, y: 230, width: 1135, height: 677)
        XCTAssertFalse(DockFrameFit.isSufficientlyVisible(f, visibleFrames: [mainVisible]))
        let fitted = DockFrameFit.fitted(f, visibleFrames: [mainVisible], mainVisible: mainVisible)
        XCTAssertEqual(fitted.width, f.width, "大きさは変えない")
        XCTAssertEqual(fitted.height, f.height)
        XCTAssertTrue(mainVisible.intersection(fitted)?.area == fitted.area, "内蔵の見える範囲に全部入る")
    }

    func testFrameParkedHalfOffRightEdgeIsUntouched() {
        // 右端に寄せて置くのは普通の使い方。復元の判定(書類のある画面だけ)でも、
        // 内蔵に 7 割以上見えていてタイトルバーも掴めるので触らない。
        // (全画面合算だと縦置き側まで含めて 100% になり、前提にならないので [mainVisible] で判定する)
        let f = DockScreenRect(x: 2000, y: 200, width: 400, height: 300)
        XCTAssertTrue(DockFrameFit.isSufficientlyVisible(f, visibleFrames: [mainVisible]))
        XCTAssertEqual(DockFrameFit.fitted(f, visibleFrames: [mainVisible], mainVisible: mainVisible), f)
    }

    func testTitleBarBarelyPeekingOverTopIsNotGrabbable() {
        // レビュー2 B1: 帯が内蔵の上端に 3px だけ重なる(maxY=1466、内蔵の見える上端は 1441)。
        // 横幅は全部入っていても、縦に半分以上見えていない帯は掴めないので「見えている」と言わない。
        let f = DockScreenRect(x: 100, y: 1166, width: 300, height: 300)
        XCTAssertFalse(DockFrameFit.isTitleBarSufficientlyVisible(f, visibleFrames: allVisible))
        XCTAssertFalse(DockFrameFit.isSufficientlyVisible(f, visibleFrames: allVisible))
        let fitted = DockFrameFit.fittedIfTitleBarHidden(f, visibleFrames: allVisible, mainVisible: mainVisible)
        XCTAssertNotEqual(fitted, f, "掴めないドロップは画面の中へ収める")
    }

    func testExactlyHalfOnMainScreenCountsAsVisibleOnRestore() {
        // 復元経路の境界: 書類のある画面に面積・タイトルバー幅ともちょうど半分なら「見えている」。
        let f = DockScreenRect(x: 2144, y: 200, width: 300, height: 300)
        XCTAssertTrue(DockFrameFit.isTitleBarSufficientlyVisible(f, visibleFrames: [mainVisible]))
        XCTAssertTrue(DockFrameFit.isSufficientlyVisible(f, visibleFrames: [mainVisible]))
        XCTAssertEqual(DockFrameFit.fitted(f, visibleFrames: [mainVisible], mainVisible: mainVisible), f)
    }

    func testCompletelyOffScreenFrameIsCenteredIntoMainScreen() {
        // 配置が変わって、どの画面にも無い場所を指しているフレーム
        let f = DockScreenRect(x: 1853, y: 2300, width: 1135, height: 677)
        XCTAssertFalse(DockFrameFit.isSufficientlyVisible(f, visibleFrames: allVisible))
        let r = fit(f)
        XCTAssertEqual(r.width, f.width, "大きさは保つ")
        XCTAssertEqual(r.height, f.height)
        XCTAssertNotNil(r.intersection(mainVisible))
        XCTAssertEqual(r.intersection(mainVisible)?.area, r.area, "メイン画面の中に全部入る")
        XCTAssertEqual(r.x, mainVisible.x + (mainVisible.width - r.width) / 2, "重なりが無ければ中央")
        XCTAssertEqual(r.y, mainVisible.y + (mainVisible.height - r.height) / 2)
    }

    func testMostlyOffScreenFrameIsClampedIntoMainScreenKeepingSize() {
        // 上端から少しだけ覗いているフレーム: 大きさを保って内側へ寄せる
        let f = DockScreenRect(x: 100, y: 1400, width: 400, height: 300)
        XCTAssertFalse(DockFrameFit.isSufficientlyVisible(f, visibleFrames: allVisible))
        let r = fit(f)
        XCTAssertEqual(r.width, f.width)
        XCTAssertEqual(r.height, f.height)
        XCTAssertEqual(r.intersection(mainVisible)?.area, r.area, "メイン画面の中に全部入る")
        XCTAssertEqual(r.maxY, mainVisible.maxY, "上端が画面の上端に付く")
        XCTAssertEqual(r.x, f.x, "入っていた横位置は保つ")
    }

    func testOversizedFrameIsShrunkToMainScreen() {
        let f = DockScreenRect(x: 0, y: 0, width: 3000, height: 2000)
        let r = fit(f)
        XCTAssertEqual(r.width, mainVisible.width, "メイン画面より大きいものは画面の大きさまで切り詰める")
        XCTAssertEqual(r.height, mainVisible.height)
        XCTAssertEqual(r.intersection(mainVisible)?.area, r.area)
    }

    func testFrameWithTitleBarAboveScreenIsPulledBackIn() {
        // 面積の 8 割は見えているが、上端(タイトルバー)が画面の上にはみ出して掴めない
        let f = DockScreenRect(x: 100, y: 1200, width: 400, height: 300)
        XCTAssertFalse(DockFrameFit.isSufficientlyVisible(f, visibleFrames: allVisible),
                       "タイトルバーが見えないものは「十分見えている」にしない")
        let r = fit(f)
        XCTAssertEqual(r.maxY, mainVisible.maxY, "上端が画面の中に戻る")
        XCTAssertEqual(r.x, f.x, "横位置は保つ")
    }

    func testExactlyHalfVisibleCountsAsVisible() {
        // 半分ちょうどは「見えている」扱い(境界を固定する)
        let f = DockScreenRect(x: 0, y: -137, width: 400, height: 400)
        XCTAssertTrue(DockFrameFit.isSufficientlyVisible(f, visibleFrames: [mainVisible]),
                      "面積がちょうど半分なら収め直さない")
        XCTAssertEqual(DockFrameFit.fitted(f, visibleFrames: [mainVisible], mainVisible: mainVisible), f)
    }

    // MARK: 離した位置の判定(タイトルバーだけを見る)

    func testDroppedLowWithGrabbableTitleBarIsUntouchedByTitleFit() {
        // プロパティ(高さ 760)をメイン画面の中段で離した形: 見えているのは面積の約 41% だが、
        // タイトルバーは掴めるので、離した瞬間に別の場所へ飛ばしてはいけない
        let f = DockScreenRect(x: 500, y: -383, width: 300, height: 760)
        XCTAssertFalse(DockFrameFit.isSufficientlyVisible(f, visibleFrames: allVisible),
                       "面積では「十分見えている」にならない")
        XCTAssertTrue(DockFrameFit.isTitleBarSufficientlyVisible(f, visibleFrames: allVisible))
        XCTAssertEqual(DockFrameFit.fittedIfTitleBarHidden(f, visibleFrames: allVisible, mainVisible: mainVisible), f,
                       "タイトルバーが掴めるなら離した場所のまま")
    }

    func testDroppedOnSecondaryScreenIsNotYankedToMainByTitleFit() {
        // 副画面(縦置き外部)の下にはみ出して離した形: 面積は約 38% しか見えていないがタイトルバーは掴める。
        // メイン画面へ飛ばさない
        let f = DockScreenRect(x: 2500, y: -400, width: 330, height: 640)
        XCTAssertFalse(DockFrameFit.isSufficientlyVisible(f, visibleFrames: allVisible))
        XCTAssertTrue(DockFrameFit.isTitleBarSufficientlyVisible(f, visibleFrames: allVisible))
        XCTAssertEqual(DockFrameFit.fittedIfTitleBarHidden(f, visibleFrames: allVisible, mainVisible: mainVisible), f)
    }

    func testTitleFitPullsInFrameWhoseTitleBarIsHidden() {
        // タイトルバーが画面の上にはみ出して掴めないものは、離した位置の判定でも収める
        let f = DockScreenRect(x: 100, y: 1200, width: 400, height: 300)
        XCTAssertFalse(DockFrameFit.isTitleBarSufficientlyVisible(f, visibleFrames: allVisible))
        let r = DockFrameFit.fittedIfTitleBarHidden(f, visibleFrames: allVisible, mainVisible: mainVisible)
        XCTAssertEqual(r.maxY, mainVisible.maxY, "上端が画面の中に戻る")
        XCTAssertTrue(DockFrameFit.isTitleBarSufficientlyVisible(r, visibleFrames: allVisible),
                      "収めた後はタイトルバーを掴める")
    }

    func testEmptyVisibleFramesNeverClaimsVisible() {
        let f = DockScreenRect(x: 0, y: 0, width: 300, height: 300)
        XCTAssertFalse(DockFrameFit.isSufficientlyVisible(f, visibleFrames: []))
    }
}
