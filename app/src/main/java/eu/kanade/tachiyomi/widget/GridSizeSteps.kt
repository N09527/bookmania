package eu.kanade.tachiyomi.widget

import kotlin.math.abs
import kotlin.math.ln
import kotlin.math.roundToInt

/**
 * The steps of the grid size setting (PreferencesHelper.gridSize, "grid_size_float"), as the library's display
 * options slider has them: slider values 0..7, a grid size of value / 2 - 0.5 (AutofitRecyclerView: columns
 * 1.5 ^ grid size wide). A pinch of a grid snaps to one of them (Bookmania).
 */
object GridSizeSteps {
    const val MIN = 0
    const val MAX = 7

    fun toStep(gridSize: Float): Int = ((gridSize + .5f) * 2f).roundToInt().coerceIn(MIN, MAX)

    fun toGridSize(step: Int): Float = step.coerceIn(MIN, MAX) / 2f - .5f

    /**
     * Where a pinch snaps: the number of covers in a row, among [spans] (the row of each step), whose covers come
     * nearest to the covers of a row of [span] made [scale] times wider (compared as ratios). Ties keep [span].
     */
    fun snapSpan(span: Int, scale: Float, spans: List<Int>): Int {
        val wanted = ln(span / scale)
        return spans.distinct().minWith(
            compareBy<Int> { abs(ln(it.toFloat()) - wanted) }.thenBy { if (it == span) 0 else 1 },
        )
    }

    /**
     * The grid size that gives [span] covers in a row: [gridSize] itself when its step does, otherwise the step that
     * does nearest to it. Null when no step does.
     */
    fun gridSizeFor(gridSize: Float, span: Int, spans: List<Int>): Float? {
        val current = toStep(gridSize)
        if (spans.getOrNull(current) == span) return gridSize
        return spans.indices.filter { spans[it] == span }.minByOrNull { abs(it - current) }?.let { toGridSize(it) }
    }
}
