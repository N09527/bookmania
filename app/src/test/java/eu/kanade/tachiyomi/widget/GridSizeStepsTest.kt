package eu.kanade.tachiyomi.widget

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Test

class GridSizeStepsTest {
    @Test
    fun `steps are the display options slider values`() {
        // LibraryDisplayView: slider value = (grid size + 0.5) * 2, grid size = value / 2 - 0.5.
        val sizes = (0..7).map { GridSizeSteps.toGridSize(it) }
        assertEquals(listOf(-.5f, 0f, .5f, 1f, 1.5f, 2f, 2.5f, 3f), sizes)
        sizes.forEachIndexed { step, size -> assertEquals(step, GridSizeSteps.toStep(size)) }
    }

    @Test
    fun `spreading takes the next larger size, pinching the next smaller`() {
        // The default grid size is 1 (PreferencesHelper.gridSize).
        assertEquals(1.5f, GridSizeSteps.next(1f, 1))
        assertEquals(.5f, GridSizeSteps.next(1f, -1))
    }

    @Test
    fun `nothing past either end`() {
        assertNull(GridSizeSteps.next(3f, 1))
        assertNull(GridSizeSteps.next(-.5f, -1))
        assertEquals(2.5f, GridSizeSteps.next(3f, -1))
        assertEquals(0f, GridSizeSteps.next(-.5f, 1))
    }

    @Test
    fun `a size between steps, or out of range, snaps to the nearest step first`() {
        // The old integer setting migrated to these values (AutofitRecyclerView.setGridSize); all are steps.
        listOf(3f, 1.5f, 1f, 0f, -.5f, .5f).forEach { assertEquals(it, GridSizeSteps.toGridSize(GridSizeSteps.toStep(it))) }
        assertEquals(2f, GridSizeSteps.next(1.3f, 1)) // 1.3 is nearest to 1.5
        assertEquals(3f, GridSizeSteps.toGridSize(GridSizeSteps.toStep(9f)))
        assertEquals(2.5f, GridSizeSteps.next(9f, -1))
        assertNull(GridSizeSteps.next(-4f, -1))
    }
}
