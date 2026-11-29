"""Pinches the library grid on the Android emulator with raw multi-touch events and checks where it snaps.

Two fingers (multi-touch protocol B on the emulator's touch screen) spread or close around a point; the script
takes a screenshot while the fingers are still down (the covers follow them), lifts them, and reads the grid size
setting ("grid_size_float") and the covers in the first row.

Usage: ADB=<adb> OUT=<dir> python3 -I pinch_android.py <case>...
Cases: reset (default grid size, App restarted on the library), spread (fingers 1.75 times apart), close (0.52 times), vertical (fingers apart up and down, the lower finger first: pull to
refresh must stay out of it); browse-spread, browse-close: the same in a source's grid, already open.
Needs the stage 3 helpers (docs/ebook-reader/tools/stage3/drive.py) and a 1080 x 1920 emulator.
"""
import os
import re
import sys
import time

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'ebook-reader', 'tools', 'stage3'))
import drive as d  # noqa: E402

DEV = '/dev/input/event1'  # the emulator's touch screen ("qwerty2"), multi-touch protocol B, axes 0..32767
W, H = 1080, 1920


def ev(type_, code, value):
    return f'sendevent {DEV} {type_} {code} {value}'


def finger(slot, x, y, tracking=None):
    cmds = [ev(3, 47, slot)]
    if tracking is not None:
        cmds += [ev(3, 57, tracking), ev(3, 48, 5), ev(3, 58, 512)]
    return cmds + [ev(3, 53, round(x * 32767 / W)), ev(3, 54, round(y * 32767 / H))]


def sync():
    return [ev(0, 0, 0)]


def run(cmds):
    d.shell('; '.join(cmds), timeout=300)


def pinch(a0, a1, b0, b1, steps=10, shot=None):
    """Finger A moves a0 -> a1 and finger B b0 -> b1 (points), A touching first; a screenshot halfway, fingers down."""
    # Both fingers in one frame: sendevent is slow on the emulator, and a first finger alone for half a second
    # would be a long press.
    run(finger(0, *a0, tracking=101) + finger(1, *b0, tracking=102) + sync())
    half = steps // 2

    def moves(r):
        cmds = []
        for i in r:
            t = i / steps
            cmds += finger(0, a0[0] + (a1[0] - a0[0]) * t, a0[1] + (a1[1] - a0[1]) * t)
            cmds += finger(1, b0[0] + (b1[0] - b0[0]) * t, b0[1] + (b1[1] - b0[1]) * t)
            cmds += sync()
        return cmds

    run(moves(range(1, half + 1)))
    if shot:
        time.sleep(1.5)
        d.shot(shot)
    run(moves(range(half + 1, steps + 1)))
    run([ev(3, 47, 1), ev(3, 57, -1)] + sync() + [ev(3, 47, 0), ev(3, 57, -1)] + sync())


def grid_size():
    m = re.search(r'name="grid_size_float" value="([^"]+)"', d.prefs())
    return float(m.group(1)) if m else None


def first_row():
    """Bounds of the covers in the topmost row: the library's cards, or a source's grid items (Compose views,
    direct children of the grid, about as wide as tall or taller)."""
    ns = d.nodes()
    items = [n for n in ns if n['res'].endswith(':id/card')]
    if not items:
        grid = next((n for n in ns if n['res'].endswith(':id/catalogue_recycler')), None)
        if grid:
            gx1, gy1, gx2, gy2 = grid['b']
            items = [n for n in ns if n['cls'] == 'android.view.View' and n is not grid
                     and gx1 <= n['b'][0] and n['b'][2] <= gx2 and gy1 <= n['b'][1]
                     and 200 < n['b'][2] - n['b'][0] < gx2 - gx1 - 20 and n['b'][3] - n['b'][1] > n['b'][2] - n['b'][0]]
    if not items:
        return []
    top = min(n['b'][1] for n in items)
    return sorted({n['b'] for n in items if abs(n['b'][1] - top) < 20})


def restart_in_library(grid=None):
    """Stops the App, sets the grid size setting (None: removes it, the default 1), starts it on the library."""
    d.shell(f'am force-stop {d.PKG}')
    time.sleep(1)
    xml = d.prefs()
    xml = re.sub(r'\s*<float name="grid_size_float" value="[^"]*" />', '', xml)
    if grid is not None:
        xml = xml.replace('</map>', f'    <float name="grid_size_float" value="{grid}" />\n</map>')
    tmp = os.path.join(d.OUT, 'prefs.xml')
    with open(tmp, 'w', encoding='utf-8') as f:
        f.write(xml)
    d.adb('push', tmp, '/data/local/tmp/p.xml')
    d.shell(f'run-as {d.PKG} cp /data/local/tmp/p.xml shared_prefs/{d.PKG}_preferences.xml')
    d.shell(f'am start -n {d.PKG}/eu.kanade.tachiyomi.ui.main.MainActivity')
    tab = wait_nodes(lambda ns: next((n for n in ns if n['text'] == '書櫃' and 'navigation_bar_item' in n['res']), None))
    d.tap(tab['x'], tab['y'], wait=3)
    # The library's tab selected (its label large), and its covers shown.
    wait_nodes(lambda ns: any(n['text'] == '書櫃' and n['res'].endswith('navigation_bar_item_large_label_view') for n in ns)
               and [n for n in ns if n['res'].endswith(':id/card')])
    time.sleep(3)


def wait_nodes(found, timeout=240):
    """Polls the screen until found(nodes) is truthy, and returns it."""
    end = time.time() + timeout
    while time.time() < end:
        hit = found(d.nodes())
        if hit:
            return hit
        time.sleep(3)
    raise RuntimeError('timed out waiting for the screen')


def browse_columns():
    """Covers in a row of a source's grid (Compose items with 6 dp margins each side, no padding), from a width."""
    ns = d.nodes()
    covers = sorted({n['b'] for n in ns if n['cls'] == 'android.view.View' and n['b'][1] > 550
                     and 150 < n['b'][2] - n['b'][0] < W - 20 and n['b'][3] - n['b'][1] > n['b'][2] - n['b'][0]})
    return round(W / (covers[0][2] - covers[0][0] + 2 * 6 * 2.625)) if covers else 0


def columns(row):
    """Covers in a row, from a cover's width: the grid's width (1080 px less 5 dp padding each side) over a cover and
    its 8 dp margins each side (manga_grid_item). The first row alone undercounts when the library is short."""
    if not row:
        return 0
    width = row[0][2] - row[0][0]
    return round((W - 2 * 5 * 2.625) / (width + 2 * 8 * 2.625))


def report(name):
    time.sleep(8)  # the emulator runs without acceleration: the grid takes a few seconds to lay out again
    d.shot(name)
    row = first_row()
    print(f'{name}: grid_size_float={grid_size()} first row: {len(row)} covers {row}, {columns(row)} in a row', flush=True)
    return row


SPANS = [5, 4, 3, 3, 2, 2, 1, 1]  # covers in a row at each step on this 411 dp wide screen (numberOfRowsForValue)


def snap_span(span, scale):
    """GridSizeSteps.snapSpan."""
    import math
    wanted = math.log(span / scale)
    return min(sorted(set(SPANS), reverse=True), key=lambda c: (abs(math.log(c) - wanted), c != span))


def ensure_library():
    ns = d.nodes()
    if any(n['res'].endswith(':id/card') for n in ns):
        return
    if d.find('Wait', ns, exact=True):  # an "isn't responding" dialog
        n = d.find('Wait', ns, exact=True)
        d.tap(n['x'], n['y'], wait=5)
    tab = wait_nodes(lambda ns: next((n for n in ns if n['text'] == '書櫃' and 'navigation_bar_item' in n['res']), None))
    d.tap(tab['x'], tab['y'], wait=3)
    wait_nodes(lambda ns: [n for n in ns if n['res'].endswith(':id/card')])
    time.sleep(3)


CASES = {
    # name: finger A from, to; finger B from, to; the finger distance's ratio
    'spread': (((300, 1100), (120, 1100), (780, 1100), (960, 1100)), 840 / 480),
    'close': (((100, 1100), (310, 1100), (980, 1100), (770, 1100)), 460 / 880),
    'vertical': (((540, 1240), (540, 1500), (540, 760), (540, 640)), 860 / 480),
}


def main():
    results = []
    for case in sys.argv[1:]:
        if case == 'reset':
            restart_in_library()
            continue
        if case.startswith('browse-'):
            # A source's grid, already open (Browse > Local source).
            (a0, a1, b0, b1), ratio = CASES[case.removeprefix('browse-')]
            before = browse_columns()
            d.shot(f'{case}-before')
            pinch(a0, a1, b0, b1, shot=f'{case}-during')
            time.sleep(8)
            d.shot(f'{case}-after')
            after = browse_columns()
            expected = snap_span(before, ratio)
            ok = after == expected
            results.append(ok)
            print(f'{case}: {before} -> {after} in a row (grid_size_float {grid_size()}), expected {expected}: {"PASS" if ok else "FAIL"}', flush=True)
            continue
        ensure_library()
        (a0, a1, b0, b1), ratio = CASES[case]
        before = columns(report(f'{case}-before'))
        expected = snap_span(before, ratio)
        pinch(a0, a1, b0, b1, shot=f'{case}-during')
        after = columns(report(f'{case}-after'))
        ok = after == expected
        results.append(ok)
        print(f'{case}: {before} -> {after} in a row, expected {expected} (fingers x{ratio:.2f}): {"PASS" if ok else "FAIL"}', flush=True)
        if case == 'vertical':
            print('update notification:', 'library_update' in d.shell('dumpsys notification --noredact').lower(), flush=True)
    print('all passed' if results and all(results) else 'NOT all passed', flush=True)


if __name__ == '__main__':
    main()
