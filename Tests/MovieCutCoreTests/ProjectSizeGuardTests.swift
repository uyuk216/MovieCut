import XCTest
@testable import MovieCutCore

/// `Project` の構造体サイズの上限ガード。
///
/// 経緯(2026-11-30): `Project.container` を足したとき、`MemoryLayout<Project>.size` が増えた拍子に
/// KitchenSinkTests の描画テストがスタック溢れ(SIGBUS)で落ちた。宣言位置を `rangeOut` の直後へ動かして
/// サイズが増えない並びにして解消した(a22d220)。ただしこれは「サイズを元に戻した」だけで、
/// 描画側の再帰処理がスタック限界ぎりぎりという構造は残っている。
///
/// 2026-12-02(第7波): バス・色管理・HDR の 3 項目を `finishingStore`(配列 1 本)へまとめ、増加を 8 バイトに抑えて
/// 上限を 376 → 384 へ上げた(KitchenSinkTests が SIGBUS で落ちないことを全体テストで確認済み)。
///
/// このテストが落ちたら(= `Project` が 384 バイトを超えたら):
/// 1. 新しいフィールドの宣言位置を見直す(パディングの隙間に収まる並びにする。`MemoryLayout<Project>.stride` も確認)。
/// 2. それでも増えるなら、KitchenSinkTests が SIGBUS で落ちないか先に確かめ、描画側のスタック使用
///    (Project を値で渡す再帰、大きなローカル変数)を疑って直す。
/// 上限の数字だけ上げて済ませないこと。上げるときは docs/X3-formats.md の該当節も更新する。
final class ProjectSizeGuardTests: XCTestCase {
    func testProjectSizeStaysWithinStackSafeLimit_pastSIGBUSInKitchenSink() {
        XCTAssertLessThanOrEqual(MemoryLayout<Project>.size, 384,
            "Project が大きくなりました。過去にこの増加で KitchenSinkTests がスタック溢れ(SIGBUS)した。宣言位置の見直し、または描画側のスタック使用を確認(docs/X3-formats.md)")
    }
}
