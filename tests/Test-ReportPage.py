# Works a report page in a headless browser the way a reader does, and prints what it finds:
# every tab of the Machine section (with a picture of each), a table sorted both ways, grouped
# and filtered, a column of sizes sorted, the event list in each order and filtered, a tooltip.
# Then David's rule for every HTML report: the page is 90% of the window wide at every width,
# it opens light, the button at the top right switches to dark and back, the browser keeps
# the choice, and a printed page is light ("width and theme: 0 problems").
#   ~/.venvs/playwright/bin/python -I tests/Test-ReportPage.py <page.html> <out-prefix> [light|dark] [width]
# Both paths absolute. "dark" works the page after a click on its Dark mode button. The last
# line, "errors: []", is the page's script errors. Made for the
# sample that Test-Report.ps1 -OutFile writes (the filter word is one of its publishers); a real
# report works too.
import sys
from playwright.sync_api import sync_playwright
page_file, out = sys.argv[1], sys.argv[2]
scheme = sys.argv[3] if len(sys.argv) > 3 else 'light'
width = int(sys.argv[4]) if len(sys.argv) > 4 else 1280
errors = []
with sync_playwright() as p:
    b = p.chromium.launch()
    c = b.new_context(viewport={'width': width, 'height': 900})
    pg = c.new_page()
    pg.set_default_timeout(5000)
    pg.on('console', lambda m: errors.append(m.text) if m.type == 'error' else None)
    pg.on('pageerror', lambda e: errors.append(str(e)))
    pg.goto('file://' + page_file)
    pg.wait_for_timeout(300)
    if scheme == 'dark':
        pg.click('#theme')
    # Tabs
    tabs = pg.eval_on_selector_all('.tabs a', 'a => a.map(function (x) { return x.getAttribute("data-tab"); })')
    print('tabs:', tabs)
    for t in tabs:
        pg.click('.tabs a[data-tab="%s"]' % t)
        shown = pg.eval_on_selector_all('.tabp', 'a => a.filter(function (x) { return x.offsetParent !== null; }).map(function (x) { return x.id; })')
        print('  tab', t, '->', shown)
        if t != 'all':
            pg.locator('#machine').screenshot(path='%s-tab-%s.png' % (out, t))
    pg.click('.tabs a[data-tab="m-software"]')
    # Sorting: the Software table by its first column, twice
    def col(tid, n):
        return pg.eval_on_selector_all('#%s tbody tr:not(.grp)' % tid, 'a => a.filter(function (r) { return r.offsetParent !== null; }).map(function (r) { return r.cells[%d] ? r.cells[%d].textContent.trim() : ""; })' % (n, n))
    pg.evaluate("Array.prototype.forEach.call(document.querySelectorAll('#machine details.d'), function (x) { if (!x.hasAttribute('open')) { x.querySelector('summary').click(); } })")
    heads = pg.eval_on_selector_all('#tb-Software thead th', 'a => a.map(function (x) { return x.textContent.trim() + "[" + x.className + "]"; })')
    print('software heads:', heads)
    print('  rows before:', col('tb-Software', 0)[:5])
    pg.click('#tb-Software thead th:nth-child(1)')
    print('  sorted up:  ', col('tb-Software', 0)[:5], pg.eval_on_selector('#tb-Software thead th:nth-child(1)', 'x => x.className'))
    pg.click('#tb-Software thead th:nth-child(1)')
    print('  sorted down:', col('tb-Software', 0)[:5], pg.eval_on_selector('#tb-Software thead th:nth-child(1)', 'x => x.className'))
    # Toolbar: group by, filter, the count
    bar = pg.eval_on_selector('#bar-tb-Software', 'x => x.textContent.replace(/\\s+/g, " ").trim()')
    print('software bar:', bar[:200])
    sel = pg.query_selector('#bar-tb-Software select.sel')
    if sel:
        opts = pg.eval_on_selector_all('#bar-tb-Software select.sel option', 'a => a.map(function (x) { return x.value + "=" + x.textContent; })')
        print('  group options:', opts)
        pick = [o for o in opts if 'ublisher' in o]
        if pick:
            sel.select_option(pick[0].split('=')[0])
            grp = pg.eval_on_selector_all('#tb-Software tr.grp', 'a => a.map(function (x) { return x.textContent.replace(/\\s+/g, " ").trim(); })')
            print('  groups:', len(grp), grp[:4])
            print('  count text:', pg.eval_on_selector('#bar-tb-Software .cnt', 'x => x.textContent'))
            pg.locator('#m-software').screenshot(path=out + '-grouped.png')
            pg.click('#tb-Software tr.grp')
            print('  rows after closing the first group:', len(col('tb-Software', 0)))
            pg.click('#tb-Software tr.grp')
            sel.select_option('-1')
    flt = pg.query_selector('#bar-tb-Software input.flt')
    if flt:
        flt.fill('fabrikam')
        print('  filter fabrikam:', len(col('tb-Software', 0)), 'rows;', pg.eval_on_selector('#bar-tb-Software .cnt', 'x => x.textContent'))
        flt.fill('')
        print('  filter cleared:', len(col('tb-Software', 0)), 'rows')
    # A numeric column with units: the processes by memory
    pg.click('.tabs a[data-tab="m-activity"]')
    heads = pg.eval_on_selector_all('#tb-Processes thead th', 'a => a.map(function (x) { return x.textContent.trim(); })')
    print('process heads:', heads)
    for i, hname in enumerate(heads):
        if 'emory' in hname:
            pg.click('#tb-Processes thead th:nth-child(%d)' % (i + 1))
            print('  memory sorted:', col('tb-Processes', i)[:4])
            pg.click('#tb-Processes thead th:nth-child(%d)' % (i + 1))
            print('  memory sorted again:', col('tb-Processes', i)[:4])
            break
    # Events: order and filter
    def evs():
        return pg.eval_on_selector_all('#evlist details.ev', 'a => a.filter(function (x) { return x.offsetParent !== null; }).map(function (x) { return x.getAttribute("data-l") + ":" + x.getAttribute("data-s") + ":" + x.getAttribute("data-n"); })')
    print('events:', evs())
    for how in ['new', 'cnt', 'src', 'sev']:
        pg.select_option('#evs', how)
        print('  order', how, evs())
    pg.fill('#evq', 'kernel')
    print('  filter kernel:', evs())
    pg.fill('#evq', '')
    boxes = pg.eval_on_selector_all('#history input[type=checkbox]', 'a => a.map(function (x) { return x.id + "/" + x.value; })')
    print('  level boxes:', boxes)
    if boxes:
        pg.click('#history input[type=checkbox] >> nth=2')
        print('  without warnings:', evs())
        pg.click('#history input[type=checkbox] >> nth=2')
    pg.click('#evlist details.ev summary >> nth=0')
    pg.locator('#evlist details.ev >> nth=0').screenshot(path=out + '-event-open.png')
    # Expand all
    btns = pg.eval_on_selector_all('header button, .bar button, button', 'a => a.map(function (x) { return x.textContent.trim(); })')
    print('buttons:', sorted(set(btns)))
    # Tooltip
    # (the page hides a tooltip when it scrolls, so the tile is brought into view first)
    pg.locator('#summary .tile').first.scroll_into_view_if_needed()
    pg.wait_for_timeout(300)
    pg.mouse.move(5, 5)
    pg.hover('#summary .tile')
    pg.wait_for_timeout(400)
    tip = pg.eval_on_selector('#tip', 'x => (x.style.display || getComputedStyle(x).display) + " | " + x.textContent.slice(0, 90)') if pg.query_selector('#tip') else 'no #tip'
    print('tooltip:', tip)
    # Width and theme, in a browser that has kept no choice yet
    bad = []
    c2 = b.new_context(viewport={'width': 1600, 'height': 900})
    p2 = c2.new_page()
    p2.on('console', lambda m: errors.append(m.text) if m.type == 'error' else None)
    p2.on('pageerror', lambda e: errors.append(str(e)))
    p2.goto('file://' + page_file)
    p2.wait_for_timeout(300)
    BOX = "() => Array.prototype.map.call(document.querySelectorAll('.wrap'), function (e) { var r = e.getBoundingClientRect(), w = document.documentElement.clientWidth; return [r.width / w, r.left / w]; })"
    STATE = ("() => { var b = document.getElementById('theme'), r = b.getBoundingClientRect(), w = document.documentElement.clientWidth;"
             " return { dark: / dark /.test(' ' + document.documentElement.className + ' '), bg: getComputedStyle(document.body).backgroundColor,"
             " label: b.textContent.trim(), pressed: b.getAttribute('aria-pressed'), shown: getComputedStyle(b).display !== 'none' && r.width > 0,"
             " top: r.top, right: (w - r.right) / w, media: document.getElementById('wm-dark').media }; }")
    LIGHT, DARK, PAPER = 'rgb(238, 241, 246)', 'rgb(14, 16, 20)', 'rgb(255, 255, 255)'
    # The text column of the event list ("What it is"): the narrowest one, and the row it is in.
    # In a narrow window it once shrank to a few pixels, one letter to a line, which made no
    # part wider than the window and so went unnoticed.
    EVTEXT = ("() => { var m = null; Array.prototype.forEach.call(document.querySelectorAll('#evlist details.ev > summary'), function (r) {"
              " var x = r.querySelector('.x6'), rw = r.getBoundingClientRect().width; if (!x || !rw) { return; }"
              " var xw = x.getBoundingClientRect().width; if (!m || xw < m[0]) { m = [xw, rw]; } }); return m; }")
    widths = [600, 1024, 1280, 1600, 1920, 2560, 3440]
    evtext = {}
    for w in widths:
        p2.set_viewport_size({'width': w, 'height': 900})
        p2.wait_for_timeout(100)
        boxes = p2.evaluate(BOX)
        if len(boxes) != 3: bad.append('%d px: %d parts with the page width, 3 wanted' % (w, len(boxes)))
        for r in boxes:
            if abs(r[0] - 0.90) > 0.004 or abs(r[1] - 0.05) > 0.004:
                bad.append('%d px: a part is %.1f%% wide and starts at %.1f%% (90%% and 5%% wanted)' % (w, r[0] * 100, r[1] * 100))
        over = p2.evaluate('document.documentElement.scrollWidth - document.documentElement.clientWidth')
        if over > 0: bad.append('%d px: the page is %d px wider than the window' % (w, over))
        ev = p2.evaluate(EVTEXT)
        if ev:
            evtext[w] = int(round(ev[0]))
            if ev[0] < min(300, 0.6 * ev[1]): bad.append('%d px: the text column of the event list is %d px wide in a row of %d px' % (w, ev[0], ev[1]))
    p2.set_viewport_size({'width': 1600, 'height': 900})
    s = p2.evaluate(STATE)
    print('theme at start:', s)
    if not (s['shown'] and 0 <= s['top'] < 160 and abs(s['right'] - 0.05) < 0.004): bad.append('no light and dark button at the top right')
    if s['dark'] or s['bg'] != LIGHT or s['label'] != 'Dark mode' or s['pressed'] != 'false' or s['media'] != 'not all': bad.append('the page does not open light')
    p2.click('#theme')
    s = p2.evaluate(STATE)
    print('after one click:', s)
    if not s['dark'] or s['bg'] != DARK or s['label'] != 'Light mode' or s['pressed'] != 'true' or s['media'] != 'screen': bad.append('one click does not make the page dark')
    p2.emulate_media(media='print')
    pr = p2.evaluate("() => [getComputedStyle(document.body).backgroundColor, getComputedStyle(document.getElementById('theme')).display, getComputedStyle(document.querySelector('.card')).backgroundColor]")
    p2.emulate_media(media='screen')
    print('printed from dark:', pr)
    if pr[0] != PAPER or pr[2] != PAPER: bad.append('a page printed from dark mode is not light')
    if pr[1] != 'none': bad.append('the button is printed')
    p2.reload()
    p2.wait_for_timeout(300)
    s = p2.evaluate(STATE)
    if not s['dark'] or s['bg'] != DARK or s['label'] != 'Light mode': bad.append('dark mode is not kept after a reload')
    p2.screenshot(path=out + '-dark-top.png', clip={'x': 0, 'y': 0, 'width': 1600, 'height': 900})
    p2.click('#theme')
    s = p2.evaluate(STATE)
    if s['dark'] or s['bg'] != LIGHT or s['label'] != 'Dark mode' or s['pressed'] != 'false': bad.append('a second click does not bring the light page back')
    p2.reload()
    p2.wait_for_timeout(300)
    if p2.evaluate(STATE)['dark']: bad.append('light mode is not kept after a reload')
    print('event text column, narrowest (px):', evtext)
    for x in bad: print('FAIL', x)
    print('width and theme: widths %s, %d problems' % (widths, len(bad)))
    print('errors:', errors)
    b.close()
