import Foundation
import MovieCutCore

/// ファイルの存在確認の結果を、短時間だけ覚えておく入れ物(BC11-02/03)。
/// メニューや画面の再評価のたびに同じパスを `fileExists` し直さないための土台で、
/// 外から存在確認のクロージャ・時計を差し替えられる(テストが呼び出し回数を数えるため)。
@MainActor
final class ExistsMemo {
    var probe: (String) -> Bool
    var clock: () -> Date
    /// 覚えておく秒数。外でファイルが現れた・消えたときも、これを過ぎれば読み直す。
    var ttl: TimeInterval
    private var entries: [String: (exists: Bool, at: Date)] = [:]

    init(ttl: TimeInterval = 5, clock: @escaping () -> Date = Date.init,
         probe: @escaping (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) {
        self.ttl = ttl; self.clock = clock; self.probe = probe
    }

    func exists(_ path: String) -> Bool {
        let now = clock()
        if let e = entries[path], now.timeIntervalSince(e.at) < ttl { return e.exists }
        let v = probe(path)
        entries[path] = (v, now)
        return v
    }

    func removeAll() { entries.removeAll() }
}
