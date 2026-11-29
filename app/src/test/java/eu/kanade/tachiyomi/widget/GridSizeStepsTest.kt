package eu.kanade.tachiyomi.widget

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Test

class GridSizeStepsTest {
    // The covers in a row at each step on a phone about 400 dp wide (numberOfRowsForValue: round(4 / column width),
    // column widths 0.75, 1, 1.25, 1.5, 1.75, 2.25, 2.75, 3.5).
    private val phone = listOf(5, 4, 3, 3, 2, 2, 1, 1)

    @Test
    fun `steps are the display options slider values`() {
        // LibraryDisplayView: slider value = (grid size + 0.5) * 2, grid size = value / 2 - 0.5.
        val sizes = (0..7).map { GridSizeSteps.toGridSize(it) }
        assertEquals(listOf(-.5f, 0f, .5f, 1f, 1.5f, 2f, 2.5f, 3f), sizes)
        sizes.forEachIndexed { step, size -> assertEquals(step, GridSizeSteps.toStep(size)) }
        assertEquals(7, GridSizeSteps.toStep(9f))
        assertEquals(0, GridSizeSteps.toStep(-4f))
    }

    @Test
    fun `a pinch snaps to the row whose covers come nearest`() {
        // Three in a row (the default grid size, 1): covers 1.5 times wider are nearest to two in a row.
        assertEquals(2, GridSizeSteps.snapSpan(3, 1.5f, phone))
        assertEquals(1, GridSizeSteps.snapSpan(3, 3f, phone))
        assertEquals(4, GridSizeSteps.snapSpan(3, .75f, phone))
        assertEquals(5, GridSizeSteps.snapSpan(3, .55f, phone))
        // A little is not enough: still three.
        assertEquals(3, GridSizeSteps.snapSpan(3, 1.1f, phone))
        assertEquals(3, GridSizeSteps.snapSpan(3, .9f, phone))
        assertEquals(3, GridSizeSteps.snapSpan(3, 1f, phone))
        // Past either end: the end.
        assertEquals(1, GridSizeSteps.snapSpan(3, 10f, phone))
        assertEquals(5, GridSizeSteps.snapSpan(3, .1f, phone))
    }

    @Test
    fun `the grid size for a row keeps the setting when it already gives it, else takes the nearest step`() {
        assertEquals(1f, GridSizeSteps.gridSizeFor(1f, 3, phone)) // step 3 already has three
        assertEquals(.5f, GridSizeSteps.gridSizeFor(.5f, 3, phone)) // and so does step 2
        assertEquals(1.5f, GridSizeSteps.gridSizeFor(1f, 2, phone)) // steps 4 and 5: 4 is nearer to 3
        assertEquals(2.5f, GridSizeSteps.gridSizeFor(1f, 1, phone)) // steps 6 and 7
        assertEquals(0f, GridSizeSteps.gridSizeFor(1f, 4, phone))
        assertEquals(-.5f, GridSizeSteps.gridSizeFor(1f, 5, phone))
        assertNull(GridSizeSteps.gridSizeFor(1f, 6, phone))
    }

    @Test
    fun `from the largest covers, three in a row is the nearest step with three`() {
        // From step 7, the steps with three in a row are 2 and 3; 3 is nearer.
        assertEquals(1f, GridSizeSteps.gridSizeFor(3f, 3, phone))
    }
}
