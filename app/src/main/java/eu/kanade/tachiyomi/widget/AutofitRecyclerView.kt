package eu.kanade.tachiyomi.widget

import android.content.Context
import android.graphics.PointF
import android.util.AttributeSet
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import androidx.core.content.edit
import androidx.core.view.WindowInsetsCompat.Type.systemBars
import androidx.core.view.doOnNextLayout
import androidx.preference.PreferenceManager
import androidx.recyclerview.widget.GridLayoutManager
import androidx.recyclerview.widget.LinearLayoutManager
import androidx.recyclerview.widget.StaggeredGridLayoutManager
import eu.kanade.tachiyomi.data.preference.PreferencesHelper
import eu.kanade.tachiyomi.ui.library.LibraryItem
import eu.kanade.tachiyomi.util.system.dpToPx
import eu.kanade.tachiyomi.util.system.pxToDp
import eu.kanade.tachiyomi.util.system.rootWindowInsetsCompat
import eu.kanade.tachiyomi.util.view.numberOfRowsForValue
import yokai.domain.ui.UiPreferences
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.pow
import kotlin.math.roundToInt

class AutofitRecyclerView @JvmOverloads constructor(context: Context, attrs: AttributeSet? = null) :
    androidx.recyclerview.widget.RecyclerView(context, attrs) {

    var manager: LayoutManager = GridLayoutManagerAccurateOffset(context, 1)

    var lastMeasuredWidth = 0
    var columnWidth = -1f
        set(value) {
            field = value
            if (width > 0) {
                setSpan(true)
            }
        }

    var spanCount = 0
        set(value) {
            field = value
            if (value > 0) {
                managerSpanCount = value
            }
        }

    val itemWidth: Int
        get() {
            return if (width == 0) {
                measuredWidth / getTempSpan()
            } else {
                width / managerSpanCount
            }
        }

    init {
        layoutManager = manager
    }

    /**
     * Pinching the grid (Bookmania): while two fingers pinch, the covers follow them; when one of them is lifted, the
     * grid snaps to the step of the grid size whose covers come nearest (GridSizeSteps.snapSpan). This gets the number
     * of covers in a row it snapped to and the rows of all the steps (stepSpans), when that differs from the grid's.
     * From the moment a second finger touches the grid, the list does not scroll and no item is pressed. Null: no
     * pinching (lists).
     */
    var onPinchEnd: ((span: Int, spans: List<Int>) -> Unit)? = null

    /** True from the moment a second finger touches the grid until the last finger is up. */
    var isPinching = false
        private set

    /** The two fingers are pinching (until one of them is lifted). */
    private var pinchFollowing = false
    private var pinchPointers = -1 to -1
    private var pinchStartDistance = 0f
    private var pinchScale = 1f
    private var pinchSpan = 0
    private var pinchTarget = 0
    private var pinchSpans = emptyList<Int>()

    /** The number of covers in a row at each step of the grid size (GridSizeSteps), at this width. */
    fun stepSpans(): List<Int> = (GridSizeSteps.MIN..GridSizeSteps.MAX).map { width.numberOfRowsForValue(it.toFloat()) }

    override fun dispatchTouchEvent(ev: MotionEvent): Boolean {
        if (onPinchEnd == null && !isPinching) return super.dispatchTouchEvent(ev)
        when (ev.actionMasked) {
            MotionEvent.ACTION_POINTER_DOWN -> if (!isPinching && ev.pointerCount == 2 && width > 0) startPinch(ev)
            MotionEvent.ACTION_MOVE -> if (pinchFollowing) followPinch(ev)
            MotionEvent.ACTION_POINTER_UP -> if (pinchFollowing) {
                val lifted = ev.getPointerId(ev.actionIndex)
                if (lifted == pinchPointers.first || lifted == pinchPointers.second) endPinch(snap = true)
            }
            MotionEvent.ACTION_CANCEL -> if (pinchFollowing) endPinch(snap = false)
        }
        if (isPinching) {
            // The rest of the gesture, until the last finger is up, belongs to the pinch.
            if (ev.actionMasked == MotionEvent.ACTION_UP || ev.actionMasked == MotionEvent.ACTION_CANCEL) {
                if (pinchFollowing) endPinch(snap = ev.actionMasked == MotionEvent.ACTION_UP)
                isPinching = false
            }
            return true
        }
        return super.dispatchTouchEvent(ev)
    }

    private fun startPinch(ev: MotionEvent) {
        isPinching = true
        // Whatever the first finger started (a scroll, a press, the long press that selects a cover) ends here, and
        // the views around the grid (pull to refresh, sheets) leave the rest of the gesture to it.
        val cancel = MotionEvent.obtain(ev).apply { action = MotionEvent.ACTION_CANCEL }
        super.dispatchTouchEvent(cancel)
        cancel.recycle()
        parent?.requestDisallowInterceptTouchEvent(true)

        pinchPointers = ev.getPointerId(0) to ev.getPointerId(1)
        val (a, b) = fingers(ev) ?: return
        pinchStartDistance = hypot(a.x - b.x, a.y - b.y).coerceAtLeast(1f)
        pivotX = (a.x + b.x) / 2
        pivotY = (a.y + b.y) / 2
        pinchSpans = stepSpans()
        pinchSpan = managerSpanCount
        pinchTarget = pinchSpan
        pinchScale = 1f
        pinchFollowing = true
    }

    private fun followPinch(ev: MotionEvent) {
        val (a, b) = fingers(ev) ?: return
        // The covers follow the fingers, a little past the smallest and the largest step at most.
        val smallest = pinchSpan / pinchSpans.max().toFloat()
        val largest = pinchSpan / pinchSpans.min().toFloat()
        pinchScale = (hypot(a.x - b.x, a.y - b.y) / pinchStartDistance).coerceIn(smallest * .85f, largest * 1.15f)
        scaleX = pinchScale
        scaleY = pinchScale
        val target = GridSizeSteps.snapSpan(pinchSpan, pinchScale, pinchSpans)
        if (target != pinchTarget) {
            // A tick each time the size it would snap to changes.
            pinchTarget = target
            performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK)
        }
    }

    private fun endPinch(snap: Boolean) {
        pinchFollowing = false
        animate().scaleX(1f).scaleY(1f).setDuration(150L).start()
        if (snap && pinchTarget != pinchSpan) onPinchEnd?.invoke(pinchTarget, pinchSpans)
    }

    /**
     * Where the two pinching fingers are on the screen: the events come in the grid's own coordinates, which the
     * grid's scale (the covers following the fingers) would otherwise take back out.
     */
    private fun fingers(ev: MotionEvent): Pair<PointF, PointF>? {
        val first = ev.findPointerIndex(pinchPointers.first)
        val second = ev.findPointerIndex(pinchPointers.second)
        if (first < 0 || second < 0) return null
        val onScreen = MotionEvent.obtain(ev).apply { transform(matrix) }
        val points = PointF(onScreen.getX(first), onScreen.getY(first)) to PointF(onScreen.getX(second), onScreen.getY(second))
        onScreen.recycle()
        return points
    }

    var managerSpanCount: Int
        get() {
            return (manager as? GridLayoutManager)?.spanCount ?: (manager as StaggeredGridLayoutManager).spanCount
        }
        set(value) {
            (manager as? GridLayoutManager)?.spanCount = value
            (manager as? StaggeredGridLayoutManager)?.spanCount = value
        }

    private fun getTempSpan(): Int {
        if (columnWidth > 0) {
            val dpWidth = (measuredWidth.toFloat().pxToDp / 100f).roundToInt()
            return max(1, (dpWidth / columnWidth).roundToInt())
        }
        return 3
    }

    override fun onMeasure(widthSpec: Int, heightSpec: Int) {
        super.onMeasure(widthSpec, heightSpec)
        setSpan()
        if (width == 0) {
            spanCount = getTempSpan()
        }
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        super.onLayout(changed, l, t, r, b)
        setSpan()
        lastMeasuredWidth = width
    }

    fun useStaggered(preferences: PreferencesHelper, uiPreferences: UiPreferences) {
        useStaggered(
            preferences.useStaggeredGrid().get() &&
                !uiPreferences.uniformGrid().get() &&
                preferences.libraryLayout().get() != LibraryItem.LAYOUT_LIST,
        )
    }

    private fun useStaggered(use: Boolean) {
        if (use && manager !is StaggeredGridLayoutManagerAccurateOffset) {
            manager = StaggeredGridLayoutManagerAccurateOffset(
                context,
                null,
                1,
                StaggeredGridLayoutManager.VERTICAL,
            )
            setNewManager()
        } else if (!use && manager !is GridLayoutManagerAccurateOffset) {
            manager = GridLayoutManagerAccurateOffset(context, 1)
            setNewManager()
        }
    }

    private fun setNewManager() {
        val firstPos = findFirstVisibleItemPosition().takeIf { it != NO_POSITION }
        layoutManager = manager
        if (firstPos != null) {
            val insetsTop = rootWindowInsetsCompat?.getInsets(systemBars())?.top ?: 0
            doOnNextLayout {
                scrollToPositionWithOffset(firstPos, -paddingTop + 56.dpToPx + insetsTop)
            }
        }
    }

    fun scrollToPositionWithOffset(position: Int, offset: Int) {
        layoutManager ?: return
        return (layoutManager as? LinearLayoutManager)?.scrollToPositionWithOffset(position, offset)
            ?: (layoutManager as StaggeredGridLayoutManagerAccurateOffset).scrollToPositionWithOffset(position, offset)
    }

    fun findFirstVisibleItemPosition(): Int {
        layoutManager ?: return 0
        return (layoutManager as? LinearLayoutManager)?.findFirstVisibleItemPosition()
            ?: (layoutManager as StaggeredGridLayoutManagerAccurateOffset).findFirstVisibleItemPosition()
    }

    fun findFirstCompletelyVisibleItemPosition(): Int {
        layoutManager ?: return 0
        return (layoutManager as? LinearLayoutManager)?.findFirstCompletelyVisibleItemPosition()
            ?: (layoutManager as StaggeredGridLayoutManagerAccurateOffset).findFirstCompletelyVisibleItemPosition()
    }

    fun setGridSize(preferences: PreferencesHelper) {
        // Migrate to float for grid size
        if (!preferences.gridSize().isSet()) {
            val prefs = PreferenceManager.getDefaultSharedPreferences(context)
            val oldGridSize = prefs.getInt("grid_size", -1)
            if (oldGridSize != -1) {
                preferences.gridSize().set(
                    when (oldGridSize) {
                        4 -> 3f
                        3 -> 1.5f
                        2 -> 1f
                        1 -> 0f
                        0 -> -.5f
                        else -> .5f
                    },
                )
                prefs.edit {
                    remove("grid_size")
                }
            }
        }

        val size = 1.5f.pow(preferences.gridSize().get())
        val trueSize = MULTIPLE * ((size * 100 / MULTIPLE).roundToInt()) / 100f
        columnWidth = trueSize
    }

    private fun setSpan(force: Boolean = false) {
        if ((
            spanCount == 0 || force ||
                // Add 100dp check to make sure we dont update span for sidenav changes
                (width != lastMeasuredWidth && abs(width - lastMeasuredWidth) > 100.dpToPx)
            ) &&
            columnWidth > 0
        ) {
            val dpWidth = (width.pxToDp / 100f).roundToInt()
            val count = max(1, (dpWidth / columnWidth).roundToInt())
            spanCount = count
        }
    }

    companion object {
        private const val MULTIPLE_PERCENT = 0.25f
        const val MULTIPLE = MULTIPLE_PERCENT * 100
    }
}
