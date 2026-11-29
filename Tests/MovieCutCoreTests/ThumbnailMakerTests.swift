import XCTest
import CoreGraphics
@testable import MovieCutCore

final class ThumbnailMakerTests: XCTestCase {
    /// 単色の元コマ。
    private func frame(_ w: Int, _ h: Int, gray: UInt8 = 90) -> CGImage {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: CGFloat(gray) / 255, green: CGFloat(gray) / 255, blue: CGFloat(gray) / 255, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()!
    }

    /// RGBA の画素列(行優先、上から)。
    private func pixels(_ img: CGImage) -> [UInt8] {
        var buf = [UInt8](repeating: 0, count: img.width * img.height * 4)
        let ctx = CGContext(data: &buf, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: img.width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return buf
    }

    /// 画像の上から y0..<y1 行に、元と違う画素があるか。
    private func changedRows(_ a: CGImage, _ b: CGImage, _ y0: Int, _ y1: Int) -> Bool {
        let pa = pixels(a), pb = pixels(b)
        let w = a.width
        for y in y0..<y1 { for i in (y * w * 4)..<((y + 1) * w * 4) where pa[i] != pb[i] { return true } }
        return false
    }

    func testEverySizeProducesExactPixelCounts() throws {
        for size in ThumbnailSize.allCases {
            for fit in ThumbnailFit.allCases {
                let img = try XCTUnwrap(ThumbnailMaker.make(frame: frame(160, 90), spec: ThumbnailSpec(size: size, fit: fit)))
                XCTAssertEqual(img.width, size.width); XCTAssertEqual(img.height, size.height)
            }
        }
        XCTAssertEqual([ThumbnailSize.landscape.width, ThumbnailSize.landscape.height], [1280, 720])
        XCTAssertEqual([ThumbnailSize.portrait.width, ThumbnailSize.portrait.height], [1080, 1920])
        XCTAssertEqual([ThumbnailSize.square.width, ThumbnailSize.square.height], [1080, 1080])
    }

    func testPlacementCoverFillsAndContainFits() {
        let src = CGSize(width: 1920, height: 1080), canvas = CGSize(width: 1080, height: 1920)
        let cover = ThumbnailMaker.placement(source: src, canvas: canvas, fit: .cover)
        XCTAssertGreaterThanOrEqual(cover.width, canvas.width - 0.001); XCTAssertEqual(cover.height, canvas.height, accuracy: 0.001)
        let contain = ThumbnailMaker.placement(source: src, canvas: canvas, fit: .contain)
        XCTAssertEqual(contain.width, canvas.width, accuracy: 0.001); XCTAssertLessThan(contain.height, canvas.height)
    }

    func testCoverHasNoLetterboxButContainDoes() throws {
        let bg = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        let cover = try XCTUnwrap(ThumbnailMaker.make(frame: frame(160, 90, gray: 255), spec: ThumbnailSpec(size: .portrait, fit: .cover), background: bg))
        let contain = try XCTUnwrap(ThumbnailMaker.make(frame: frame(160, 90, gray: 255), spec: ThumbnailSpec(size: .portrait, fit: .contain), background: bg))
        func px(_ i: CGImage, _ y: Int) -> [UInt8] { let p = pixels(i), o = (y * i.width + 540) * 4; return Array(p[o..<o + 3]) }
        XCTAssertEqual(px(cover, 5), [255, 255, 255])
        XCTAssertEqual(px(contain, 5), [255, 0, 0])
    }

    func testTextChangesPixelsInTheTargetBand() throws {
        let f = frame(160, 90)
        let plain = try XCTUnwrap(ThumbnailMaker.make(frame: f, spec: ThumbnailSpec(size: .landscape)))
        for (pos, band) in [(ThumbnailTextPosition.top, 0..<250), (.middle, 200..<520), (.bottom, 470..<720)] {
            let t = ThumbnailText(text: "テスト", position: pos)
            let withText = try XCTUnwrap(ThumbnailMaker.make(frame: f, spec: ThumbnailSpec(size: .landscape, text: t)))
            XCTAssertTrue(changedRows(plain, withText, band.lowerBound, band.upperBound), "\(pos)")
        }
        // 下に置いたとき、上の 1/4 は変わらない
        let bottom = try XCTUnwrap(ThumbnailMaker.make(frame: f, spec: ThumbnailSpec(size: .landscape, text: ThumbnailText(text: "テスト", position: .bottom))))
        XCTAssertFalse(changedRows(plain, bottom, 0, 180))
    }

    func testOutlineAddsPixelsAndColorIsUsed() throws {
        let f = frame(160, 90)
        func make(_ t: ThumbnailText) -> CGImage { ThumbnailMaker.make(frame: f, spec: ThumbnailSpec(size: .square, text: t))! }
        let a = make(ThumbnailText(text: "A", position: .middle, outline: false))
        let b = make(ThumbnailText(text: "A", position: .middle, outline: true))
        XCTAssertTrue(changedRows(a, b, 0, 1080))
        let red = make(ThumbnailText(text: "■", position: .middle, colorHex: "#ff0000", outline: false))
        let p = pixels(red)
        let reds = stride(from: 0, to: p.count, by: 4).filter { p[$0] > 200 && p[$0 + 1] < 40 && p[$0 + 2] < 40 }.count
        XCTAssertGreaterThan(reds, 100, "reds=\(reds) sample=\(Array(p[(540 * 1080 + 540) * 4..<(540 * 1080 + 540) * 4 + 4]))")
    }

    /// 大きさ最大・複数行でも、全行が画像の中(上下の余白の内側)に収まる(縦方向も縮める)。
    func testManyLinesAtMaxSizeStayInsideTheImage() throws {
        let f = frame(160, 90)
        let rows = 5
        for pos in [ThumbnailTextPosition.top, .middle, .bottom] {
            let t = ThumbnailText(text: Array(repeating: "■■■", count: rows).joined(separator: "\n"), position: pos,
                                  sizeRatio: ThumbnailText.sizeRatioRange.upperBound, outline: false)
            let img = try XCTUnwrap(ThumbnailMaker.make(frame: f, spec: ThumbnailSpec(size: .landscape, text: t)))
            let p = pixels(img)
            let w = img.width, h = img.height
            func inked(_ y: Int) -> Bool { (0..<w).contains { p[(y * w + $0) * 4] > 200 } }
            let inkRows = (0..<h).filter(inked)
            let margin = Int(Double(min(w, h)) * ThumbnailMaker.marginRatio)
            XCTAssertGreaterThanOrEqual(inkRows.first ?? -1, margin - 2, "\(pos) top")
            XCTAssertLessThanOrEqual(inkRows.last ?? h, h - margin + 2, "\(pos) bottom")
            // 行ごとに画素がある: 文字のある範囲を行数で等分した帯のすべてに文字がある
            let lo = inkRows.first ?? 0, hi = inkRows.last ?? 0
            XCTAssertGreaterThan(hi - lo, h / 2, "\(pos) spans")
            for i in 0..<rows {
                let a = lo + (hi - lo) * i / rows, b = lo + (hi - lo) * (i + 1) / rows
                XCTAssertTrue((a..<max(a + 1, b)).contains(where: inked), "\(pos) row \(i)")
            }
            // 配置の意味は変わらない
            switch pos {
            case .top: XCTAssertLessThan(lo, h / 4, "top anchored")
            case .bottom: XCTAssertGreaterThan(hi, h * 3 / 4, "bottom anchored")
            case .middle: XCTAssertEqual(Double(lo + hi) / 2, Double(h) / 2, accuracy: Double(h) * 0.05, "middle centered")
            }
        }
    }

    func testBoundaryCasesAreSafe() throws {
        let f = frame(160, 90)
        let plain = try XCTUnwrap(ThumbnailMaker.make(frame: f, spec: ThumbnailSpec(size: .landscape)))
        // 文字なし・空文字・空白だけ・文字の指定が nil は同じ画素
        for text in ["", "  \n ", "\n\n"] {
            let img = try XCTUnwrap(ThumbnailMaker.make(frame: f, spec: ThumbnailSpec(size: .landscape, text: ThumbnailText(text: text))))
            XCTAssertFalse(changedRows(plain, img, 0, 720))
        }
        // 極端な大きさ・長い文字・不正な色でも落ちない
        let long = ThumbnailText(text: String(repeating: "あ", count: 200), sizeRatio: 9, colorHex: "zzz", font: "NoSuchFont")
        XCTAssertNotNil(ThumbnailMaker.make(frame: f, spec: ThumbnailSpec(size: .portrait, text: long)))
        XCTAssertNotNil(ThumbnailMaker.make(frame: f, spec: ThumbnailSpec(size: .square, text: ThumbnailText(text: "x", sizeRatio: -1))))
        // 極端な縦横比の元コマ(1×1、細長い)
        XCTAssertNotNil(ThumbnailMaker.make(frame: frame(1, 1), spec: ThumbnailSpec(size: .portrait)))
        XCTAssertNotNil(ThumbnailMaker.make(frame: frame(4000, 2), spec: ThumbnailSpec(size: .square, fit: .contain)))
        XCTAssertEqual(ThumbnailMaker.placement(source: .zero, canvas: CGSize(width: 10, height: 10), fit: .cover), CGRect(x: 0, y: 0, width: 10, height: 10))
    }

    func testWriteProducesFilesInEveryFormat() throws {
        var p = Project.new(); p.width = 160; p.height = 90
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("thumbmaker-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for fmt in StillFormat.allCases {
            let url = dir.appendingPathComponent("t.\(fmt.fileExtension)")
            try ThumbnailMaker.write(project: p, at: 0, spec: ThumbnailSpec(size: .portrait, text: ThumbnailText(text: "題")), format: fmt, to: url)
            let src = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
            let img = try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil))
            XCTAssertEqual([img.width, img.height], [1080, 1920], fmt.title)
        }
        p.width = 0
        XCTAssertThrowsError(try ThumbnailMaker.write(project: p, at: 0, spec: ThumbnailSpec(), format: .png, to: dir.appendingPathComponent("x.png")))
    }
}
