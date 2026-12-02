import XCTest
import CoreGraphics
import ImageIO
@testable import MovieCut
import MovieCutCore

/// 位置合わせガイド（仕様 06）の App 側: モデル経由の設定・合わせ込み・Undo・基準画像の縮小。
@MainActor
final class MatchGuideAppTests: XCTestCase {

    private func makeModel() -> ProjectModel {
        var p = Project.new()
        var c = Clip(); c.id = "c1"; c.type = .image; c.start = 0; c.duration = 10
        c.x = 0.4; c.y = 0.6; c.scale = 1.0
        p.tracks[0].clips = [c]
        let m = ProjectModel(project: p)
        m.selectedClipId = "c1"
        m.currentTime = 5
        return m
    }

    func testGuideSetAndClearThroughModel() throws {
        let m = makeModel()
        XCTAssertNil(m.project.matchGuide)
        m.updateMatchGuide("テスト") { g in
            g.verticalLines = [0.25]
            g.subjectBox = MatchGuideBox(cx: 0.5, cy: 0.5, w: 0.3, h: 0.3)
        }
        XCTAssertEqual(m.project.matchGuide?.verticalLines, [0.25])
        // 保存して読み直しても残る
        let data = try m.project.encoded()
        XCTAssertEqual(try Project.decode(from: data).matchGuide?.verticalLines, [0.25])
        m.clearMatchGuide()
        XCTAssertNil(m.project.matchGuide)
        XCTAssertNil(m.matchGuideTargetBox)
    }

    func testAlignSelectedClipThroughModel() {
        let m = makeModel()
        m.updateMatchGuide("テスト") { g in
            g.subjectBox = MatchGuideBox(cx: 0.5, cy: 0.5, w: 0.3, h: 0.3)
        }
        m.matchGuideTargetBox = MatchGuideBox(cx: 0.6, cy: 0.5, w: 0.45, h: 0.45)
        XCTAssertTrue(m.alignSelectedClipToMatchGuide())
        let clip = m.project.tracks[0].clips[0]
        XCTAssertEqual(clip.scale ?? 0, 2.0 / 3.0, accuracy: 1e-9)
        // 被写体の中心が基準の中心へ来る: x' + s' × (対象中心 − 元の中心) = 基準中心
        XCTAssertEqual((clip.x ?? 0) + (clip.scale ?? 0) * (0.6 - 0.4), 0.5, accuracy: 1e-9)
        // Undo 1 回で戻る
        m.effectiveUndoManager.undo()
        XCTAssertEqual(m.project.tracks[0].clips[0].scale ?? 0, 1.0, accuracy: 1e-9)
    }

    func testAlignFailsWithoutGuideOrTarget() {
        let m = makeModel()
        XCTAssertFalse(m.alignSelectedClipToMatchGuide(), "ガイドも対象枠も無いので失敗")
        m.updateMatchGuide("テスト") { _ in }
        XCTAssertFalse(m.alignSelectedClipToMatchGuide(), "対象枠が無いので失敗")
    }

    func testReferenceJPEGDownscalesToMaxWidth() throws {
        // 1920×1080 の単色画像を作る
        let ctx = CGContext(data: nil, width: 1920, height: 1080, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 1920, height: 1080))
        let img = ctx.makeImage()!
        let b64 = try XCTUnwrap(ProjectModel.matchGuideJPEGBase64(img))
        let data = try XCTUnwrap(Data(base64Encoded: b64))
        let src = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil))
        XCTAssertEqual(decoded.width, ProjectModel.matchGuideMaxImageWidth)
        XCTAssertEqual(decoded.height, 540)
    }
}
