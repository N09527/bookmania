import Foundation
import Testing
@testable import BookmaniaCore

@Suite struct GridSizeTests {
    @Test func stepsAreAndroidsSliderValues() {
        let sizes = GridSize.steps.map { GridSize.gridSize(step: $0) }
        #expect(sizes == [-0.5, 0, 0.5, 1, 1.5, 2, 2.5, 3])
        for (step, size) in sizes.enumerated() { #expect(GridSize.step(size) == step) }
        #expect(GridSize.step(9) == 7)
        #expect(GridSize.step(-4) == 0)
    }

    /// The covers in a row as Android's numberOfRowsForValue gives them (column widths 0.75, 1, 1.25, 1.5, 1.75, 2.25,
    /// 2.75 and 3.5 hundred).
    @Test func columnsAreAndroids() {
        #expect(GridSize.stepColumns(width: 393) == [5, 4, 3, 3, 2, 2, 1, 1]) // a phone: 4 hundred
        #expect(GridSize.stepColumns(width: 440) == [5, 4, 3, 3, 2, 2, 1, 1])
        #expect(GridSize.stepColumns(width: 820) == [11, 8, 6, 5, 5, 4, 3, 2]) // an iPad: 8 hundred
        #expect(GridSize.stepColumns(width: 1180) == [16, 12, 10, 8, 7, 5, 4, 3]) // 12 hundred (11.8 rounds up)
        #expect(GridSize.columns(GridSize.defaultValue, width: 393) == 3)
        #expect(GridSize.columns(1, width: 0) == 1)
        #expect(GridSize.columns(1, width: 120) == 1)
    }

    @Test func aPinchSnapsToTheNearestRow() {
        let phone = GridSize.stepColumns(width: 393)
        #expect(GridSize.snapColumns(3, scale: 1.5, candidates: phone) == 2)
        #expect(GridSize.snapColumns(3, scale: 3, candidates: phone) == 1)
        #expect(GridSize.snapColumns(3, scale: 0.75, candidates: phone) == 4)
        #expect(GridSize.snapColumns(3, scale: 0.55, candidates: phone) == 5)
        #expect(GridSize.snapColumns(3, scale: 1.1, candidates: phone) == 3)
        #expect(GridSize.snapColumns(3, scale: 0.9, candidates: phone) == 3)
        #expect(GridSize.snapColumns(3, scale: 1, candidates: phone) == 3)
        #expect(GridSize.snapColumns(3, scale: 10, candidates: phone) == 1)
        #expect(GridSize.snapColumns(3, scale: 0.1, candidates: phone) == 5)
    }

    @Test func theGridSizeForARowKeepsTheSettingOrTakesTheNearestStep() {
        let phone = GridSize.stepColumns(width: 393)
        #expect(GridSize.gridSize(for: 3, current: 1, stepColumns: phone) == 1)
        #expect(GridSize.gridSize(for: 3, current: 0.5, stepColumns: phone) == 0.5)
        #expect(GridSize.gridSize(for: 2, current: 1, stepColumns: phone) == 1.5)
        #expect(GridSize.gridSize(for: 1, current: 1, stepColumns: phone) == 2.5)
        #expect(GridSize.gridSize(for: 4, current: 1, stepColumns: phone) == 0)
        #expect(GridSize.gridSize(for: 5, current: 1, stepColumns: phone) == -0.5)
        #expect(GridSize.gridSize(for: 3, current: 3, stepColumns: phone) == 1)
        #expect(GridSize.gridSize(for: 6, current: 1, stepColumns: phone) == nil)
    }

    @Test func theSettingIsStoredUnderAndroidsKey() {
        let store = MemoryPreferenceStore()
        let prefs = LibraryPreferences(store)
        #expect(prefs.gridSize == 1)
        prefs.gridSize = 1.5
        #expect(store.string("grid_size_float") == "1.5")
        #expect(prefs.gridSize == 1.5)
        store.set("grid_size_float", "9")
        #expect(prefs.gridSize == 3)
        store.set("grid_size_float", "x")
        #expect(prefs.gridSize == 1)
        // Not in the backups and the sync: Android keeps it as a float, which they do not carry.
        #expect(BackupMapper.preferenceType("grid_size_float") == nil)
    }
}
