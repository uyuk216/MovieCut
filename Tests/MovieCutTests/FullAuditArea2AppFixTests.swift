import XCTest
import MovieCutCore
@testable import MovieCut

/// 全体精査 領域2の確定バグの回帰テスト（統括の仮コード）。
/// A2-B2: シーンを開いて編集中に、そのシーン自身への参照を入れる編集（貼り付け・複製相当）は断られ、
/// 循環参照が作られないこと。
@MainActor
final class FullAuditArea2AppFixTests: XCTestCase {
    func testEditInsideSceneCannotCreateSelfReference() {
        var inner = Clip()
        inner.type = .text
        inner.start = 0
        inner.duration = 3
        var sceneTrack = Track(name: "L"); sceneTrack.clips = [inner]
        let scene = SceneDefinition(id: "scene-f2", name: "S", tracks: [sceneTrack])
        var host = Clip()
        host.type = .scene
        host.sceneId = scene.id
        host.start = 0
        host.duration = 3
        var p = Project.new()
        p.scenes = [scene]
        var hostTrack = Track(name: "L1"); hostTrack.clips = [host]
        p.tracks = [hostTrack]

        let m = ProjectModel(project: p)
        XCTAssertTrue(m.enterScene(scene.id))
        let before = m.rootProject
        m.edit("貼り付け") { view in
            var c2 = Clip()
            c2.type = .scene
            c2.sceneId = scene.id
            c2.start = 5
            c2.duration = 3
            view.tracks[0].clips.append(c2)
        }
        XCTAssertEqual(m.rootProject, before, "循環を作る編集は適用されない")
        XCTAssertFalse(SceneEditing.hasCycle(in: m.rootProject))
    }
}
