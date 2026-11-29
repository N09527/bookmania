import Foundation

/// The grid size of the library's and the sources' cover grids (Bookmania), as on Android: the setting
/// ("grid_size_float", PreferencesHelper.gridSize; the display options slider, steps 0...7 for -0.5...3), the
/// covers in a row it gives (numberOfRowsForValue: columns 1.5 ^ grid size hundreds of points wide, rounded to a
/// quarter, on the width in hundreds of points), and where a pinch of a grid snaps (GridSizeSteps).
public enum GridSize {
    public static let key = "grid_size_float"
    public static let defaultValue: Float = 1
    public static let steps = 0 ... 7

    public static func step(_ gridSize: Float) -> Int {
        min(max(Int(((gridSize + 0.5) * 2).rounded()), steps.lowerBound), steps.upperBound)
    }

    public static func gridSize(step: Int) -> Float {
        Float(min(max(step, steps.lowerBound), steps.upperBound)) / 2 - 0.5
    }

    /// Covers in a row at `gridSize` on a grid `width` points wide (Android: dp).
    public static func columns(_ gridSize: Float, width: Double) -> Int {
        // Android: 1.5f.pow(value) (a Double power made a Float), MULTIPLE * (size * 100 / MULTIPLE).roundToInt() / 100f.
        let size = Float(pow(1.5, Double(gridSize)))
        let trueSize = 25 * Float(Int((size * 100 / 25).rounded())) / 100
        let hundreds = Int((Float(Int(max(width, 0))) / 100).rounded())
        return max(1, Int((Float(hundreds) / trueSize).rounded()))
    }

    /// Covers in a row at each step, on a grid `width` points wide.
    public static func stepColumns(width: Double) -> [Int] {
        steps.map { columns(gridSize(step: $0), width: width) }
    }

    /// Where a pinch snaps: the covers in a row, among `candidates` (those of the steps), whose covers come nearest to
    /// the covers of a row of `columns` made `scale` times wider (compared as ratios). Ties keep `columns`.
    public static func snapColumns(_ columns: Int, scale: Double, candidates: [Int]) -> Int {
        let wanted = log(Double(columns) / scale)
        var best = columns
        var bestDistance = Double.infinity
        for candidate in Set(candidates).sorted(by: >) {
            let distance = abs(log(Double(candidate)) - wanted)
            if distance < bestDistance || (distance == bestDistance && candidate == columns) {
                best = candidate
                bestDistance = distance
            }
        }
        return best
    }

    /// The grid size that gives `columns` covers in a row: `current` itself when its step does, otherwise the step that
    /// does nearest to it. Nil when no step does.
    public static func gridSize(for columns: Int, current: Float, stepColumns: [Int]) -> Float? {
        let step = step(current)
        if stepColumns.indices.contains(step), stepColumns[step] == columns { return current }
        let matching = stepColumns.indices.filter { stepColumns[$0] == columns }
        guard let nearest = matching.min(by: { abs($0 - step) < abs($1 - step) }) else { return nil }
        return gridSize(step: nearest)
    }
}
