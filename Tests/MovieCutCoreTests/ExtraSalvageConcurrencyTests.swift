import XCTest
@testable import MovieCutCore

/// ExtraSalvageTracker は構造体のコピー同士で共有されるクラス。複数スレッドから同じ Project を保存しても
/// 未知キー(extra)が落ちない・クラッシュしないことを確かめる。
final class ExtraSalvageConcurrencyTests: XCTestCase {
    func testConcurrentEncodeKeepsExtraKeys() throws {
        // 型違いの既知キー(markers)と、未知キーを両方持つ JSON を読み込む(退避が発生する)
        let json = #"{"width":1280,"height":720,"fps":30,"markers":"broken","futureKeyA":{"x":1},"futureKeyB":[1,2,3],"tracks":[]}"#
        let p = try Project.decode(from: Data(json.utf8))
        XCTAssertFalse(p.salvageTracker.salvagedKeys.isEmpty)
        let lock = NSLock()
        var failures = 0
        DispatchQueue.concurrentPerform(iterations: 2000) { _ in
            let copy = p   // 構造体コピーは tracker を共有する
            guard let data = try? JSONEncoder().encode(copy),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                lock.lock(); failures += 1; lock.unlock(); return
            }
            if obj["futureKeyA"] == nil || obj["futureKeyB"] == nil {
                lock.lock(); failures += 1; lock.unlock()
            }
        }
        XCTAssertEqual(failures, 0)
    }
}
