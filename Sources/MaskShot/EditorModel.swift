import CoreGraphics
import Foundation
import MaskShotCore

/// 編集状態と Undo/Redo。変更のたびに直前の状態を UndoManager に記録する。
final class EditorModel {
    private(set) var state: EditorState
    let undoManager = UndoManager()
    /// 状態が変わったら呼ばれる
    var onChange: (() -> Void)?

    private var interactiveStart: EditorState?

    /// 非同期に届いた候補の束（撮影した画像の座標）。Undo で前の状態に戻ったときも補う
    private var candidateBatches: [[EditorLayer]] = []
    /// OCR の結果（撮影した画像の座標）。nil はまだ解析中
    private(set) var ocrLines: [OCRLine]?

    /// いまの画像の座標に直した OCR の行（トリミング後も使える）
    var currentOCRLines: [OCRLine] {
        guard let lines = ocrLines else { return [] }
        let origin = state.cropOrigin
        let bounds = state.imageBounds
        return lines.map { $0.translated(by: CGVector(dx: -origin.x, dy: -origin.y)) }
            .filter { $0.box.intersects(bounds) }
    }

    func setOCRLines(_ lines: [OCRLine]) {
        ocrLines = lines
        onChange?()
    }

    /// 自動検出の候補を加える。Undo の 1 手にはしない（取り消すと候補が消えてしまうため）
    func injectCandidates(_ batch: [EditorLayer]) {
        guard !batch.isEmpty else { return }
        candidateBatches.append(batch)
        applyMissingBatches(to: &state)
        if var start = interactiveStart {
            applyMissingBatches(to: &start)
            interactiveStart = start
        }
        onChange?()
    }

    private func applyMissingBatches(to s: inout EditorState) {
        guard s.appliedCandidateBatches < candidateBatches.count else { return }
        for batch in candidateBatches[s.appliedCandidateBatches...] {
            s.insertCandidates(batch)
        }
        s.appliedCandidateBatches = candidateBatches.count
    }

    init(image: CGImage) {
        state = EditorState(image: image)
        undoManager.levelsOfUndo = 200
    }

    /// 1 回の操作として変更する（Undo の対象）
    func perform(_ actionName: String, _ change: (inout EditorState) -> Void) {
        let old = state
        change(&state)
        guard !state.isSame(as: old) else { return }
        registerUndo(restoring: old, actionName: actionName)
        onChange?()
    }

    // ドラッグ中の移動・サイズ変更：途中は記録せず、離したときに 1 回分として記録する

    func beginInteractive() {
        interactiveStart = state
    }

    func updateInteractive(_ change: (inout EditorState) -> Void) {
        change(&state)
        onChange?()
    }

    func endInteractive(_ actionName: String) {
        guard let start = interactiveStart else { return }
        interactiveStart = nil
        if !state.isSame(as: start) {
            registerUndo(restoring: start, actionName: actionName)
        }
        onChange?()
    }

    func cancelInteractive() {
        guard let start = interactiveStart else { return }
        interactiveStart = nil
        var restored = start
        applyMissingBatches(to: &restored)
        state = restored
        onChange?()
    }

    var isInteracting: Bool { interactiveStart != nil }

    private func registerUndo(restoring old: EditorState, actionName: String) {
        undoManager.registerUndo(withTarget: self) { model in
            let current = model.state
            var restored = old
            model.applyMissingBatches(to: &restored)
            model.state = restored
            model.registerUndo(restoring: current, actionName: actionName)
            model.onChange?()
        }
        undoManager.setActionName(actionName)
    }
}
