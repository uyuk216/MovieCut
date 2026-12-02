import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import MovieCutCore

/// 位置合わせガイド（マッチカット支援、仕様 06）の App 側。
/// 保存形式と計算は MovieCutCore(`MatchGuide`)。ここは登録（今のコマを写す）・Undo・表示状態だけを持つ。
/// ガイドの実体はプロジェクト保存（`Project.matchGuide`）。対象枠は作業中だけの状態で、保存しない（仕様 S-01）。
extension ProjectModel {
    /// 基準画像の最大幅（登録時にここまで縮める。プロジェクトファイルが重くなりすぎないため）。
    static let matchGuideMaxImageWidth = 960

    /// いまのガイド（未登録なら nil）。
    var matchGuide: MatchGuide? { project.matchGuide }

    /// ガイドを変更する共通処理（1 操作 = 1 回の Undo）。整えた形で保存する。
    func updateMatchGuide(_ name: String, _ change: (inout MatchGuide) -> Void) {
        edit(name) { p in
            var g = p.matchGuide ?? MatchGuide()
            change(&g)
            p.matchGuide = g.normalized
        }
    }

    /// ガイドを丸ごと消す。
    func clearMatchGuide() {
        edit("位置合わせガイドを削除") { p in p.matchGuide = nil }
        matchGuideTargetBox = nil
    }

    /// いま画面に出ているコマを基準として登録する（仕様 G-01）。
    /// 既にガイドがある場合は、線と被写体枠はそのままに基準画像と基準位置だけ差し替える。
    /// 描画できない（素材が無い等）ときは false を返し、ガイドは変えない。
    @discardableResult
    func registerMatchGuideReference() -> Bool {
        guard let frame = Renderer(project: project, assets: assets).renderImage(t: currentTime),
              let jpeg = Self.matchGuideJPEGBase64(frame) else { return false }
        let clipId = selectedClip?.id
        let t = currentTime
        updateMatchGuide("基準フレームを登録") { g in
            g.imageBase64 = jpeg
            g.referenceClipId = clipId
            g.referenceTime = t
        }
        return matchGuide != nil
    }

    /// 対象枠とガイドからのずれ（対象枠が置かれていて、ガイドに被写体枠があるときだけ）。
    var matchGuideOffset: MatchGuideMath.Offset? {
        guard let g = matchGuide, let target = matchGuideTargetBox else { return nil }
        return MatchGuideMath.offset(target: target, guide: g.subjectBox)
    }

    /// 選択中のクリップを基準に合わせる（仕様 A-01〜A-05）。回転には触らない。
    /// 対象は表示中の時刻（再生ヘッド位置）で、キーフレームのある項目はその時刻のキーを直す。
    @discardableResult
    func alignSelectedClipToMatchGuide() -> Bool {
        guard let g = matchGuide, let target = matchGuideTargetBox,
              let sel = selectedClip else { return false }
        let id = sel.id, t = currentTime
        var done = false
        edit("基準に合わせる") { p in
            guard let loc = ClipEditing.locate(id, in: p) else { return }
            var clip = p.tracks[loc.track].clips[loc.index]
            guard MatchGuideEditing.align(&clip, to: g, targetBox: target, atProjectTime: t) else { return }
            p.tracks[loc.track].clips[loc.index] = clip
            done = true
        }
        return done
    }

    /// 基準画像（登録済みの静止画）。シートとプレビューの重ね表示で使う。
    func matchGuideReferenceImage() -> CGImage? {
        guard let b64 = matchGuide?.imageBase64,
              let data = Data(base64Encoded: b64),
              let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    /// 静止画を最大幅まで縮めて JPEG の base64 文字列にする。
    static func matchGuideJPEGBase64(_ image: CGImage) -> String? {
        let scale = image.width > matchGuideMaxImageWidth ? Double(matchGuideMaxImageWidth) / Double(image.width) : 1
        let w = max(1, Int((Double(image.width) * scale).rounded()))
        let h = max(1, Int((Double(image.height) * scale).rounded()))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let small = ctx.makeImage() else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, small, [kCGImageDestinationLossyCompressionQuality: 0.75] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return (out as Data).base64EncodedString()
    }
}
