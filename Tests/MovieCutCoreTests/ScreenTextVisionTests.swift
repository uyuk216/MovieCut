import XCTest
import CoreGraphics
import CoreText
@testable import MovieCutCore

/// 第7波 配線: VNRecognizeText の実走(合成した絵を実際に読む)。
final class ScreenTextVisionTests: XCTestCase {
    func image(_ text: String, size: CGSize = CGSize(width: 800, height: 300)) -> CGImage {
        let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(origin: .zero, size: size))
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 110, nil)
        let attr = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: CGColor(gray: 0, alpha: 1)])
        let line = CTLineCreateWithAttributedString(attr)
        ctx.textPosition = CGPoint(x: 40, y: 100)
        CTLineDraw(line, ctx)
        return ctx.makeImage()!
    }

    func testDetectsRealTextWithTopLeftNormalizedRect() throws {
        let lines = ScreenTextDetection.detect(in: image("HELLO WORLD"), t: 1.5, languages: ["en-US"])
        let hit = try XCTUnwrap(lines.first { $0.text.uppercased().contains("HELLO") }, "検出結果: \(lines.map(\.text))")
        XCTAssertEqual(hit.t, 1.5)
        XCTAssertGreaterThanOrEqual(hit.confidence, ScreenTextDetection.defaultMinConfidence)
        // 絵の下寄り(y=100〜210 / 300)に描いたので、左上原点の y は中央より下(0.3〜0.7)にある
        XCTAssertGreaterThan(hit.rect.y, 0.25)
        XCTAssertLessThan(hit.rect.y + hit.rect.h, 0.8)
        XCTAssertGreaterThan(hit.rect.x, 0.02)
        XCTAssertLessThanOrEqual(hit.rect.x + hit.rect.w, 1.0)
    }

    func testBlankImageHasNoLinesAndHighThresholdDropsEverything() {
        XCTAssertTrue(ScreenTextDetection.detect(in: image(""), t: 0, languages: ["en-US"]).isEmpty)
        XCTAssertTrue(ScreenTextDetection.detect(in: image("HELLO"), t: 0, languages: ["en-US"], minConfidence: 1.1).isEmpty)
    }
}
