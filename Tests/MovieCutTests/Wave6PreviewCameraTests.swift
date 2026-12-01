import XCTest
import AppKit
import MovieCutCore
@testable import MovieCut

/// 第6波 B-4: カメラ使用時、プレビューの枠・取っ手・当たり判定は見た目(カメラ後)と一致する。
@MainActor
final class Wave6PreviewCameraTests: XCTestCase {
    private func writeSolid() throws -> String {
        let c = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(srgbRed: 0.9, green: 0.3, blue: 0.2, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("w6cam-\(UUID().uuidString).png")
        let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, c.makeImage()!, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url.path
    }

    /// 左寄り(x = 0.25)の小さい画像と、そこを画面中央に映すカメラ(位置 x = 0.25)。
    private func model(orbit: Double = 0, fov: Double = CameraSettings.defaultFov) throws -> ProjectModel {
        var p = Project.new()
        p.width = 1280; p.height = 720; p.characters = []
        var c = Clip(); c.id = "p"; c.type = .image; c.src = try writeSolid(); c.start = 0; c.duration = 4; c.x = 0.25; c.y = 0.5; c.scale = 0.2
        p.tracks[0].clips = [c]
        var cam = CameraSettings(); cam.x = 0.25; cam.targetX = 0.25; cam.orbit = orbit; cam.fov = fov
        p.camera = cam
        let m = ProjectModel(project: p)
        m.currentTime = 1
        return m
    }

    private func preview(_ m: ProjectModel) -> PreviewCanvasView {
        let v = PreviewCanvasView()
        v.frame = NSRect(x: 0, y: 0, width: 640, height: 400)
        v.model = m
        v.setPlaceholder(project: m.project)
        v.layoutSubtreeIfNeeded()
        v.layout()
        return v
    }

    func testClickWhereClipAppearsSelectsIt() throws {
        let m = try model()
        let v = preview(m)
        let f = v.frameForTest
        // カメラ後の見た目では、画像は画面の中央にある
        XCTAssertTrue(v.selectTopmost(atViewPoint: CGPoint(x: f.midX, y: f.midY)), "見た目の位置で選べる")
        XCTAssertEqual(m.selectedClipId, "p")
        let o = try XCTUnwrap(v.overlay)
        let c = v.viewPoint(o.box.center, canvas: o.canvas)
        XCTAssertEqual(c.x, f.midX, accuracy: 0.5, "枠の中心も見た目の位置に描く")
        XCTAssertEqual(c.y, f.midY, accuracy: 0.5)
    }

    func testViewCanvasRoundTripWithRotationAndZoom() throws {
        let m = try model(orbit: 30, fov: 30)
        let v = preview(m)
        let canvas = CGSize(width: 1280, height: 720)
        for p in [CGPoint(x: 100, y: 50), CGPoint(x: 640, y: 360), CGPoint(x: 1000, y: 600)] {
            let back = v.canvasPoint(v.viewPoint(p, canvas: canvas), canvas: canvas)
            XCTAssertEqual(back.x, p.x, accuracy: 1e-6); XCTAssertEqual(back.y, p.y, accuracy: 1e-6)
        }
    }

    func testDragUnderZoomMovesByScreenDistance() throws {
        let m = try model(fov: 30)   // 拡大(zoom > 1)
        let v = preview(m)
        let f = v.frameForTest
        XCTAssertTrue(v.selectTopmost(atViewPoint: CGPoint(x: f.midX, y: f.midY)))
        v.endManipulation()
        let o = try XCTUnwrap(v.overlay)
        let start = v.viewPoint(o.box.center, canvas: o.canvas)
        XCTAssertTrue(v.beginManipulation(atViewPoint: start))
        v.dragManipulation(toViewPoint: CGPoint(x: start.x + 64, y: start.y))
        v.endManipulation()
        let moved = try XCTUnwrap(m.clip("p"))
        let zoom = try XCTUnwrap(m.project.camera).state(at: 1).zoom
        XCTAssertGreaterThan(zoom, 1)
        XCTAssertEqual(moved.x!, 0.25 + 64 / f.width / zoom, accuracy: 1e-6, "画面で 64pt 動かすと、拡大のぶん小さくキャンバスで動く(ポインタに付いてくる)")
        // 動かした後も、枠の中心はポインタの位置に見える
        let o2 = try XCTUnwrap(PreviewView.overlayTarget(model: m, project: m.project, time: 1, assets: m.assets))
        XCTAssertEqual(v.viewPoint(o2.box.center, canvas: o2.canvas).x, start.x + 64, accuracy: 0.5)
    }
}
