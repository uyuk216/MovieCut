import XCTest
import MovieCutCore
@testable import MovieCut

/// 全体精査 領域12 A12-B1／A12-B2 の回帰テスト。
///
/// 注意: `ProjectModel` はアプリ層のため、Core 側のテストには置けない。
/// B1 のフック試験も含め、すべてこのアプリ層テストで確かめる。
/// ウィンドウ無しで `isDocumentEdited` まで確かめる試験は含めない
/// (NSDocument とウィンドウの結び付きは実アプリの DocumentGroup 経路のため)。
/// フックに `.changeDone` が届くことが、編集済みになることの契約。
@MainActor
final class FullAuditArea12FixAppTests: XCTestCase {
    private var tmp: URL!

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("fullaudit-a12-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        RecoveryCleanup.resetForTests()
    }

    override func tearDownWithError() throws {
        RecoveryCleanup.resetForTests()
        try? FileManager.default.removeItem(at: tmp)
    }

    private func makeModel(restored: Bool = false) -> ProjectModel {
        let m = ProjectModel(project: Project.new())
        m.notices = OneTimeNotices()
        m.restoredFromRecovery = restored
        return m
    }

    private func recoveryFile(named stem: String) throws -> URL {
        let url = tmp.appendingPathComponent("\(stem).mcrecover")
        try Data("old-copy".utf8).write(to: url)
        return url
    }

    /// B1: 復元した書類は生成直後に編集済みになる(フックに .changeDone が 1 回だけ届く)。
    func testRestoredDocumentIsMarkedEditedOnce() {
        let m = makeModel(restored: true)
        var kinds: [NSDocument.ChangeType] = []
        m.documentChangeHook = { kinds.append($0) }
        m.markRestoredAsEditedIfNeeded()
        XCTAssertEqual(kinds, [.changeDone])
        m.markRestoredAsEditedIfNeeded()
        XCTAssertEqual(kinds, [.changeDone], "2 回目は届かない")
    }

    /// B1: 復元でない書類は編集済みにしない。
    func testNonRestoredDocumentIsNotMarkedEdited() {
        let m = makeModel(restored: false)
        var kinds: [NSDocument.ChangeType] = []
        m.documentChangeHook = { kinds.append($0) }
        m.markRestoredAsEditedIfNeeded()
        XCTAssertEqual(kinds, [])
    }

    /// B2: デコードに失敗した写しは分離で返さない(= 残す)。成功分だけが削除の対象になる。
    func testRestorableProjectsKeepsFailedCopies() throws {
        let goodURL = tmp.appendingPathComponent("good.mcrecover")
        let badURL = tmp.appendingPathComponent("bad.mcrecover")
        try Data("dummy".utf8).write(to: goodURL)
        try Data("dummy".utf8).write(to: badURL)
        let good = AutosaveRecovery.Entry(name: "good", originalPath: nil, savedAt: Date(), project: try Project.new().encoded())
        let bad = AutosaveRecovery.Entry(name: "bad", originalPath: nil, savedAt: Date(), project: Data("not-json".utf8))
        let (projects, urls) = RecoveryPrompt.restorableProjects(from: [(goodURL, good), (badURL, bad)])
        XCTAssertEqual(projects.count, 1)
        XCTAssertEqual(urls, [goodURL])
        XCTAssertTrue(FileManager.default.fileExists(atPath: badURL.path), "デコード失敗の写しは残る")
    }

    /// B2: 新しい写しの初回書き込み成功で、旧写しの削除の確認が届く。
    func testAutosaveSuccessConfirmsOldCopyRemoval() throws {
        let old = try recoveryFile(named: UUID().uuidString)
        RecoveryCleanup.expectRestoredCopies(urls: [old], count: 1)
        let m = makeModel(restored: true)
        m.applyAutosaveResult(true, revision: 1, epoch: m.recoveryEpoch)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path), "確認が揃ったら旧写しは消える")
    }

    /// B2: 書き込みが失敗しただけでは旧写しは残る。
    func testAutosaveFailureKeepsOldCopy() throws {
        let old = try recoveryFile(named: UUID().uuidString)
        RecoveryCleanup.expectRestoredCopies(urls: [old], count: 1)
        let m = makeModel(restored: true)
        m.applyAutosaveResult(false, revision: 1, epoch: m.recoveryEpoch)
        XCTAssertTrue(FileManager.default.fileExists(atPath: old.path), "失敗時は旧写しを残す")
    }

    /// B2: 実ファイルへの保存が確かめられたときも確認が届く。
    func testSaveConfirmsOldCopyRemoval() throws {
        let old = try recoveryFile(named: UUID().uuidString)
        RecoveryCleanup.expectRestoredCopies(urls: [old], count: 1)
        let m = makeModel(restored: true)
        m.documentDidSave()
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path), "保存で確認が届く")
    }

    /// B2: 保存確認を経て閉じるときも確認が届く。
    func testCloseConfirmsOldCopyRemoval() throws {
        let old = try recoveryFile(named: UUID().uuidString)
        RecoveryCleanup.expectRestoredCopies(urls: [old], count: 1)
        let m = makeModel(restored: true)
        m.closeRecovery()
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path), "閉じるときに確認が届く")
    }

    /// B2: 確認は書類ごとに 1 件だけ数える。2 書類ぶん預けたら 1 件では消えない。
    func testConfirmationCountedOncePerDocument() throws {
        let old = try recoveryFile(named: UUID().uuidString)
        RecoveryCleanup.expectRestoredCopies(urls: [old], count: 2)
        let a = makeModel(restored: true)
        a.applyAutosaveResult(true, revision: 1, epoch: a.recoveryEpoch)
        XCTAssertTrue(FileManager.default.fileExists(atPath: old.path), "1 件ではまだ残る")
        let b = makeModel(restored: true)
        b.documentDidSave()
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path), "2 件目で消える")
    }
}
