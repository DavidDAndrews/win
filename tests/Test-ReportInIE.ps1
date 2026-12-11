<#
.SYNOPSIS
    Opens a Win-Maint report in Internet Explorer's engine and checks that it works there.
.DESCRIPTION
    Internet Explorer itself no longer starts on Windows 11, but its engine is still there as
    the WebBrowser control, and a report asks it for its newest mode (document mode 11). This
    shows the report in such a control, runs checks in the page (the script ran, the tabs, a
    closed part opening, sorting, grouping, the filter, the event list, the drilldowns of the
    cards and bars, the Ask AI row, the sizes of tiles, bars and charts) and takes pictures of
    the window. It writes ie.txt and ie-*.png into -Out
    and prints the lines of ie.txt; "script errors: 0" is the line to look for.

    Run it in a desktop session of a test machine, not elevated: over winrdp with as_user, as
    powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File <this file>. The window
    shows on that desktop for about fifteen seconds. -Width is the width of that window: give
    1000 and 640 as well, for the event list as a narrow window shows it ("event text column").
.EXAMPLE
    Test-ReportInIE.ps1 -Page C:\Win-Maint\Logs\2026-12-05_0248\Win-Maint-Report.html -Out C:\Users\Public\Win-Maint-test
#>
param([string]$Page = "$env:PUBLIC\Win-Maint-test\report.html", [string]$Out = "$env:PUBLIC\Win-Maint-test", [int]$Width = 1320)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -Namespace WmTest -Name Dpi -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();'
[void][WmTest.Dpi]::SetProcessDPIAware()
$log = New-Object System.Collections.Generic.List[string]
$script:errors = New-Object System.Collections.Generic.List[string]
$script:done = $false
$form = New-Object Windows.Forms.Form
$form.Text = 'Win-Maint IE test'
$form.StartPosition = 'Manual'
$form.Left = 0; $form.Top = 0; $form.Width = $Width; $form.Height = 1400
$form.TopMost = $true
$wb = New-Object Windows.Forms.WebBrowser
$wb.Dock = 'Fill'
$wb.ScriptErrorsSuppressed = $true
$form.Controls.Add($wb)
$wb.add_Navigated({
        try {
            $wb.Document.Window.add_Error({ param($s, $e) $script:errors.Add(('{0} (line {1})' -f $e.Description, $e.LineNumber)); $e.Handled = $true })
        }
        catch { $log.Add('no error hook: ' + $_.Exception.Message) }
    })
$wb.add_DocumentCompleted({ $script:done = $true })
$form.Show()
$wb.Navigate($Page)
function Wait-Ui([int]$Milliseconds) {
    $until = (Get-Date).AddMilliseconds($Milliseconds)
    while ((Get-Date) -lt $until) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 40 }
}
$until = (Get-Date).AddSeconds(60)
while (-not $script:done -and (Get-Date) -lt $until) { Wait-Ui 100 }
Wait-Ui 2500
function Js([string]$Code) {
    try { return [string]$wb.Document.InvokeScript('eval', @($Code)) } catch { return 'ERR ' + $_.Exception.Message }
}
function Shot([string]$Name) {
    Wait-Ui 500
    $area = $form.RectangleToScreen($form.ClientRectangle)
    $bitmap = New-Object Drawing.Bitmap $area.Width, $area.Height
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    $graphics.CopyFromScreen($area.Location, [Drawing.Point]::Empty, $area.Size)
    $graphics.Dispose()
    $bitmap.Save((Join-Path $Out ('ie-' + $Name + '.png')), [Drawing.Imaging.ImageFormat]::Png)
    $bitmap.Dispose()
}
$helpers = @'
window.wmT = {
  vis: function (sel) { var a = document.querySelectorAll(sel), n = 0, i; for (i = 0; i < a.length; i++) { if (a[i].offsetHeight > 0) { n++; } } return n + ' of ' + a.length; },
  ids: function (sel) { var a = document.querySelectorAll(sel), o = [], i; for (i = 0; i < a.length; i++) { if (a[i].offsetHeight > 0) { o.push(a[i].id); } } return o.join(','); },
  fire: function (el, name) { var e = document.createEvent('HTMLEvents'); e.initEvent(name, true, true); el.dispatchEvent(e); },
  click: function (sel) { var el = document.querySelector(sel); if (!el) { return 'none'; } var e = document.createEvent('MouseEvents'); e.initMouseEvent('click', true, true, window, 1, 0, 0, 0, 0, false, false, false, false, 0, null); el.dispatchEvent(e); return 'ok'; },
  col: function (id, n, max) { var r = document.querySelectorAll('#' + id + ' tbody tr'), o = [], i; for (i = 0; i < r.length && o.length < max; i++) { if (r[i].offsetHeight > 0 && r[i].className.indexOf('grp') < 0 && r[i].cells[n]) { o.push(r[i].cells[n].innerText.replace(/\s+/g, ' ')); } } return o.join(' | '); },
  box: function (sel) { var el = document.querySelector(sel); if (!el) { return 'none'; } var r = el.getBoundingClientRect(); return Math.round(r.width) + 'x' + Math.round(r.height) + ' at ' + Math.round(r.left) + ',' + Math.round(r.top + (window.pageYOffset || document.documentElement.scrollTop)); },
  top: function (sel) { var el = document.querySelector(sel); if (!el) { return 'none'; } window.scrollTo(0, Math.max(0, el.getBoundingClientRect().top + (window.pageYOffset || document.documentElement.scrollTop) - 60)); return 'ok'; }
};
'ready'
'@
$log.Add('helpers: ' + (Js $helpers))
$log.Add('documentMode: ' + (Js 'document.documentMode'))
$log.Add('html class: ' + (Js 'document.documentElement.className'))
$log.Add('user agent: ' + (Js 'navigator.userAgent'))
$log.Add('data-tip elements: ' + (Js 'document.querySelectorAll("[data-tip]").length'))
$log.Add('title attributes left: ' + (Js 'document.querySelectorAll("[title]").length'))
$log.Add('sections: ' + (Js 'wmT.ids("section.card")'))
# Nothing may be wider than the window: the page must not scroll sideways
$wide = '(function () { var a = document.body.getElementsByTagName("*"), w = document.documentElement.clientWidth, o = [], i, r; for (i = 0; i < a.length && o.length < 8; i++) { r = a[i].getBoundingClientRect(); if (r.width > 0 && r.right > w + 1) { o.push(a[i].tagName + "." + (a[i].getAttribute("class") || "") + "#" + (a[i].id || "") + " " + Math.round(r.left) + " to " + Math.round(r.right)); } } return "page " + document.documentElement.scrollWidth + " px in a window of " + w + " px; wider than the window: " + (o.join("; ") || "nothing"); })()'
$log.Add('width at the start: ' + (Js $wide))
$log.Add('svg: ' + (Js 'document.querySelectorAll("svg").length') + ', ring box ' + (Js 'wmT.box("svg.ring")') + ', timeline box ' + (Js 'wmT.box("svg.tl")') + ', columns box ' + (Js 'wmT.box("svg.col")'))
$log.Add('summary tiles: ' + (Js 'wmT.vis("#summary .tile")') + ', first ' + (Js 'wmT.box("#summary .tile")') + ', grid ' + (Js 'wmT.box("#summary .grid")') + ', panel ' + (Js 'wmT.box("#summary .pan")'))
$log.Add('bar row: ' + (Js 'wmT.box("#summary .br")') + ', name ' + (Js 'wmT.box("#summary .br .bn")') + ', bar ' + (Js 'wmT.box("#summary .br .bt")') + ', fill ' + (Js 'wmT.box("#summary .br .bf")') + ', value ' + (Js 'wmT.box("#summary .br .bv")'))
$log.Add('steps table: ' + (Js 'wmT.box("#tb-Steps")') + ', pill ' + (Js 'wmT.box("#tb-Steps .pill")'))
Shot 'top'
# Tabs
$log.Add('tab panels shown: ' + (Js 'wmT.ids(".tabp")'))
$log.Add('click hardware: ' + (Js 'wmT.click(".tabs a[data-tab=\"m-hardware\"]")') + ' -> ' + (Js 'wmT.ids(".tabp")'))
$log.Add('field list: ' + (Js 'wmT.box("#m-hardware dl.f")') + ', item ' + (Js 'wmT.box("#m-hardware dl.f > div")'))
$log.Add('click everything: ' + (Js 'wmT.click(".tabs a[data-tab=\"all\"]")') + ' -> ' + (Js 'wmT.ids(".tabp")'))
$log.Add('click overview: ' + (Js 'wmT.click(".tabs a[data-tab=\"m-overview\"]")') + ' -> ' + (Js 'wmT.ids(".tabp")'))
$log.Add('overview: tile ' + (Js 'wmT.box("#m-overview .tile")') + ', protection ' + (Js 'wmT.box("#m-overview .cks")') + ', row ' + (Js 'wmT.box("#m-overview .cks .ck")') + ', panels ' + (Js 'wmT.vis("#m-overview .pan")'))
[void](Js 'wmT.top("#machine")')
Shot 'machine'
# A closed <details>, opened by its summary
$log.Add('click software: ' + (Js 'wmT.click(".tabs a[data-tab=\"m-software\"]")') + ' -> ' + (Js 'wmT.ids(".tabp")'))
$log.Add('software table before: ' + (Js 'wmT.box("#tb-Software")'))
$log.Add('open it: ' + (Js '(function () { var t = document.getElementById("tb-Software"), d = t; while (d && d.tagName !== "DETAILS") { d = d.parentNode; } if (!d) { return "no details"; } if (d.hasAttribute("open")) { return "already open"; } var s = d.querySelector("summary"); var e = document.createEvent("MouseEvents"); e.initMouseEvent("click", true, true, window, 1, 0, 0, 0, 0, false, false, false, false, 0, null); s.dispatchEvent(e); return "clicked, open=" + d.hasAttribute("open"); })()'))
$log.Add('software table after: ' + (Js 'wmT.box("#tb-Software")'))
$log.Add('rows: ' + (Js 'wmT.col("tb-Software", 0, 4)'))
$log.Add('sort: ' + (Js 'wmT.click("#tb-Software thead th")') + ' / ' + (Js 'wmT.click("#tb-Software thead th")') + ' -> ' + (Js 'wmT.col("tb-Software", 0, 4)') + ' [' + (Js 'document.querySelector("#tb-Software thead th").className') + ']')
$log.Add('toolbar: ' + (Js 'document.getElementById("bar-tb-Software").innerText.replace(/\s+/g, " ")'))
$log.Add('group by publisher: ' + (Js '(function () { var s = document.querySelector("#bar-tb-Software select.sel"); if (!s) { return "no select"; } s.value = "2"; wmT.fire(s, "change"); return document.querySelectorAll("#tb-Software tr.grp").length + " groups; " + document.querySelector("#bar-tb-Software .cnt").innerText; })()'))
$log.Add('first group row: ' + (Js '(function () { var g = document.querySelector("#tb-Software tr.grp"); return g ? g.innerText.replace(/\s+/g, " ") : "none"; })()'))
[void](Js 'wmT.top("#bar-tb-Software")')
Shot 'grouped'
$log.Add('filter: ' + (Js '(function () { var f = document.querySelector("#bar-tb-Software input.flt"); if (!f) { return "no filter"; } f.value = "microsoft"; wmT.fire(f, "input"); wmT.fire(f, "keyup"); return document.querySelector("#bar-tb-Software .cnt").innerText; })()'))
# Events
$log.Add('events shown: ' + (Js 'wmT.vis("#evlist details.ev")'))
$log.Add('order by count: ' + (Js '(function () { var s = document.getElementById("evs"); s.value = "cnt"; wmT.fire(s, "change"); var e = document.querySelector("#evlist details.ev"); return e.getAttribute("data-s") + " x " + e.getAttribute("data-n"); })()'))
$log.Add('event row: ' + (Js 'wmT.box("#evlist details.ev summary")') + ', x4 ' + (Js 'wmT.box("#evlist details.ev .x4")') + ', x6 ' + (Js 'wmT.box("#evlist details.ev .x6")'))
# The text column of the event list must stay readable in a narrow window: at least 300 px,
# or most of its row
$log.Add('event text column: ' + (Js '(function () { var a = document.querySelectorAll("#evlist details.ev > summary"), m = null, i, x, xw, rw; for (i = 0; i < a.length; i++) { x = a[i].querySelector(".x6"); rw = a[i].getBoundingClientRect().width; if (!x || !rw) { continue; } xw = x.getBoundingClientRect().width; if (!m || xw < m[0]) { m = [xw, rw]; } } if (!m) { return "no rows"; } return "narrowest " + Math.round(m[0]) + " px in a row of " + Math.round(m[1]) + " px: " + (m[0] < Math.min(300, 0.6 * m[1]) ? "TOO NARROW" : "ok") + "; tallest row " + (function () { var h = 0, k; for (k = 0; k < a.length; k++) { h = Math.max(h, a[k].getBoundingClientRect().height); } return Math.round(h); })() + " px"; })()'))
[void](Js 'wmT.top("#evlist")')
Shot 'events'
[void](Js 'wmT.top("#history")')
Shot 'history'
[void](Js 'wmT.top("#disk")')
Shot 'disk'
[void](Js 'wmT.top("#problems")')
Shot 'problems'
# The drilldowns: a card, a tile or a bar takes the reader to the matching part of the page
$log.Add('drilldown links: ' + (Js 'document.querySelectorAll("a.go").length') + ', with a filter ' + (Js 'document.querySelectorAll("a.go[data-go]").length'))
$drill = @'
window.wmD = {
  hit: function (a) { var e = document.createEvent("MouseEvents"); e.initMouseEvent("click", true, true, window, 1, 0, 0, 0, 0, false, false, false, false, 0, null); a.dispatchEvent(e); },
  cls: function (el, name) { return (" " + (el.getAttribute("class") || "") + " ").indexOf(" " + name + " ") >= 0; },
  problems: function () {
    var lv = ["crit", "bad", "warn", "info", "all"], o = [], i, j, a, c, n, k;
    for (i = 0; i < lv.length; i++) {
      a = document.querySelector("a.go[data-go=\"prob:" + lv[i] + "\"]");
      if (!a) { continue; }
      wmD.hit(a);
      c = document.querySelectorAll("#problems details.pc"); n = 0; k = 0;
      for (j = 0; j < c.length; j++) { if (c[j].offsetHeight > 0) { n++; if (lv[i] === "all" || wmD.cls(c[j], "v-" + lv[i])) { k++; } } }
      o.push(lv[i] + " " + k + " of " + n + " shown");
    }
    return o.join(", ") + "; chip on: " + ((document.querySelector("a.pfb.on") || {}).getAttribute ? document.querySelector("a.pfb.on").getAttribute("data-go") : "none");
  },
  events: function () {
    var a = document.querySelectorAll("a.go[data-go]"), o = [], seen = {}, all = null, i, j, g, c, n, k;
    for (i = 0; i < a.length; i++) {
      g = a[i].getAttribute("data-go");
      if (g.indexOf("ev:") !== 0 || seen[g]) { continue; }
      seen[g] = 1;
      if (g === "ev:123") { all = a[i]; }
      wmD.hit(a[i]);
      c = document.querySelectorAll("#evlist details.ev"); n = 0; k = 0;
      for (j = 0; j < c.length; j++) { if (c[j].offsetHeight > 0) { n++; if (g.substring(3).indexOf(c[j].getAttribute("data-l")) >= 0) { k++; } } }
      o.push(g + " " + k + " of " + n + " shown");
    }
    if (all) { wmD.hit(all); }
    return o.join(", ");
  },
  source: function () {
    var a = document.querySelector("a.go[data-go^=\"evq:\"]"), c, n = 0, j, q, box = document.getElementById("evq");
    if (!a) { return "no link"; }
    wmD.hit(a);
    c = document.querySelectorAll("#evlist details.ev");
    for (j = 0; j < c.length; j++) { if (c[j].offsetHeight > 0) { n++; } }
    q = box.value;
    box.value = ""; wmT.fire(box, "input"); wmT.fire(box, "keyup");
    return a.getAttribute("data-go") + " -> filter [" + q + "], " + n + " of " + c.length + " shown";
  },
  table: function () {
    var a = document.querySelector("a.go[data-go^=\"tq:\"]"), g, id, r, n = 0, j, f;
    if (!a) { return "no link"; }
    g = a.getAttribute("data-go"); id = g.substring(3).split("|")[0];
    wmD.hit(a);
    r = document.querySelectorAll("#" + id + " tbody tr");
    for (j = 0; j < r.length; j++) { if (r[j].offsetHeight > 0 && r[j].className.indexOf("grp") < 0) { n++; } }
    f = document.querySelector("#bar-" + id + " input.flt");
    return g + " -> filter [" + (f ? f.value : "none") + "], " + n + " row(s) shown";
  },
  assistants: function () {
    var rows = document.querySelectorAll(".ai"), s = document.querySelectorAll("select.aip"), i, j, l, v, bad = 0, first, last;
    if (!s.length) { return "no picker"; }
    first = s[0].value;
    last = s[0].options[s[0].options.length - 1].value;
    s[0].value = last; wmT.fire(s[0], "change");
    for (i = 0; i < rows.length; i++) {
      l = rows[i].querySelectorAll("a.aib"); v = [];
      for (j = 0; j < l.length; j++) { if (l[j].style.display !== "none") { v.push(l[j].getAttribute("data-n")); } }
      if (v.length !== 1 || v[0] !== last) { bad++; }
    }
    return s.length + " pickers in " + rows.length + " rows, " + s[0].options.length + " assistants, at the start " + first + ", chosen " + last + ", rows that do not show it: " + bad;
  },
  question: function () {
    var l = document.querySelectorAll("a.aib"), a = null, i, q, sc, found = 0;
    for (i = 0; i < l.length; i++) { if (l[i].style.display !== "none") { a = l[i]; break; } }
    if (!a) { return "no button"; }
    // The click writes the question into the link; the page must not be left for it
    window.addEventListener("click", function (ev) { if (ev.target && ev.target.getAttribute && wmD.cls(ev.target, "aib")) { ev.preventDefault(); } }, false);
    wmD.hit(a);
    q = decodeURIComponent(a.href);
    sc = (window.WM && window.WM.scrub) || [];
    for (i = 0; i < sc.length; i++) { if (sc[i][0] && q.toLowerCase().indexOf(String(sc[i][0]).toLowerCase()) >= 0) { found++; } }
    return (a.innerText || a.textContent) + " -> " + q.substring(0, 70) + "... (" + q.length + " characters; names of this machine in it: " + found + ")";
  }
};
'ready'
'@
$log.Add('drilldown helpers: ' + (Js $drill))
$log.Add('drilldown problems: ' + (Js 'wmD.problems()'))
$log.Add('drilldown events: ' + (Js 'wmD.events()'))
$log.Add('drilldown event source: ' + (Js 'wmD.source()'))
$log.Add('drilldown table: ' + (Js 'wmD.table()'))
# The descriptions an AI provider wrote, and the Ask AI row with its box to choose the assistant
$log.Add('AI: ' + (Js 'document.querySelectorAll(".aix").length') + ' descriptions, ' + (Js 'document.querySelectorAll(".aim").length') + ' marks; ' + (Js '(function () { var p = document.querySelector(".aisum"); return p ? (p.innerText || "").replace(/\s+/g, " ").substring(0, 110) : "no summary line"; })()'))
$log.Add('assistants: ' + (Js 'wmD.assistants()'))
$log.Add('question: ' + (Js 'wmD.question()'))
# A drilldown moves the page a moment after the click: wait for that before going elsewhere
Wait-Ui 1500
[void](Js '(function () { var e = document.querySelector("#evlist details.ev"); if (e) { e.setAttribute("open", "open"); } })()')
Wait-Ui 300
[void](Js 'wmT.top("#evlist details.ev")')
Shot 'event-open'
# The width of the page (90% of the window) and the light and dark button
[void](Js 'window.scrollTo(0, 0)')
$log.Add('width at the end: ' + (Js $wide))
$log.Add('page width: window ' + (Js 'document.documentElement.clientWidth') + ' px, parts ' + (Js '(function () { var a = document.querySelectorAll(".wrap"), o = [], i, r, w = document.documentElement.clientWidth; for (i = 0; i < a.length; i++) { r = a[i].getBoundingClientRect(); o.push((Math.round(1000 * r.width / w) / 10) + "% from " + (Math.round(1000 * r.left / w) / 10) + "%"); } return o.join(", "); })()'))
$theme = '"\"" + document.getElementById("theme").innerText.replace(/\s+/g, " ").replace(/^ | $/g, "") + "\", page " + getComputedStyle(document.body).backgroundColor + ", card " + getComputedStyle(document.querySelector(".card")).backgroundColor + ", dark sheet " + document.getElementById("wm-dark").media + ", html class [" + document.documentElement.className + "]"'
$log.Add('theme button: ' + (Js 'wmT.box("#theme")') + ' ' + (Js $theme))
$log.Add('click it: ' + (Js 'wmT.click("#theme")') + ' -> ' + (Js $theme))
Shot 'dark'
[void](Js 'wmT.top("#machine")')
Shot 'dark-machine'
[void](Js 'window.scrollTo(0, 0)')
$log.Add('click again: ' + (Js 'wmT.click("#theme")') + ' -> ' + (Js $theme))
$log.Add('script errors: ' + $script:errors.Count)
foreach ($line in $script:errors) { $log.Add('  ' + $line) }
$form.Close()
$log | Set-Content -LiteralPath (Join-Path $Out 'ie.txt') -Encoding UTF8
$log
