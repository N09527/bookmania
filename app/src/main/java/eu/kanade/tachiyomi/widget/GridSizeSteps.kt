package eu.kanade.tachiyomi.widget

import kotlin.math.roundToInt

/**
 * The steps of the grid size setting (PreferencesHelper.gridSize, "grid_size_float"), as the library's display
 * options slider has them: slider values 0..7, a grid size of value / 2 - 0.5, so each step makes the covers about
 * 1.22 times wider (AutofitRecyclerView: 1.5 ^ grid size). Pinching a grid moves a step at a time (Bookmania).
 */
object GridSizeSteps {
    const val MIN = 0
    const val MAX = 7

    /** Pinch ratio for one step: spreading the fingers this much more (or less) takes the next step. */
    const val PINCH_RATIO = 1.25f

    fun toStep(gridSize: Float): Int = ((gridSize + .5f) * 2f).roundToInt().coerceIn(MIN, MAX)

    fun toGridSize(step: Int): Float = step.coerceIn(MIN, MAX) / 2f - .5f

    /**
     * The grid size one step away from [gridSize]: [direction] +1 for larger covers (fewer in a row), -1 for smaller.
     * Null at either end.
     */
    fun next(gridSize: Float, direction: Int): Float? {
        val current = toStep(gridSize)
        val target = (current + direction).coerceIn(MIN, MAX)
        return if (target == current) null else toGridSize(target)
    }
}
