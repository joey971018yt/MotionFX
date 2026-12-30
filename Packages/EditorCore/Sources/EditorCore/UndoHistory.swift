import Foundation

/// 支援高頻連續手勢合併（Transaction Coalescing）的 Undo / Redo 歷史管理器。
public final class EditorUndoManager {
    public struct HistoryEntry: Sendable, Equatable {
        public let label: String
        public let project: Project
    }

    public let maxHistoryCount: Int
    private var undoStack: [HistoryEntry] = []
    private var redoStack: [HistoryEntry] = []

    private var pendingLabel: String?
    private var pendingBaseProject: Project?

    public init(maxHistoryCount: Int = 150) {
        self.maxHistoryCount = max(1, maxHistoryCount)
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }
    public var undoCount: Int { undoStack.count }
    public var redoCount: Int { redoStack.count }

    /// 開始連續手勢交易（例如拖曳滑桿或拉動曲線手把）。
    public func beginTransaction(label: String, currentProject: Project) {
        if pendingBaseProject == nil {
            pendingLabel = label
            pendingBaseProject = currentProject
        }
    }

    /// 結束連續手勢交易，若專案狀態確實變更則合併寫入單一 Undo 紀錄。
    public func commitTransaction(currentProject: Project) {
        guard let base = pendingBaseProject, let label = pendingLabel else { return }
        pendingBaseProject = nil
        pendingLabel = nil
        guard base != currentProject else { return }
        pushUndoSnapshot(label: label, beforeState: base)
    }

    public func cancelTransaction() {
        pendingBaseProject = nil
        pendingLabel = nil
    }

    /// 單次結構性編輯紀錄。
    public func record(label: String, beforeState: Project) {
        if pendingBaseProject != nil { return }
        pushUndoSnapshot(label: label, beforeState: beforeState)
    }

    public func undo(currentProject: Project) -> Project? {
        cancelTransaction()
        guard let entry = undoStack.popLast() else { return nil }
        redoStack.append(HistoryEntry(label: entry.label, project: currentProject))
        return entry.project
    }

    public func redo(currentProject: Project) -> Project? {
        cancelTransaction()
        guard let entry = redoStack.popLast() else { return nil }
        undoStack.append(HistoryEntry(label: entry.label, project: currentProject))
        return entry.project
    }

    public func clear() {
        cancelTransaction()
        undoStack.removeAll()
        redoStack.removeAll()
    }

    private func pushUndoSnapshot(label: String, beforeState: Project) {
        undoStack.append(HistoryEntry(label: label, project: beforeState))
        if undoStack.count > maxHistoryCount {
            undoStack.removeFirst(undoStack.count - maxHistoryCount)
        }
        redoStack.removeAll()
    }
}

/// 封裝常見時間軸編輯操作並自動管理 Undo/Redo。
public final class EditorDocument {
    public private(set) var project: Project
    public let undoManager: EditorUndoManager

    public init(project: Project, maxHistoryCount: Int = 150) {
        self.project = project
        self.undoManager = EditorUndoManager(maxHistoryCount: maxHistoryCount)
    }

    @discardableResult
    public func mutate(label: String, _ transform: (inout Project) -> Void) -> Bool {
        let before = project
        var next = project
        transform(&next)
        guard next != before else { return false }
        undoManager.record(label: label, beforeState: before)
        next.updatedAt = Date()
        project = next
        return true
    }

    // Navigation is editor state, not an undoable content edit.
    public func activateComposition(_ id: UUID) {
        guard project.compositions.contains(where: { $0.id == id }) else { return }
        project.activeCompositionID = id
    }

    public func beginContinuousEdit(label: String) {
        undoManager.beginTransaction(label: label, currentProject: project)
    }

    public func applyContinuousEdit(_ transform: (inout Project) -> Void) {
        var next = project
        transform(&next)
        project = next
    }

    public func commitContinuousEdit() {
        project.updatedAt = Date()
        undoManager.commitTransaction(currentProject: project)
    }

    @discardableResult
    public func undo() -> Bool {
        guard let restored = undoManager.undo(currentProject: project) else { return false }
        project = restored
        return true
    }

    @discardableResult
    public func redo() -> Bool {
        guard let restored = undoManager.redo(currentProject: project) else { return false }
        project = restored
        return true
    }

    public func addLayer(_ layer: Layer, toComposition compositionID: UUID? = nil) {
        mutate(label: "新增圖層") { proj in
            let targetID = compositionID ?? proj.activeCompositionID
            guard let idx = proj.compositions.firstIndex(where: { $0.id == targetID }) else { return }
            proj.compositions[idx].layers.insert(layer, at: 0)
        }
    }

    public func removeLayer(id layerID: UUID, fromComposition compositionID: UUID? = nil) {
        mutate(label: "刪除圖層") { proj in
            let targetID = compositionID ?? proj.activeCompositionID
            guard let idx = proj.compositions.firstIndex(where: { $0.id == targetID }) else { return }
            proj.compositions[idx].layers.removeAll { $0.id == layerID }
            for i in proj.compositions[idx].layers.indices {
                if proj.compositions[idx].layers[i].parentID == layerID {
                    proj.compositions[idx].layers[i].parentID = nil
                }
            }
        }
    }

    /// 於指定時間分割圖層，回傳新產生的後半段圖層 ID。
    @discardableResult
    public func splitLayer(id layerID: UUID, at splitTime: RationalTime, inComposition compositionID: UUID? = nil) -> UUID? {
        var createdID: UUID?
        mutate(label: "分割圖層") { proj in
            let targetID = compositionID ?? proj.activeCompositionID
            guard let cIdx = proj.compositions.firstIndex(where: { $0.id == targetID }),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                return
            }
            let original = proj.compositions[cIdx].layers[lIdx]
            guard splitTime > original.inPoint && splitTime < original.outPoint else {
                return
            }
            var firstHalf = original
            firstHalf.outPoint = splitTime

            let newID = UUID()
            let secondHalf = Layer(
                id: newID,
                name: "\(original.name) (2)",
                type: original.type,
                parentID: original.parentID,
                inPoint: splitTime,
                outPoint: original.outPoint,
                startTime: original.startTime,
                stretch: original.stretch,
                blendMode: original.blendMode,
                isEnabled: original.isEnabled,
                isLocked: original.isLocked,
                isSolo: original.isSolo,
                isMotionBlurEnabled: original.isMotionBlurEnabled,
                transform: original.transform,
                timeRemap: original.timeRemap,
                frameInterpolation: original.frameInterpolation,
                masks: original.masks,
                effects: original.effects,
                payload: original.payload,
                textStyle: original.textStyle,
                isReversed: original.isReversed
            )
            proj.compositions[cIdx].layers[lIdx] = firstHalf
            proj.compositions[cIdx].layers.insert(secondHalf, at: lIdx + 1)
            createdID = newID
        }
        return createdID
    }

    public func trimLayer(
        id layerID: UUID,
        inPoint: RationalTime,
        outPoint: RationalTime,
        inComposition compositionID: UUID? = nil
    ) {
        guard outPoint > inPoint else { return }
        mutate(label: "裁切圖層") { proj in
            let targetID = compositionID ?? proj.activeCompositionID
            guard let cIdx = proj.compositions.firstIndex(where: { $0.id == targetID }),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                return
            }
            proj.compositions[cIdx].layers[lIdx].inPoint = inPoint
            proj.compositions[cIdx].layers[lIdx].outPoint = outPoint
        }
    }

    public func reorderLayer(
        fromIndex: Int,
        toIndex: Int,
        inComposition compositionID: UUID? = nil
    ) {
        mutate(label: "重排圖層") { proj in
            let targetID = compositionID ?? proj.activeCompositionID
            guard let cIdx = proj.compositions.firstIndex(where: { $0.id == targetID }) else { return }
            let count = proj.compositions[cIdx].layers.count
            guard fromIndex >= 0, fromIndex < count, toIndex >= 0, toIndex < count, fromIndex != toIndex else {
                return
            }
            let item = proj.compositions[cIdx].layers.remove(at: fromIndex)
            proj.compositions[cIdx].layers.insert(item, at: toIndex)
        }
    }
}
