import XCTest
@testable import MovieCutCore

/// 細工した数値(Int があふれる大きさ)を持つ EDL / exo を読んでも落ちないことの確認。
final class ImporterOverflowTests: XCTestCase {
    func testEdlHugeTimecodeDoesNotCrash() {
        let edl = """
        TITLE: x
        FCM: NON-DROP FRAME
        001  AX       V     C        99999999999999:00:00:00 99999999999999:00:00:05 00:00:00:00 00:00:05:00
        002  AX       V     C        00:00:00:00 00:00:05:00 9223372036854775807:00:00:00 9223372036854775807:00:00:05
        """
        _ = try? EdlImporter.parse(text: edl)
    }

    func testExoHugeFrameNumbersDoNotCrash() {
        let exo = """
        [exedit]
        width=1920
        height=1080
        rate=30
        scale=1
        [0]
        start=-9223372036854775807
        end=9223372036854775807
        layer=1
        [0.0]
        _name=動画ファイル
        file=a.mp4
        """
        _ = try? ExoImporter.parse(data: Data(exo.utf8))
    }
}
