import XCTest
import CoreGraphics
@testable import MovieCutCore

/// 縦書き＋ルビ＋改行コードの組み合わせ(仕様14 §8 の要確認)の再現テスト。
/// 静的縦書き経路(RendererTextChars の vIndex)は、改行を数えない配置
/// (VerticalText.layout は splitLines で改行を落とす)と対応表を合わせる必要がある。
/// CRLF・単独CR が改行として扱われないと、改行より後ろのルビが消える。
/// 実測(サイズ64・読み「かん」): 正常なら読みの画素は約1400増える。
/// ルビ無し同士の再描画差(列間隔変化に伴う誤差)は数画素だったため、余裕を見て200を境にする。
final class RubyVerticalCRLFTests: XCTestCase {

    /// 縦書きで text を描き、明るい画素の数を返す。rubies が空なら読みは描かれない。
    private func brightPixelCount(text: String, rubies: [MarkupRuby]) -> Int {
        let w = 480, h = 360
        var d = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &d, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        var style = TextStyle()
        style.vertical = true
        let r = Renderer(project: Project(), assets: RenderAssets())
        r.drawTextChars(text, x: 240, y: 180, size: 64, color: "#ffffff", font: "Hiragino Sans",
                        outline: "#000000", ctx: ctx, cacheable: false, style: style,
                        visible: nil, charAnim: nil, markupRubies: rubies)
        var count = 0
        for i in stride(from: 0, to: d.count, by: 4) where d[i] > 200 { count += 1 }
        return count
    }

    private func rubyOnKan() -> [MarkupRuby] {
        // 「あ」の次の列の「漢」へ読みを付ける。start/end は本文の Character 位置。
        [MarkupRuby(start: 2, end: 3, reading: "かん")]
    }

    private func assertRubyDrawn(_ text: String, _ label: String) {
        let plain = brightPixelCount(text: text, rubies: [])
        let with = brightPixelCount(text: text, rubies: rubyOnKan())
        XCTAssertGreaterThan(plain, 0, "\(label): 親文字が描かれていること")
        XCTAssertGreaterThan(with, plain + 200, "\(label): 読みのぶん画素が増えること (plain=\(plain), with=\(with))")
    }

    func testVerticalRubyWithLF() {
        assertRubyDrawn("あ\n漢", "LF")
    }

    func testVerticalRubyWithCRLF() {
        assertRubyDrawn("あ\r\n漢", "CRLF")
    }

    func testVerticalRubyWithCR() {
        assertRubyDrawn("あ\r漢", "単独CR")
    }
}
