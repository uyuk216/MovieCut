import Foundation
import MovieCutCore

/// 文字の装飾・アニメーション・スタイル(インスペクタ・メニューが呼ぶ)。計算は MovieCutCore の TextStyleEditing / TextStyleLibrary に任せ、
/// ここは Undo・選択・状態表示だけ。何も変わらない編集は Undo に載せない。
extension ProjectModel {
    private func styleTarget(_ clipId: String?) -> Clip? {
        guard !isLocked, let id = clipId ?? selectedClipId, let c = clip(id) else { return nil }
        return c
    }

    /// 装飾の 1 回の編集(メニュー・トグル・選択など)。
    @discardableResult
    func setTextStyle(_ change: @escaping (inout TextStyle) -> Void, name: String, clipId: String? = nil) -> Bool {
        guard let c = styleTarget(clipId) else { return false }
        var probe = c
        guard TextStyleEditing.update(&probe, change) else { return false }
        setClipProperty({ _ = TextStyleEditing.update(&$0, change) }, name: name, clipId: c.id)
        return true
    }

    /// 色ピッカー・ステッパーなど連続する編集(まとめて 1 回の Undo)。
    func coalescedTextStyle(_ change: @escaping (inout TextStyle) -> Void, name: String, clipId: String? = nil) {
        guard styleTarget(clipId) != nil else { return }
        coalescedClipProperty({ _ = TextStyleEditing.update(&$0, change) }, name: name, clipId: clipId)
    }

    @discardableResult
    func setTextAnim(_ kind: TextAnimKind, duration: Double? = nil, speed: Double? = nil, clipId: String? = nil) -> Bool {
        guard let c = styleTarget(clipId) else { return false }
        var probe = c
        guard TextStyleEditing.setAnim(&probe, kind: kind, duration: duration, speed: speed) else { return false }
        setClipProperty({ _ = TextStyleEditing.setAnim(&$0, kind: kind, duration: duration, speed: speed) }, name: String(format: L10n.t("文字アニメーション: %@"), L10n.t(kind.label)), clipId: c.id)
        return true
    }

    /// 1 文字ずつ動かす間隔(nil で全体が一度に)。1 回の Undo。
    @discardableResult
    func setTextAnimPerChar(_ v: Double?, clipId: String? = nil) -> Bool {
        guard let c = styleTarget(clipId) else { return false }
        var probe = c
        guard TextStyleEditing.setPerChar(&probe, v) else { return false }
        setClipProperty({ _ = TextStyleEditing.setPerChar(&$0, v) }, name: v == nil ? "1文字ずつの動きを外す" : "1文字ずつ動かす", clipId: c.id)
        return true
    }

    func coalescedTextAnimPerChar(_ v: Double, clipId: String? = nil) {
        guard styleTarget(clipId)?.textAnim?.perCharOrNil != nil else { return }
        coalescedClipProperty({ _ = TextStyleEditing.setPerChar(&$0, v) }, name: "1文字ずつの間隔の変更", clipId: clipId)
    }

    /// 縦書きの切り替え(文字クリップと字幕)。
    @discardableResult
    func setVertical(_ on: Bool, clipId: String? = nil) -> Bool {
        guard let c = styleTarget(clipId) else { return false }
        var probe = c
        guard TextStyleEditing.setVertical(&probe, on) else { return false }
        setClipProperty({ _ = TextStyleEditing.setVertical(&$0, on) }, name: on ? "縦書きにする" : "横書きに戻す", clipId: c.id)
        return true
    }

    /// メニュー「テキスト ▸ 縦書き」(なっていれば横書きへ)。
    func toggleVerticalSelected() {
        guard let c = styleTarget(nil) else { return }
        setVertical(!(c.textStyle?.verticalOrDefault ?? false), clipId: c.id)
    }

    /// メニュー「テキスト ▸ 1文字ずつ動かす」。
    func togglePerCharSelected() {
        guard let c = styleTarget(nil) else { return }
        setTextAnimPerChar(c.textAnim?.perCharOrNil == nil ? TextAnim.defaultPerChar : nil, clipId: c.id)
    }

    func coalescedTextAnimDuration(_ d: Double, clipId: String? = nil) {
        guard let c = styleTarget(clipId), let k = c.textAnim?.known, k != .none else { return }
        coalescedClipProperty({ _ = TextStyleEditing.setAnim(&$0, kind: k, duration: d) }, name: "文字アニメーションの長さの変更", clipId: clipId)
    }

    /// スクロールの速さ(ドラッグや増減でまとめて 1 回の Undo)。
    func coalescedTextAnimSpeed(_ v: Double, clipId: String? = nil) {
        guard let c = styleTarget(clipId), let k = c.textAnim?.known, k.isScroll else { return }
        coalescedClipProperty({ _ = TextStyleEditing.setAnim(&$0, kind: k, speed: v) }, name: "スクロールの速さの変更", clipId: clipId)
    }

    // MARK: 退場・ループ・単位・方向

    private func animPhaseName(_ phase: TextAnimPhase) -> String {
        switch phase {
        case .entrance: return "文字アニメーション"
        case .exit: return "退場アニメーション"
        case .loop: return "ループアニメーション"
        }
    }

    /// 付け先(入場・退場・ループ)を指定して種類を設定する。
    @discardableResult
    func setTextAnimPhase(_ phase: TextAnimPhase, kind: TextAnimKind, duration: Double? = nil, clipId: String? = nil) -> Bool {
        guard let c = styleTarget(clipId) else { return false }
        var probe = c
        guard TextStyleEditing.setAnim(&probe, phase: phase, kind: kind, duration: duration) else { return false }
        setClipProperty({ _ = TextStyleEditing.setAnim(&$0, phase: phase, kind: kind, duration: duration) }, name: "\(animPhaseName(phase)): \(kind.label)", clipId: c.id)
        return true
    }

    /// 付け先を指定して、ずらしの間隔を設定する(nil で全体が一度に)。
    @discardableResult
    func setTextAnimStagger(_ phase: TextAnimPhase, _ v: Double?, clipId: String? = nil) -> Bool {
        guard let c = styleTarget(clipId) else { return false }
        var probe = c
        guard TextStyleEditing.setPerChar(&probe, phase: phase, v) else { return false }
        setClipProperty({ _ = TextStyleEditing.setPerChar(&$0, phase: phase, v) }, name: v == nil ? "ずらしを外す" : "ずらして動かす", clipId: c.id)
        return true
    }

    func coalescedTextAnimStagger(_ phase: TextAnimPhase, _ v: Double, clipId: String? = nil) {
        guard styleTarget(clipId) != nil else { return }
        coalescedClipProperty({ _ = TextStyleEditing.setPerChar(&$0, phase: phase, v) }, name: "ずらしの間隔の変更", clipId: clipId)
    }

    /// 付け先を指定して長さ(ループでは周期)を設定する(連続編集用)。
    func coalescedTextAnimPhaseDuration(_ phase: TextAnimPhase, _ d: Double, clipId: String? = nil) {
        guard let c = styleTarget(clipId), let a = TextStyleEditing.anim(c, phase: phase), let k = a.known, k != .none else { return }
        coalescedClipProperty({ _ = TextStyleEditing.setAnim(&$0, phase: phase, kind: k, duration: d) }, name: phase == .loop ? "ループの周期の変更" : "文字アニメーションの長さの変更", clipId: clipId)
    }

    /// ずらしの単位(1文字ずつ・単語ごと・行ごと)。
    @discardableResult
    func setTextAnimUnit(_ phase: TextAnimPhase, _ u: TextAnimUnit?, clipId: String? = nil) -> Bool {
        guard let c = styleTarget(clipId) else { return false }
        var probe = c
        guard TextStyleEditing.setUnit(&probe, phase: phase, u) else { return false }
        setClipProperty({ _ = TextStyleEditing.setUnit(&$0, phase: phase, u) }, name: "ずらしの単位: \(u?.label ?? "1文字ずつ")", clipId: c.id)
        return true
    }

    /// スライドの方向。
    @discardableResult
    func setTextAnimDirection(_ phase: TextAnimPhase, _ d: String?, clipId: String? = nil) -> Bool {
        guard let c = styleTarget(clipId) else { return false }
        var probe = c
        guard TextStyleEditing.setDirection(&probe, phase: phase, d) else { return false }
        setClipProperty({ _ = TextStyleEditing.setDirection(&$0, phase: phase, d) }, name: "スライドの方向", clipId: c.id)
        return true
    }

    // MARK: スタイル

    /// 保存したスタイル(組み込み + 保存)を当てる(1 回の Undo)。
    @discardableResult
    func applyTextStyle(id: String, clipId: String? = nil) -> Bool {
        guard let c = styleTarget(clipId), c.type == .text, let s = textStyles.find(id) else { return false }
        var probe = c
        guard s.look.apply(to: &probe) else { return false }
        let look = s.look
        setClipProperty({ _ = look.apply(to: &$0) }, name: String(format: L10n.t("スタイルを適用: %@"), s.name), clipId: c.id)
        return true
    }

    /// メニュー「クリップ ▸ テキスト ▸ スタイルを適用 ▸ ○○」。
    @discardableResult
    func applyTextStyleSelected(_ id: String) -> Bool { applyTextStyle(id: id) }

    /// 「現在の見た目を保存…」。保存した id(名前が空・文字クリップでない場合は nil)。
    @discardableResult
    func saveCurrentTextStyle(named name: String, clipId: String? = nil) -> String? {
        guard let id = clipId ?? selectedClipId, let c = clip(id), c.type == .text else { return nil }
        let sid = textStyles.add(name: name, look: TextLook(of: c))
        if sid != nil {
            if textStyles.lastPersistFailed { reportTextStylePersistFailure() }
            else { statusText = "スタイルを保存しました: " + (TextStyleLibrary.sanitizedName(name) ?? name) }
        }
        return sid
    }

    @discardableResult
    func renameTextStyle(id: String, to name: String) -> Bool {
        let ok = textStyles.rename(id: id, to: name)
        if ok, textStyles.lastPersistFailed { reportTextStylePersistFailure() }
        return ok
    }

    @discardableResult
    func deleteTextStyle(id: String) -> Bool {
        let ok = textStyles.delete(id: id)
        if ok, textStyles.lastPersistFailed { reportTextStylePersistFailure() }
        return ok
    }

    /// 保存した文字スタイルを端末に書けなかったとき。画面上では変わって見えるが、アプリを閉じると消える。
    private func reportTextStylePersistFailure() {
        errorTitle = "文字スタイルを保存できませんでした"
        errorMessage = "いまの画面には反映されていますが、アプリを終了すると消えます。スタイルの内容に壊れた数値がないか確認してください。"
    }

    // MARK: 吹き出し(B-2)

    /// 吹き出しを付ける・外す(b が nil で外す)。変わらないときは何もしない。1 回の Undo。
    func setBubble(_ b: Bubble?, name: String, clipId: String? = nil) {
        guard let c = styleTarget(clipId), c.type == .text else { return }
        let new = b?.normalized
        guard new != c.bubble else { return }
        setClipProperty({ $0.bubble = new }, name: name, clipId: c.id)
    }

    /// 吹き出しの項目を 1 つ書き換える(ボタン・メニュー・トグル)。吹き出しが無いときは何もしない。
    func editBubble(_ change: (inout Bubble) -> Void, name: String, clipId: String? = nil) {
        guard let c = styleTarget(clipId), c.type == .text, let cur = c.bubble else { return }
        var nb = cur
        change(&nb)
        setBubble(nb, name: name, clipId: c.id)
    }

    /// 色ピッカー・スライダーなど連続する編集(まとめて 1 回の Undo)。
    func coalescedBubble(_ change: @escaping (inout Bubble) -> Void, name: String, clipId: String? = nil) {
        guard let c = styleTarget(clipId), c.bubble != nil else { return }
        coalescedClipProperty({ clip in
            if var b = clip.bubble { change(&b); clip.bubble = b.normalized }
        }, name: name, clipId: c.id)
    }
}

// MARK: 文字ごとの装飾スパン(装飾文字 第2弾)
extension ProjectModel {
    /// スパンの並びの 1 回の編集(追加・削除・ボタン)。何も変わらない編集は Undo に載せない。
    @discardableResult
    func editCharDecor(_ change: @escaping (inout [CharStyleSpan]) -> Void, name: String, clipId: String? = nil) -> Bool {
        guard let c = styleTarget(clipId), c.type == .text else { return false }
        var probe = c
        guard CharDecorEditing.update(&probe, change) else { return false }
        setClipProperty({ _ = CharDecorEditing.update(&$0, change) }, name: name, clipId: c.id)
        return true
    }

    /// 対象の文字列を足す(本文の並びどおりの場所へ差し込む)。足せたら true。1 回の Undo。
    @discardableResult
    func addCharDecor(base: String, clipId: String? = nil) -> Bool {
        guard let c = styleTarget(clipId), c.type == .text else { return false }
        var probe = c
        guard CharDecorEditing.add(&probe, base: base) != nil else { return false }
        setClipProperty({ _ = CharDecorEditing.add(&$0, base: base) }, name: "文字ごとの装飾を追加", clipId: c.id)
        return true
    }

    /// スライダーの途中経過(ドラッグの間は Undo に積まず、離したときの `commitGesture` で 1 回)。
    func liveCharDecor(_ change: @escaping (inout [CharStyleSpan]) -> Void, name: String, clipId: String? = nil) {
        liveClipProperty({ _ = CharDecorEditing.update(&$0, change) }, name: name, clipId: clipId)
    }

    /// 色ピッカーなど連続する編集(まとめて 1 回の Undo)。
    func coalescedCharDecor(_ change: @escaping (inout [CharStyleSpan]) -> Void, name: String, clipId: String? = nil) {
        guard let c = styleTarget(clipId), c.type == .text else { return }
        coalescedClipProperty({ _ = CharDecorEditing.update(&$0, change) }, name: name, clipId: c.id)
    }
}

// MARK: スタイルの一括適用(item 7)
extension ProjectModel {
    /// 保存したスタイルを文字クリップに一括で当てる(全体で 1 回の Undo)。
    /// 対象は、文字クリップを 2 つ以上選んでいればその選択、そうでなければ全部の文字クリップ。ロックされたレイヤーは変えない。
    /// 変わるものが無ければ何もせず 0 を返す(Undo に載せない)。
    @discardableResult
    func applyTextStyleToAll(id: String) -> Int {
        guard !isLocked, let s = textStyles.find(id) else { return 0 }
        flushCoalesced()
        let scope: Set<String>? = selectedClipIDs.count > 1 ? selectedClipIDs : nil
        let r = TextStyleBulk.apply(s.look, to: project, scope: scope)
        guard !r.changedIds.isEmpty else {
            statusText = r.lockedSkipped > 0 ? "ロックされたレイヤーの文字は変えませんでした" : "変わる文字クリップがありません"
            return 0
        }
        // 編集が断られたら(ロック中の複合クリップの中など)、適用できていないので 0 を返す
        guard edit(String(format: L10n.t("スタイルを一括適用: %@"), s.name), { $0 = r.project }) else { return 0 }
        var note = "\(r.changedIds.count) 個の文字クリップにスタイルを当てました"
        if r.lockedSkipped > 0 { note += "(ロックされた \(r.lockedSkipped) 個は変えていません)" }
        statusText = note
        return r.changedIds.count
    }
}

// MARK: カウントダウン(文字クリップ)
extension ProjectModel {
    /// カウントダウンを置く・外す(nil で外す)。変わらないときは何もしない(Undo に載せない)。1 回の Undo。
    func setCounter(_ counter: TextCounter?, name: String, clipId: String? = nil) {
        guard let c = styleTarget(clipId), c.type == .text else { return }
        var probe = c
        guard CounterEditing.set(&probe, to: counter) else { return }
        setClipProperty({ _ = CounterEditing.set(&$0, to: counter) }, name: name, clipId: c.id)
    }

    /// メニュー「テキスト ▸ カウントダウンにする」(付いていれば外す)。
    func toggleCounterSelected() {
        guard let c = styleTarget(nil), c.type == .text else { return }
        setCounter(c.counter == nil ? TextCounter() : nil, name: c.counter == nil ? "カウントダウンにする" : "カウントダウンを外す", clipId: c.id)
    }

    /// 付いているカウントダウンの項目を 1 つ書き換える(入力欄の確定)。付いていないときは何もしない。
    func editCounter(_ change: (inout TextCounter) -> Void, name: String, clipId: String? = nil) {
        guard let c = styleTarget(clipId), c.type == .text, c.counter != nil else { return }
        var probe = c
        guard CounterEditing.update(&probe, change) else { return }
        setClipProperty({ _ = CounterEditing.update(&$0, change) }, name: name, clipId: c.id)
    }

    /// ステッパーなど連続する編集(まとめて 1 回の Undo)。
    func coalescedCounter(_ change: @escaping (inout TextCounter) -> Void, name: String, clipId: String? = nil) {
        guard let c = styleTarget(clipId), c.counter != nil else { return }
        coalescedClipProperty({ _ = CounterEditing.update(&$0, change) }, name: name, clipId: c.id)
    }
}

// MARK: 他のクリップの値の表示(文字クリップ・候補 30)
extension ProjectModel {
    /// 値の表示を置く・外す(nil で外す)。変わらないときは何もしない。1 回の Undo。
    func setValueRef(_ ref: ValueRef?, name: String, clipId: String? = nil) {
        guard let c = styleTarget(clipId), c.type == .text else { return }
        var probe = c
        guard ValueRefEditing.set(&probe, to: ref) else { return }
        setClipProperty({ _ = ValueRefEditing.set(&$0, to: ref) }, name: name, clipId: c.id)
    }

    func editValueRef(_ change: (inout ValueRef) -> Void, name: String, clipId: String? = nil) {
        guard let c = styleTarget(clipId), c.type == .text, c.valueRef != nil else { return }
        var probe = c
        guard ValueRefEditing.update(&probe, change) else { return }
        setClipProperty({ _ = ValueRefEditing.update(&$0, change) }, name: name, clipId: c.id)
    }

    /// 参照先にできるクリップ(インスペクタの選び肢)。
    func valueRefCandidates(for clipId: String) -> [Clip] { ValueRefEditing.candidates(in: project, excluding: clipId) }
}
