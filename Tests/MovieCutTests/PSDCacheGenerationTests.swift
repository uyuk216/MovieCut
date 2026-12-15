import XCTest
import AppKit
import MovieCutCore
@testable import MovieCut

/// Q2(第2部 A05): PSD の読み込み済み内容とキャッシュ鍵の世代食い違い。
/// モード選択中に元ファイルが差し替わると、旧内容の画像が新しいファイルの鍵のキャッシュに残り、
/// 次に新しいファイルを取り込んでも古い画像が再利用されてしまう問題の再現テスト。
@MainActor
final class PSDCacheGenerationTests: XCTestCase {
    private func be16(_ v: Int) -> [UInt8] { [UInt8((v >> 8) & 0xff), UInt8(v & 0xff)] }
    private func be32(_ v: Int) -> [UInt8] { let u = UInt32(truncatingIfNeeded: v); return (0..<4).map { UInt8((u >> UInt32(24 - 8 * $0)) & 0xff) } }

    private func psd(width: Int, height: Int, layers: [(name: String, rect: (Int, Int, Int, Int), color: [UInt8], opacity: UInt8, visible: Bool)]) -> Data {
        var d: [UInt8] = Array("8BPS".utf8) + be16(1) + [UInt8](repeating: 0, count: 6) + be16(4) + be32(height) + be32(width) + be16(8) + be16(3)
        d += be32(0) + be32(0)
        var recs: [UInt8] = [], ch: [UInt8] = []
        for l in layers {
            let w = l.rect.3 - l.rect.1, h = l.rect.2 - l.rect.0
            recs += be32(l.rect.0) + be32(l.rect.1) + be32(l.rect.2) + be32(l.rect.3) + be16(4)
            let ids = [0, 1, 2, 0xffff]
            for id in ids { recs += be16(id) + be32(2 + w * h) }
            recs += Array("8BIM".utf8) + Array("norm".utf8) + [l.opacity, 0, l.visible ? 0 : 2, 0]
            let nm = Array(l.name.utf8)
            var extra = be32(0) + be32(0) + [UInt8(nm.count)] + nm
            extra += [UInt8](repeating: 0, count: (4 - (1 + nm.count) % 4) % 4)
            recs += be32(extra.count) + extra
            for k in 0..<4 { ch += be16(0) + [UInt8](repeating: l.color[k], count: w * h) }
        }
        var info = be16(layers.count) + recs + ch
        if info.count % 2 == 1 { info.append(0) }
        let misc = be32(info.count) + info
        d += be32(misc.count) + misc + be16(0)
        for _ in 0..<4 { d += [UInt8](repeating: 255, count: width * height) }
        return Data(d)
    }

    private func pngPixel(_ path: String) throws -> (r: Int, g: Int, b: Int) {
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let rep = try XCTUnwrap(NSBitmapImageRep(data: data))
        let c = try XCTUnwrap(rep.colorAt(x: 0, y: 0)?.usingColorSpace(.deviceRGB))
        return (Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    }

    func testCacheIsNotPoisonedWhenFileChangesDuringModeSelection() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("psdgen-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("a.psd")
        // 最初は赤い PSD
        try psd(width: 64, height: 36, layers: [("赤", (0, 0, 36, 64), [200, 0, 0, 255], 255, true)]).write(to: file)

        let m = ProjectModel(project: .new())
        m.psdCacheRootOverride = dir.appendingPathComponent("cache")
        m.psdModeOverride = { url, _ in
            // モード選択中に、別アプリが元ファイルを青い PSD(別サイズ)へ更新・保存した状況を再現する
            try? self.psd(width: 80, height: 40, layers: [("青", (0, 0, 40, 80), [0, 0, 200, 255], 255, true)]).write(to: url)
            try? FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(3600)], ofItemAtPath: url.path)
            return .layers
        }
        let ids1 = await m.importPSDFiles(urls: [file])
        XCTAssertEqual(ids1.count, 1, "1回目の取り込み自体は成立する")

        // 続けて、同じ(今は青い)PSD を普通に取り込む。キャッシュが正しければ青い画像になる
        m.psdModeOverride = { _, _ in .layers }
        let ids2 = await m.importPSDFiles(urls: [file])
        XCTAssertEqual(ids2.count, 1)
        let clip2 = try XCTUnwrap(m.project.allClips.first { $0.id == ids2[0] })
        let px = try pngPixel(XCTUnwrap(clip2.src))
        XCTAssertGreaterThan(px.b, 150, "2回目は青い PSD の画像になるはず(実際: r=\(px.r) g=\(px.g) b=\(px.b))")
        XCTAssertLessThan(px.r, 80, "古い赤い画像が再利用されてはいけない(実際: r=\(px.r) g=\(px.g) b=\(px.b))")
    }
}
