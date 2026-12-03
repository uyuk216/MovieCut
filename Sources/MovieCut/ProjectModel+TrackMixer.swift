import Foundation
import MovieCutCore

/// トラックミキサー(出力 ▸ トラックミキサー…)の編集。レイヤー単位の音量・パン・消音・ソロ・リセット。
/// 音量・パンのスライダーは、ドラッグ中は `liveTrackVolume` / `liveTrackPan`(Undo に積まない)で動かし、離したときに `commitGesture` で 1 回にまとめる。
extension ProjectModel {
    static let trackVolumeUndoName = "レイヤーの音量"
    static let trackPanUndoName = "レイヤーのパン"

    /// 音量(線形 0〜2)。1 操作 = 1 回の Undo。変わらなければ false。
    @discardableResult
    func setTrackVolume(_ index: Int, _ volume: Double) -> Bool {
        guard !isLocked, let p = LayerEditing.setTrackVolume(in: project, index: index, volume) else { return false }
        return edit(Self.trackVolumeUndoName) { $0 = p }
    }

    /// パン(-1〜1)。1 操作 = 1 回の Undo。変わらなければ false。
    @discardableResult
    func setTrackPan(_ index: Int, _ pan: Double) -> Bool {
        guard !isLocked, let p = LayerEditing.setTrackPan(in: project, index: index, pan) else { return false }
        return edit(Self.trackPanUndoName) { $0 = p }
    }

    /// ドラッグ中の音量(Undo に積まない)。ドラッグ(`beginGesture` 〜 `commitGesture`)の最中なら Undo に積まず、
    /// そうでなければ(キーボードや VoiceOver でスライダーを動かしたときなど)1 回の編集にする
    /// (`liveClipProperty` と同じ約束。ジェスチャの外で `updateGesture` に渡すと、変更が黙って捨てられてつまみが元の値へ戻る)。
    func liveTrackVolume(_ index: Int, _ volume: Double) {
        guard !isLocked, let p = LayerEditing.setTrackVolume(in: project, index: index, volume) else { return }
        if gestureBase != nil { updateGesture(p) } else { edit(Self.trackVolumeUndoName) { $0 = p } }
    }

    /// ドラッグ中のパン(Undo に積まない)。ジェスチャの外では 1 回の編集にする(`liveTrackVolume` と同じ)。
    func liveTrackPan(_ index: Int, _ pan: Double) {
        guard !isLocked, let p = LayerEditing.setTrackPan(in: project, index: index, pan) else { return }
        if gestureBase != nil { updateGesture(p) } else { edit(Self.trackPanUndoName) { $0 = p } }
    }

    /// ミュートの切り替え。
    @discardableResult
    func toggleTrackMuted(_ index: Int) -> Bool {
        guard !isLocked, project.tracks.indices.contains(index),
              let p = LayerEditing.setMuted(in: project, index: index, !project.tracks[index].isMuted) else { return false }
        return edit("レイヤーの消音") { $0 = p }
    }

    /// ソロの切り替え(レイヤー欄のソロと同じ編集)。
    @discardableResult
    func toggleTrackSolo(_ index: Int) -> Bool {
        toggleLayerSolo(index)
    }

    /// このレイヤーの音量・パン・消音・ソロを標準に戻す。
    @discardableResult
    func resetTrackMix(_ index: Int) -> Bool {
        guard !isLocked, let p = LayerEditing.resetTrackMix(in: project, index: index) else { return false }
        return edit("レイヤーのミックスをリセット") { $0 = p }
    }
}

// MARK: バス・センド・仕上げの設定(第7波 配線)

extension ProjectModel {
    static let busUndoName = "ミキサーのバス"
    static let colorSettingsUndoName = "色管理(既定の入力色空間)"
    static let hdrUndoName = "HDR 書き出し"

    /// バスを足す(名前は「バス N」)。1 回の Undo。
    @discardableResult
    func addMixerBus() -> String? {
        guard !isLocked else { return nil }
        let bus = MixerBus(name: String(format: L10n.t("バス %d"), project.mixerBuses.count + 1))
        guard edit("バスを追加", { $0.mixerBuses.append(bus) }) else { return nil }
        return bus.id
    }

    /// バスを消す。そのバスを出力先・センド先にしていたレイヤーの指定も外す(宙に浮かせない)。
    @discardableResult
    func removeMixerBus(_ id: String) -> Bool {
        guard !isLocked, project.mixerBuses.contains(where: { $0.id == id }) else { return false }
        return edit("バスを削除") { p in
            p.mixerBuses.removeAll { $0.id == id }
            for i in p.tracks.indices {
                if p.tracks[i].outputBusId == id { p.tracks[i].outputBusId = nil }
                p.tracks[i].busSends.removeAll { $0.busId == id }
            }
        }
    }

    @discardableResult
    func renameMixerBus(_ id: String, _ name: String) -> Bool {
        guard !isLocked, let i = project.mixerBuses.firstIndex(where: { $0.id == id }), project.mixerBuses[i].name != name else { return false }
        return edit("バスの名前") { $0.mixerBuses[i].name = name }
    }

    /// ドラッグ中のバスの音量(1 は書かない)。ジェスチャの中なら Undo に積まない(`liveTrackVolume` と同じ約束)。
    func liveBusGain(_ id: String, _ gain: Double) {
        guard !isLocked, let i = project.mixerBuses.firstIndex(where: { $0.id == id }) else { return }
        var p = project
        p.mixerBuses[i].gain = gain == 1 ? nil : min(max(gain, 0), 2)
        if gestureBase != nil { updateGesture(p) } else { edit(Self.busUndoName) { $0 = p } }
    }

    /// ドラッグ中のバスのパン(0 は書かない)。
    func liveBusPan(_ id: String, _ pan: Double) {
        guard !isLocked, let i = project.mixerBuses.firstIndex(where: { $0.id == id }) else { return }
        var p = project
        p.mixerBuses[i].pan = pan == 0 ? nil : min(max(pan, -1), 1)
        if gestureBase != nil { updateGesture(p) } else { edit(Self.busUndoName) { $0 = p } }
    }

    /// レイヤーの出力先バス(nil はマスターへ直行 = 従来どおり)。
    @discardableResult
    func setTrackOutputBus(_ index: Int, _ busId: String?) -> Bool {
        guard !isLocked, project.tracks.indices.contains(index), project.tracks[index].outputBusId != busId else { return false }
        return edit("レイヤーの出力先") { $0.tracks[index].outputBusId = busId }
    }

    /// レイヤーからバスへのセンドを足す(同じバスへは 1 本まで。量は 1)。
    @discardableResult
    func addBusSend(_ index: Int, to busId: String) -> Bool {
        guard !isLocked, project.tracks.indices.contains(index),
              project.mixerBuses.contains(where: { $0.id == busId }),
              !project.tracks[index].busSends.contains(where: { $0.busId == busId }) else { return false }
        return edit("センドを追加") { $0.tracks[index].busSends.append(BusSend(busId: busId)) }
    }

    @discardableResult
    func removeBusSend(_ index: Int, busId: String) -> Bool {
        guard !isLocked, project.tracks.indices.contains(index),
              project.tracks[index].busSends.contains(where: { $0.busId == busId }) else { return false }
        return edit("センドを削除") { $0.tracks[index].busSends.removeAll { $0.busId == busId } }
    }

    /// ドラッグ中のセンド量(1 は書かない)。
    func liveSendLevel(_ index: Int, busId: String, _ level: Double) {
        guard !isLocked, project.tracks.indices.contains(index),
              let k = project.tracks[index].busSends.firstIndex(where: { $0.busId == busId }) else { return }
        var p = project
        p.tracks[index].busSends[k].level = level == 1 ? nil : min(max(level, 0), 2)
        if gestureBase != nil { updateGesture(p) } else { edit("センド量") { $0 = p } }
    }

    /// プロジェクト既定の入力色空間(Rec.709 は書かない)。クリップごとの指定が優先される。
    @discardableResult
    func setDefaultInputColorSpace(_ cs: InputColorSpace) -> Bool {
        let value: InputColorSpace? = cs == .rec709 ? nil : cs
        guard !isLocked, project.colorSettings.defaultInput != value else { return false }
        return edit(Self.colorSettingsUndoName) { p in var c = p.colorSettings; c.defaultInput = value; p.colorSettings = c }
    }

    /// HDR 書き出しの転送関数(SDR は書かない)。HEVC 書き出しのときだけ効く。
    @discardableResult
    func setHdrTransfer(_ t: HdrTransferFunction) -> Bool {
        guard !isLocked, project.hdrOutput.transfer != t else { return false }
        return edit(Self.hdrUndoName) { p in var h = p.hdrOutput; h.transfer = t; p.hdrOutput = h }
    }
}
