import XCTest
import CoreGraphics
import ImageIO
@testable import MovieCutCore

/// X1 画像の切り抜き: 指定どおりの画素が切り出されること、範囲外・空・大きすぎる指定の扱い、書き出し。
final class ImageCropTests: XCTestCase {
    /// 画素ごとに色が違う合成画像(R = x, G = y, B = 7、不透明)。
    private func gradient(_ w: Int, _ h: Int) -> CGImage {
        var data = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h { for x in 0..<w { let o = (y * w + x) * 4; data[o] = UInt8(x); data[o + 1] = UInt8(y); data[o + 2] = 7 } }
        let ctx = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return ctx.makeImage()!
    }

    /// 画像を RGBA に描き直して (x, y) の画素を読む(左上が原点)。
    private func pixel(_ img: CGImage, _ x: Int, _ y: Int) -> [UInt8] {
        var data = [UInt8](repeating: 0, count: img.width * img.height * 4)
        let ctx = CGContext(data: &data, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: img.width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        let o = (y * img.width + x) * 4
        return Array(data[o..<o + 4])
    }

    private func tmpDir() -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("imgcrop-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    func testCropsExactPixels() throws {
        let img = gradient(40, 30)
        let out = try ImageCrop.crop(img, to: .init(x: 10, y: 5, width: 8, height: 6))
        XCTAssertEqual(out.image.width, 8); XCTAssertEqual(out.image.height, 6)
        XCTAssertFalse(out.clamped)
        XCTAssertEqual(pixel(out.image, 0, 0), [10, 5, 7, 255])      // 左上
        XCTAssertEqual(pixel(out.image, 7, 5), [17, 10, 7, 255])     // 右下(10+7, 5+5)
        XCTAssertEqual(pixel(out.image, 3, 2), [13, 7, 7, 255])
    }

    func testWholeImageAndEdges() throws {
        let img = gradient(16, 9)
        let all = try ImageCrop.crop(img, to: .init(x: 0, y: 0, width: 16, height: 9))
        XCTAssertEqual(all.image.width, 16); XCTAssertFalse(all.clamped)
        let one = try ImageCrop.crop(img, to: .init(x: 15, y: 8, width: 1, height: 1))   // 右下の 1 ピクセル
        XCTAssertEqual(one.image.width, 1); XCTAssertEqual(pixel(one.image, 0, 0), [15, 8, 7, 255])
    }

    func testPartlyOutsideIsClamped() throws {
        let img = gradient(20, 20)
        let a = try ImageCrop.crop(img, to: .init(x: 15, y: 15, width: 10, height: 10))   // 右下にはみ出す
        XCTAssertEqual(a.rect, .init(x: 15, y: 15, width: 5, height: 5)); XCTAssertTrue(a.clamped)
        XCTAssertEqual(pixel(a.image, 4, 4), [19, 19, 7, 255])
        let b = try ImageCrop.crop(img, to: .init(x: -4, y: -2, width: 10, height: 10))   // 左上にはみ出す
        XCTAssertEqual(b.rect, .init(x: 0, y: 0, width: 6, height: 8)); XCTAssertTrue(b.clamped)
        let c = try ImageCrop.crop(img, to: .init(x: -5, y: -5, width: 500, height: 500)) // 画像より大きい → 全体
        XCTAssertEqual(c.rect, .init(x: 0, y: 0, width: 20, height: 20)); XCTAssertTrue(c.clamped)
    }

    func testEmptyAndOutOfBoundsAreErrors() {
        let img = gradient(20, 20)
        for r in [ImageCrop.PixelRect(x: 0, y: 0, width: 0, height: 5), .init(x: 0, y: 0, width: 5, height: 0), .init(x: 3, y: 3, width: -4, height: 5)] {
            XCTAssertThrowsError(try ImageCrop.crop(img, to: r)) { XCTAssertEqual($0 as? ImageCrop.CropError, .emptyRegion) }
        }
        for r in [ImageCrop.PixelRect(x: 20, y: 0, width: 5, height: 5), .init(x: 0, y: 20, width: 5, height: 5), .init(x: -10, y: 0, width: 10, height: 5),
                  .init(x: Int.max, y: 0, width: Int.max, height: 5)] {
            XCTAssertThrowsError(try ImageCrop.crop(img, to: r)) { XCTAssertEqual($0 as? ImageCrop.CropError, .outOfBounds) }
        }
    }

    func testPixelRectFromDisplayCrop() {
        XCTAssertEqual(ImageCrop.pixelRect(from: Crop(), imageWidth: 100, imageHeight: 50), .init(x: 0, y: 0, width: 100, height: 50))
        XCTAssertEqual(ImageCrop.pixelRect(from: Crop(l: 0.1, t: 0.2, r: 0.25, b: 0), imageWidth: 100, imageHeight: 50), .init(x: 10, y: 10, width: 65, height: 40))
        // 極端な値でも 1×1 は残る
        let r = ImageCrop.pixelRect(from: Crop(l: 0.95, t: 0, r: 0.95, b: 0), imageWidth: 100, imageHeight: 50)
        XCTAssertGreaterThanOrEqual(r.width, 1)
    }

    /// 右端・下端は Renderer.cropped と同じ round(w - r·w)(r·w がちょうど .5 でも 1px ずれない)。
    func testPixelRectRightBottomRoundingMatchesRenderer() {
        XCTAssertEqual(ImageCrop.pixelRect(from: Crop(l: 0, t: 0, r: 0.05, b: 0), imageWidth: 10, imageHeight: 10).width, 10)
        XCTAssertEqual(ImageCrop.pixelRect(from: Crop(l: 0, t: 0, r: 0, b: 0.05), imageWidth: 10, imageHeight: 10).height, 10)
    }

    func testExportWritesFileAndNeverOverwrites() throws {
        let dir = tmpDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let src = dir.appendingPathComponent("src.png")
        try StillExporter.writeImage(gradient(40, 30), format: .png, to: src)
        XCTAssertEqual(ImageCrop.imageSize(at: src)?.width, 40)
        XCTAssertEqual(ImageCrop.imageSize(at: src)?.height, 30)
        let out = dir.appendingPathComponent("out", isDirectory: true)
        let r1 = try ImageCrop.export(source: src, rect: .init(x: 10, y: 5, width: 8, height: 6), format: .png, to: out)
        XCTAssertEqual(r1.url.lastPathComponent, "src_crop_10_5_8x6.png")
        let loaded = try XCTUnwrap(ImageCrop.loadImage(at: r1.url))
        XCTAssertEqual(loaded.width, 8); XCTAssertEqual(pixel(loaded, 0, 0), [10, 5, 7, 255])
        let r2 = try ImageCrop.export(source: src, rect: .init(x: 10, y: 5, width: 8, height: 6), format: .png, to: out)
        XCTAssertEqual(r2.url.lastPathComponent, "src_crop_10_5_8x6-2.png")
        let j = try ImageCrop.export(source: src, rect: .init(x: 0, y: 0, width: 4, height: 4), format: .jpeg, to: out)
        XCTAssertEqual(j.url.pathExtension, "jpg"); XCTAssertEqual(ImageCrop.imageSize(at: j.url)?.width, 4)
    }

    func testExportErrorsWriteNothing() throws {
        let dir = tmpDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let out = dir.appendingPathComponent("out", isDirectory: true)
        XCTAssertThrowsError(try ImageCrop.export(source: dir.appendingPathComponent("none.png"), rect: .init(x: 0, y: 0, width: 1, height: 1), format: .png, to: out)) {
            XCTAssertEqual($0 as? ImageCrop.CropError, .cannotLoad)
        }
        let src = dir.appendingPathComponent("s.png")
        try StillExporter.writeImage(gradient(10, 10), format: .png, to: src)
        XCTAssertThrowsError(try ImageCrop.export(source: src, rect: .init(x: 50, y: 50, width: 5, height: 5), format: .png, to: out))
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.path), "失敗したら出力フォルダも作らない")
    }

    /// 書き込みが途中で失敗しても、最終パスにも一時ファイルにも壊れたファイルを残さない(最終チェック修正B)。
    func testWriteFailureLeavesNoFiles() throws {
        let dir = tmpDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let src = dir.appendingPathComponent("s.png")
        try StillExporter.writeImage(gradient(10, 10), format: .png, to: src)
        let out = dir.appendingPathComponent("out", isDirectory: true)
        struct Boom: Error {}
        XCTAssertThrowsError(try ImageCrop.export(source: src, rect: .init(x: 0, y: 0, width: 5, height: 5), format: .png, to: out,
                                                  writer: { _, _, url in try Data([1, 2, 3]).write(to: url); throw Boom() })) {
            XCTAssertEqual($0 as? ImageCrop.CropError, .cannotWrite)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path), [], "途中までの書き込みが残らない")
    }

    func testExportDoesNotExposePartFileOnSuccess() throws {
        let dir = tmpDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let src = dir.appendingPathComponent("s.png")
        try StillExporter.writeImage(gradient(10, 10), format: .png, to: src)
        let out = dir.appendingPathComponent("out", isDirectory: true)
        let r = try ImageCrop.export(source: src, rect: .init(x: 0, y: 0, width: 5, height: 5), format: .png, to: out)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path), [r.url.lastPathComponent])
    }
}
