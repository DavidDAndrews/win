# Pictures of a report page, one per section, taken in a headless browser.
#   ~/.venvs/playwright/bin/python -I tests/Save-ReportShots.py <page.html> <out-prefix> [dark] [width]
# Both paths absolute. Writes <out-prefix>-top.png and <out-prefix>-<section>.png, and prints
# the sections, the page height and any script error. The page is the sample that
# Test-Report.ps1 -OutFile writes, or a real report. "dark" clicks the page's own Dark mode
# button first; a report opens light whatever the system is set to.
import sys, asyncio
from playwright.async_api import async_playwright

async def main():
    src, prefix = sys.argv[1], sys.argv[2]
    dark = len(sys.argv) > 3 and sys.argv[3] == 'dark'
    width = int(sys.argv[4]) if len(sys.argv) > 4 else 1280
    async with async_playwright() as p:
        b = await p.chromium.launch()
        ctx = await b.new_context(viewport={'width': width, 'height': 900}, device_scale_factor=1)
        page = await ctx.new_page()
        errors = []
        page.on('pageerror', lambda e: errors.append(str(e)))
        page.on('console', lambda m: errors.append('console ' + m.type + ': ' + m.text) if m.type in ('error', 'warning') else None)
        await page.goto('file://' + src)
        await page.wait_for_timeout(300)
        if dark:
            await page.click('#theme')
            await page.wait_for_timeout(200)
        ids = await page.evaluate("Array.prototype.map.call(document.querySelectorAll('section.card'), function (s) { return s.id; })")
        height = await page.evaluate('document.documentElement.scrollHeight')
        print('sections:', ids, 'height:', height, 'errors:', errors)
        await page.screenshot(path=prefix + '-top.png', clip={'x': 0, 'y': 0, 'width': width, 'height': 1500})
        for i in ids:
            el = page.locator('#' + i)
            box = await el.bounding_box()
            if not box: continue
            h = min(box['height'], 2200)
            await page.screenshot(path='%s-%s.png' % (prefix, i), clip={'x': 0, 'y': box['y'], 'width': width, 'height': h}, full_page=True)
        await b.close()
asyncio.run(main())
