# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

Win-Maint: a maintenance script for any Windows machine, built on a Mac and put in `C:\Win-Maint` on Windows machines, by the web launcher (`irm daviddandrews.github.io/win | iex`) or by hand. The repo is the public `DavidDAndrews/win`, which holds both the sources and the released kit. `README.md` describes it for users; this file is for working on it. Notes on the test machines are in `CLAUDE.local.md`, which is not in git.

| File | Role |
|---|---|
| `src/Win-Maint.ps1` | The whole product: engine and window in one file (Windows PowerShell 5.1, admin; re-launches itself elevated). |
| `src/Get-WinMaint.ps1` | The web launcher: asks for admin rights, downloads the kit, makes the shortcuts, starts the script. Windows PowerShell 3.0 syntax. Its `$kitUrl` is empty here; `Build-Kit.ps1` fills it in. |
| `Win-Maint.ps1`, `Get-WinMaint.ps1`, `index.html`, `Win-Maint.kit.json` | The released kit, in the root, which GitHub Pages serves. Built, never edited. |
| `tools/Build-Kit.ps1` | Builds the released kit from `src/`. |
| `tests/` | `Test-Syntax.ps1`, `Test-Platform.ps1` and `Test-Report.ps1` (run on the Mac); `Save-ReportShots.py` and `Test-ReportPage.py` (the report in a headless browser on the Mac); `Test-ReportInIE.ps1` and three helpers for testing the window (on Windows). |
| `W11-26H2.iso`, `archive/` | Not in git. A local copy of a repair ISO (don't edit it) and the pre-rewrite script. |

There is no batch file and no shortcut file any more: the script asks for admin rights itself, and the launcher makes the shortcuts on the machine (a shortcut file carries the name of the machine it was made on).

## Rules

- **All of Windows.** Workstation and Server, every variant, and the platform is worked out once at start-up (`Get-PlatformInfo`). A change that only suits Windows 11 is wrong: a step adapts to the platform profile, or reports itself as skipped with the reason.
- **ASCII with CRLF.** Windows PowerShell 5.1 reads a BOM-less file as ANSI. Write special characters as `[char]0x....` (XML entities inside the XAML). `tests/Test-Syntax.ps1` fails on either.
- **Windows PowerShell 5.1 syntax only**: no `??`, `?.`, ternary or `-Parallel`. C# inside `Add-Type` must compile with C# 5.
- **Nothing private in this repository: it is public.** No share link in any file or report (`-IsoShareUrl` is empty by default), no test machine or customer details, and never a `.lnk`. `Build-Kit.ps1` refuses to write if a share link is in its output.
- **A push is public, and a push that changes the root kit files is a release.** Commit and push only when the owner asks.
- **A real run is destructive and restarts the machine.** Run it only where the owner approved, and take a snapshot first on a VM. Use `-WhatIf` everywhere else. Never test on customer hosts.

## Commands (on the Mac)

```bash
pwsh -NoProfile -File tests/Test-Syntax.ps1
```

```bash
pwsh -NoProfile -File tests/Test-Platform.ps1
```

```bash
pwsh -NoProfile -File tests/Test-Report.ps1 -OutFile /tmp/sample.html
```

```bash
pwsh -NoProfile -File tests/Test-Syntax.ps1 -Path src/Get-WinMaint.ps1
```

`Test-Syntax` reports parse errors, non-ASCII bytes, lines without CRLF and PSScriptAnalyzer findings (for the launcher: 3 `Write-Host`, nothing else). Expected analyzer output is style only: `Write-Host` is deliberate, the ShouldProcess findings are because `-WhatIf` and `-Confirm` go through `Confirm-Action`, the unused `$source` is the scroll handler's sender, and the two empty `catch` blocks are deliberate. The count to compare with (2026.12.05.3 had 168 functions; 171 since the Disk Cleanup guard was reworked): 17 `Write-Host`, 12 + 1 ShouldProcess, 2 singular nouns, 2 empty catch, 1 unused parameter; anything else is new. `Test-Platform` loads the pure functions from the script's syntax tree (the script itself throws on anything but Windows) and checks 26 platforms: family, servicing range, share ISO names, Microsoft sources. It also checks the repair source order and which image in the work folder is tried first. Add a case there for every platform rule you change. The share, hash and download functions can be loaded and called in `pwsh` the same way. `Test-Platform` also holds the cases for when Windows Update counts as not working (`Get-UpdateRepairReason`, `Get-UpdateErrorKind`) and for when Disk Cleanup counts as doing something (`Test-CleanMgrBusy`). `Test-Report` loads the report's pure functions and texts the same way, builds a page from made-up data, reads it back as XML and checks it (every field and column has its description, every guide is complete, the log parser, the problem list); `-OutFile` writes that sample page to look at in a browser. Add the name of a new pure report function to its `$wanted` list, with a case. It also checks the page's design data: every group of the Machine section and every coloured value names something the catalog has, every tile, chart, tab, button and box has its description, every class the page uses is in the style or the script, and the charts hold what the sample data says (2,282 checks in 2026.12.05.3).

To look at a page and to work it the way a reader does (the Browser pane cannot open a `file://` page, so this is Playwright, absolute paths):

```bash
~/.venvs/playwright/bin/python -I tests/Save-ReportShots.py /tmp/sample.html /tmp/shot
```

```bash
~/.venvs/playwright/bin/python -I tests/Test-ReportPage.py /tmp/sample.html /tmp/page
```

`Save-ReportShots.py` writes one picture per section (add `dark`, which clicks the page's Dark mode button first, and a width for a narrow or a wide window). `Test-ReportPage.py` clicks every tab, sorts, groups and filters a table, puts the event list in each order, checks the 90% width at seven window widths, that the event list's text column stays readable at each of them (`event text column`) and the Dark mode button (switch, kept after a reload, light on paper: `width and theme: ... 0 problems`), and ends with the page's script errors (`errors: []`).

To edit: convert to LF, edit, convert back, check.

```bash
perl -pi -e 's/\r\n/\n/' src/Win-Maint.ps1
```

```bash
perl -pi -e 's/\r?\n/\r\n/' src/Win-Maint.ps1 && pwsh -NoProfile -File tests/Test-Syntax.ps1
```

## How it fits together

**Start-up.** Elevate if needed, load modules with `-WhatIf` off, then `#region Run`: `Get-PlatformInfo`, then `Show-MaintenanceWindow` if `Test-GuiAvailable`, otherwise `Invoke-Maintenance` in the console. The window is only for a person at a desktop: `-NoGui`, `-Confirm`, session 0, a remote or non-interactive host and redirected output all mean console.

**Platform profile.** `Resolve-PlatformProfile` is pure (no registry or WMI), so it can be tested anywhere; `Get-PlatformInfo` feeds it. It gives Family, BaseBuild and MaxBuild (the servicing range: 25H2 and 26H2 sit on 24H2's 26100 component store, 22H2 on 19041, and `BuildLabEx` names the base), IsServer, IsLtsc, Variants and `DismRestoreHealth` (build 9200 and later). Everything downstream takes the profile; nothing else reads the OS version.

**Steps.** `$StepDefinitions` is the one list of steps: name, skip switch, the line shown in the window and the action. `Invoke-Maintenance` loops over it and the window builds its step list from it. Each step runs through `Invoke-Step`, which records OK, Warning, Failed or Skipped; a failed step doesn't stop the run. There are six: Component store repair, Volume check, Cleanup, Windows Update, Disk Cleanup and Report. Report only reads, and it is last so that it sees what the others left. Cleanup keeps the VSS shadow copies unless `-DeleteShadowCopies` is given (the window's **Shadow copies** box, `chkShadow`, unticked at the start; the owner, 2026-12-04). The old `-SkipShadowCopies` is still accepted, hidden, and still means keep them.

**The script is its own front end.** The window starts a second, hidden copy of the script as its engine (`-UiEvents -NoCountdown -NoRestart`, the skip switches from the tick boxes, `-WhatIf` for a preview) and reads its standard output. Plain lines go to the log pane. Lines starting `##WM|` are events (`Send-UiEvent` lists them): step start, skip and end, progress, the colour of the next line, boxes, disk usage, `meta|report|<file>` (where the report is), done. Markers are written with `[Console]::Out` so they stay out of the transcript. So every feature is written once, in the engine, and the console run and the window can't drift apart. The restart is the window's job (the engine never restarts; it gets `-UiRestart` when one follows, so that the report can say so), and so is showing the report. So are the two countdowns, and the Stop button serves both: before the first run it is Pause, then Resume, for the 15-second start countdown (`Suspend-GuiAutoStart`, `Resume-GuiAutoStart`; touching an option pauses the same way), and after a run it is Cancel restart. New output that should show progress in the window calls `Set-UiProgress`; `Invoke-Native -Activity` already does it for DISM, SFC and the like by parsing their percentages.

**Volume check** (`Invoke-VolumeRepair`). `Get-VolumeCheckPlan` (pure, tested) decides for each fixed volume: `Full` by default; with `-SkipBootCheck`, `Scan` (`Repair-Volume -Scan`, or a read-only `chkdsk` below Windows 8) for NTFS; `Skip` with a reason for a file system the check doesn't handle. `Invoke-FullVolumeCheck` is `chkdsk /f` through WMI (`Win32_Volume.Chkdsk`, `ForceDismount` off): a volume nothing is using is checked at once, and its Chkdsk event's headline lines go to the log; a volume in use, the Windows volume always, stays mounted and is checked at the next restart, before Windows starts (`BootExecute` gets `autocheck autochk /p \??\X:`). A scan that reports `FullRepairNeeded` goes the same way. the owner asked for the pre-boot check back on 2026-12-04, as an option that is on by default: the window's **Disk check at restart** tick box (`chkBootCheck`, under Volume check; `-SkipBootCheck` on the command line), for machines where a long restart is unwelcome. Don't use `Repair-Volume -OfflineScanAndFix` for this: it dismounts a data volume under the programs that have files open on it, and for the Windows volume it returns `Failed` although it schedules the check.

**Repair source** (`Resolve-RepairIso`), in the order `Get-RepairSourceOrder` gives (pure, tested): `-IsoPath`; the work folder (`Resolve-LocalImage`: an image already there that fits, no download and no network); Microsoft, the first download source (`Resolve-MicrosoftImage`, driven by `$MicrosoftSources`); the ISO share, the second download source (`Resolve-ShareIso`); then Windows Update (`Invoke-OnlineRepair`). The owner set this order on 2026-12-04: the work folder first, Microsoft before the share. `Test-RepairSource` opens every candidate and checks build range, architecture and installation type before DISM sees it. `Select-InstallImage` picks the image index by edition, ignoring `Eval` and `Cor`, with fallbacks. Every kept image has a `<file>.source.json` record (source, size, hash): a local image must still match its record, and one copied in by hand gets a record (`Source = Local`, SHA1) the first time a real run uses it. `Get-LocalImageOrder` (pure, tested) puts the platform's own ISO names first, then every other `.iso`, `.esd` and `.wim`, newest first. Under `-WhatIf` a download that would happen ends the search (`$DownloadPlanned`).

**`$MicrosoftSources`**: Media Creation Tool catalogs for Windows 10 and 11 (the install ESD for the machine's edition, language and architecture, with a published SHA1; DISM reads the ESD directly) and Evaluation Center ISOs for Server 2012 R2 to 2025 and LTSC (x64, en-us, no published hash, so the SHA1 is recorded after the first download). A source fits when its Build is inside the machine's servicing range. Check that a link still answers before trusting it; Microsoft moves them.

**Older Windows.** Below build 9200 the repair is SFC only. Volumes come from `Win32_LogicalDisk` (`Get-FixedVolume`). The full check is the same WMI call on every version; the scan of `-SkipBootCheck` is `Repair-Volume -Scan` where it exists, otherwise a read-only `chkdsk`.

**Windows Update repair** (`Invoke-UpdateRepair`, inside the Windows Update step; the owner, 2026-12-04). It runs when asked for (`-RepairWindowsUpdate`, the window's **Repair Windows Update first** box `chkUpdateRepair`, off by default) and, unasked, when Windows Update is found not to be working. `Get-UpdateRepairReason` (pure, tested) gives the reasons before the search: a service it needs (`$UpdateServices`) is disabled, Windows Update's own interface does not answer (`Get-UpdateAgentError` asks the update session for its history count; a service that cannot start takes about two minutes to say so), or the three newest installations of the last 60 days all failed with an error of Windows Update's own. A missing service is reported as something the reset can't mend. After that, a search or an installation that fails with such an error starts the repair too, and the search or the installation is then tried once more. `Get-UpdateErrorKind` (pure, tested; `$UpdateErrorKinds`) sorts an error code into Network, Waiting, Servicing, DiskSpace, Policy, Access, Installer, Agent or Other. Only `Agent` counts as Windows Update's own fault; `$UpdateErrorAdvice` says what the others mean, so a network or policy problem never sets the update store aside. At most one repair per run (`$UpdateRepaired`). The repair is Microsoft's own reset ("Reset Windows Update components manually", and `Windows_WUA_Update_Reset.ps1` in Azure/azure-support-scripts): give a disabled service its usual start type back, stop the services (UsoSvc and DoSvc with them, or they start Windows Update again), delete the BITS queue files, set `SoftwareDistribution` and `catroot2` aside (`Rename-UpdateStore`; kept as `<name>.WinMaint.bak` for `$UpdateBackupAge` days, then the Cleanup step deletes them), register the update libraries again (`$UpdateLibraries`; those a version doesn't have are passed over) and start the services. Left out on purpose, because they change more than Windows Update: `netsh winsock reset`, the WinHTTP proxy, the services' security descriptors and the update policy keys. The stopped services go through `Add-PendingUndo` (`StoppedServices`).

**Event logs and Disk Cleanup** (2026-12-05). `Invoke-EventLogArchive` exports and clears the logs through Windows' own interface (`EventLogSession`), not `wevtutil.exe`: see the gotcha about a native program's error output. `Invoke-CleanMgr` does not just wait for `cleanmgr`: its window was seen to stop until someone clicked it. `Wait-CleanMgr` looks every five seconds at what it has done (`Get-CleanMgrActivity`: the file operations of `cleanmgr` from `GetProcessIoCounters`, its processor time, and the processor time of Windows' servicing), and `Test-CleanMgrBusy` (pure, tested; the numbers are in `$CleanMgrBusy`) says whether that was work. Each time it was none for `$CleanMgrWakeSeconds` (45), `Send-WindowWake` gives the window the focus (minimise, restore, bring to front, an empty message and a mouse move), and after `$CleanMgrIdleMinutes` (8) without anything happening, or `$CleanMgrMinutes` (60) in all, it is stopped with a warning and the run goes on. Processor time alone must not count: the window, sitting idle for twenty minutes, used 1 to 2 per cent of a processor and made no file operation, and that kept the first version of the guard from ever acting. The look after a wake is not counted either, because it shows what the wake made the window do. `Wait-CleanMgr` takes its limits as parameters, so it can be tried on a test machine without cleaning anything: start `cleanmgr.exe /d C:` (it measures and then waits at its list) and hand it the process with short limits. The handler list has no `Recycle Bin`: the Cleanup step empties the bins, and that was the handler on screen when the window stopped.

**The report** (`#region Report`; the owner, 2026-12-04). A run ends with `Win-Maint-Report.html` in its log folder, in place of the text log. One file with its style, script and icons inside, so it works offline and can be mailed. It has three parts.

- *Capture.* `Write-Info`, `Write-WarningBox` and `Write-ErrorBox` record what they print: coloured lines in `$ReportMarks` (the report's log keeps the colours), yellow lines in `$ReportNotices`, red lines and boxes through `Add-ReportProblem` in `$ReportProblems`, each with the running step (`$ReportStep`, set by `Invoke-Step`). Output that goes through those three needs nothing more.
- *Collect.* The Report step, `Invoke-ReportCollection`, fills `$ReportData`. `Get-ReportInventory` gives Fields, Tables and the plain Facts that `Get-MachineFinding` (pure) judges; each part is its own function in its own `try`, so one that fails costs one section. `Get-ReportDiskUse` measures the folders of every fixed volume with the C# class `WinMaint.FolderScan` (`FindFirstFileEx` with the backup privilege; junctions, links and mounted volumes are not followed, and a cloud file that is not on the disk counts as nothing). `Get-ReportEventHistory` reads the critical, error and warning events from the live logs, Win-Maint's own archives (`Logs\<run>\EventLogs`) and the archives Windows makes (`Archive-*.evtx`), grouped by source, ID and level; from the Security log only failed sign-ins and lockouts. The limits are `$ReportScanSeconds`, `$ReportScanTotal`, `$ReportEventSeconds`, `$ReportEventsPerFile` and `$ReportEventGroups`, and the report says what a limit cut off. The step only reads, so it does its work in a preview too.
- *Write.* `Write-RunReport` runs after the transcript is closed. It reads the transcript back as the log by step, builds the problem list (`Get-ReportProblem`, pure: failed steps and warnings, the machine findings, serious events of the last 30 days; events with the same guide share one card, at most 10 cards from events) and renders the page (`ConvertTo-ReportHtml`). `Win-Maint.log` is deleted only when the report was written, so a run that was stopped or broke keeps its text log.
- *The page* (redesigned 2026-12-05, when the owner found the first one cluttered and black and white). Every section is a card in its own colour, with tiles for its headline numbers and charts under them. The charts are functions that return HTML or SVG and nothing else: `ConvertTo-BarListHtml` (bars, stacked bars and meters), `ConvertTo-PieSvg` (rings), `ConvertTo-TimelineSvg` with `Get-TimelineBucket` (the events over time as a stacked area, by day, week or month), `ConvertTo-ColumnSvg` (updates per month) and `Get-ChartScale` for the axis; `ConvertTo-ReportChartHtml` puts one in a panel with its title and description from the catalog group `[Charts]`. `ConvertTo-MachineOverviewHtml` is the Machine section's first tab; the other tabs are `$ReportGroups` (which catalog sections each holds, in order), and **Everything** shows them all. `$ReportToneText` says which values are coloured labels and which percentages get a small bar: `Group.Key | tone=pattern | ...`, the first pattern that fits wins (`Get-ReportTone`, `ConvertTo-ReportValueHtml`). A new field that says how something is gets a line there. `ConvertTo-ReportTableHtml` writes every table; the page's script (`$ReportScriptText`, ES5) sorts it by a clicked heading, folds it into groups for the column picked under **Group by** (with each group's count, a bar and the total of its size columns) and filters it. The script reads numbers the way the system that wrote the report writes them (`window.WM.dec`).

The texts are data. `$ReportCatalogText` holds a label and a plain-English description for every field and column: they are the tooltips (the page's script turns `title` into its own tooltip). A field without a line is listed at the end of the report and fails `Test-Report`, so add the line with the field. `$ReportGuideText` holds the explanations: `@ key[, key] | flag | title`, a paragraph, `- ` steps and `> PS`, `> CMD` or `> ANY` commands (the copy boxes). Keys are `P:` for problems of the run (`Get-ProblemGuideKey` picks one from the step and the text) and `E:Provider:Id` for events; the flag `promote` puts an event among the problems, `benign` marks it as harmless. The Ask AI buttons (`$ReportAssistants`) open an assistant with the question typed in. The page's script first replaces the computer, user and domain names in it (whole names only), and nothing leaves the machine before a button is clicked. The report never prints the share link: Options shows `-IsoShareUrl (a share link)`.

What the page must stay: well-formed XML (`Test-Report` reads it with an XML reader), one file, no network, ASCII for ASCII data, readable without scripts, 90% of the window wide at every window size, light when it opens with a **Dark mode** / **Light mode** button at the top right (the owner's rule for every HTML report, 2026-12-05), printable and always light on paper, and usable in Internet Explorer 11: no CSS variables, no grid, ES5 only. Three things Internet Explorer gets wrong shape the style: it adds padding and border to a `flex-basis` whatever `box-sizing` says (so a basis is set lower than the width wanted, with `min-width` or `width` doing the real work); it does not work out the height of an SVG from its `viewBox` (so the wide charts sit in a `.svgw` box that keeps its shape by a padding in per cent); and it does not wrap the text of a flex item whose basis is `auto`, which makes the page scroll sideways (so the item that takes the rest of a row has `flex:1 1 0%`, with `word-wrap:break-word`, the only spelling it knows). Chart colours: six fixed series colours, blue for a single series, and the status colours (green, yellow, orange, red) only for status, always with an icon or a label; text is never in a series colour.

Width and theme. `.wrap` is `width:90%` with no fixed or maximum width, for the header row, the navigation row and the page body alike; the timeline grows with the page, so `min-width` rules draw its text and lines smaller in a wide window. The event list is a flex row of fixed columns with the text (`.x6`) taking the rest, and in a narrow window the columns once left the text a few pixels (one letter to a line, with nothing wider than the window, so no test saw it). So at 1,100 px and below the row wraps and the text has a line of its own, and at 620 px and below the source has one too (620 and not less because Internet Explorer adds each column's padding to its width). On paper the print rules set `print-color-adjust:exact`, so Chrome and Edge print the bars, icons, tints and the header whether or not "Background graphics" is ticked; Internet Explorer knows no such rule and prints them only with its own background option. The dark colours are a second style sheet, `$ReportStyleDark`, written into the page with `media="not all"`. The button (`#theme`, in the header, shown by the script) sets that to `screen` and puts the class `dark` on `<html>`; the choice is kept in `localStorage` under `hit-report-theme`, the name the owner's other reports use, and one line in the page's head applies a kept choice before anything is drawn. Print never sees the dark sheet. This is on purpose not the whole-page `filter:invert` of the skills' reports: Internet Explorer has no CSS filters, and the page had its dark colours already. Keep the dark rules a separate sheet and do not move them under an `html.dark` selector: a dark rule weighs what its light rule weighs, and with more weight it would beat light rules it must lose to (the red count in the navigation bar, `.bar .n.hot`, against the dark `.bar .n`).

Showing it. `Open-Report` starts `explorer.exe "<file>"`, so the browser runs as the person at the desktop and not elevated, and only when there is a desktop (`Test-ReportDesktop`: not session 0, an Explorer in this session). For a run that restarts, `Register-ReportOpen` writes a RunOnce value (`WinMaintReport`) under `HKEY_USERS\<SID>` of that Explorer's owner (`Get-ReportViewer`), who need not be the administrator the script runs as; Windows runs it at that person's next sign-in and removes it. `Unregister-ReportOpen` takes it back when the restart is cancelled. In the window all of this is the window's job, like the restart: it reads `meta|report`, and it registers the report when the restart countdown starts, or opens it. `-NoReportOpen` (the box **Open the report when done**, `chkOpenReport`) turns both off. **Open report** (`btnReport`) shows this run's report, or the newest one in the work folder.

**Interrupted runs.** The window's Stop is `taskkill /T /F`, so the engine's `finally` blocks don't run. Anything a step changes only for its own duration (a mounted ISO, the WSUS repair source policy, stopped update services) is written to `<WorkFolder>\pending-undo.jsonl` first with `Add-PendingUndo` and crossed off with `Remove-PendingUndo`. `Invoke-PendingUndo` replays what is left: at the start of every run, and in the window after a stop or an engine that died. A new temporary change needs the same pair of calls and a case in `Invoke-PendingUndo`.

## The launcher and the released kit

`src/Get-WinMaint.ps1` is one script block (`& { ... }`), so that it works as `irm <address> | iex` and as `& ([scriptblock]::Create((irm <address>))) -Option`. It reads its own options from `$args` (`-InstallOnly`, `-Source`, `-Folder`, `-NoDesktopLink`, `-KeepOld`) and passes everything else on to Win-Maint. Not an administrator: it saves its own text to a temp file and starts that elevated (`Start-Process -Verb RunAs`, with `-Relaunched`), which is why no batch file is needed. Then: read `Win-Maint.kit.json` from the first address that answers, download what is missing or different to `<name>.download`, check size and SHA256, and only when everything matched put the files in place (an older script is replaced, a newer one kept). It removes the version before Win-Maint (`C:\SVC` with `PS-FixW11*.ps1`, its **Maintenance** shortcuts on every desktop, and a `Win-Maint.cmd` of an earlier kit; a repair image there is moved to the work folder), makes the two shortcuts (Windows PowerShell with `-File`, "Run as administrator" set by a byte in the file; the desktop one on the desktop all users share) and starts the script.

The kit is built, never edited:

```bash
pwsh -NoProfile -File tools/Build-Kit.ps1
```

It writes `Win-Maint.ps1`, `Win-Maint.kit.json`, `Get-WinMaint.ps1` with the addresses written in, and `index.html` into the root; `index.html` is the launcher again, and GitHub Pages (branch `main`, from the root, `.nojekyll`) serves it for the address without a file name. `.gitattributes` is `* -text`, so git stores and serves every file byte for byte: the kit list's hash depends on it, and `.ps1` files are committed with CRLF. Pages takes about a minute to show a push.

To test the launcher without running Win-Maint for real, serve a stand-in kit from the Mac or the VM (a `Win-Maint.ps1` that only prints its arguments, with its own kit list) and give it with `-Source`. Never test the `| iex` form with options: they are dropped, and what starts is a real run.

## The ISO share

A OneDrive folder shared as "Anyone with the link", given with `-IsoShareUrl`; the default is empty, and no link is ever committed here. It is the second download source, used when Microsoft has no image that fits or can't be reached. Anonymous access works like this:

1. GET the share link with a cookie session (it redirects and sets a guest `FedAuth` cookie).
2. With that session: `GET https://<host>/_api/v2.0/shares/u!<base64url(link)>/driveItem?$expand=children`. Each child has `name`, `size`, `file.hashes.quickXorHash` and `@content.downloadUrl`. The `.../driveItem/children` form returns `unauthenticated`; only `$expand` works.
3. `@content.downloadUrl` needs no cookie, supports HTTP Range and expires after about an hour. `Save-RemoteFile` gets a fresh one on every retry and resumes from `<file>.partial`.

ISO names are in `Get-IsoNamePattern` (and in the README). New uploads must follow them; other files in the share are ignored.

## Gotchas

- Under `-WhatIf`, `ForEach-Object <MemberName>` and `Get-FileHash` do nothing. Use a script block and the script's own hash functions.
- A native exe with `2>$null` or `2>&1` throws while `$ErrorActionPreference` is `Stop`. Set it to `Continue` locally, as `Invoke-Native` does.
- Never assign to `$Matches` or another automatic variable.
- Destructive helpers call `Confirm-Action` once per folder or item and then pass `-WhatIf:$false` to the cmdlets. Otherwise `-WhatIf` prints one line per temp file.
- `sfc.exe` writes UTF-16. `Invoke-Native` strips the NULs instead of switching the console encoding, which isn't undone without a real console.
- `expand.exe` unpacks a one-file cabinet under the cabinet's own name whatever `-F` says, so the catalog is unpacked into its own folder.
- `ConvertFrom-Json` in 5.1 hands back a JSON array as one object. The undo list is one object per line for that reason.
- PowerShell passes `$null` to a .NET string parameter as an empty string. Use `[NullString]::Value` for a P/Invoke that needs NULL.
- The log pane's layout finishes in the background, so "is it at the end?" can't be asked on a timer. The log follows through the `ScrollChanged` event.
- A message box doesn't stop the window's timer: the run goes on, and can finish, behind the question. Code after `MessageBox::Show` must check the state again, and the restart countdown waits while `Asking` is set.
- `Start-Process` has no `-WhatIf` or `-Confirm` in Windows PowerShell 5.1 (PowerShell 7 added them), so `-WhatIf:$false` throws there. Set `$WhatIfPreference = $false` in the function instead. `pwsh` on the Mac does not catch this; only a run on Windows does.
- Started with `powershell.exe -File`, the script's scope is the global scope, so Windows' own script modules (CIM cmdlets, `Get-SmbShare`, `Get-NetAdapter`) see the script's `$WhatIfPreference` and print "What if:" lines for their internals. A function-local `$WhatIfPreference = $false` does not reach them; `$script:WhatIfPreference = $false`, put back in a `finally`, does (`Invoke-ReportCollection`).
- An empty `List[T]` is false in `if ($list)`, and a hashtable's keys hide its properties: with a `Count` key, write `$h['Count']`.
- The comma operator does not work inside a method call's parentheses. Build the object first, then `.Add($object)`.
- `@($null)` has one element; `@(& { })` has none.
- PSScriptAnalyzer does not see a parameter that is only used inside a script block held in a variable, and reports it as unused.
- A closed `<details>` is missing from a page's `innerText`. Check a report in the browser with `textContent`.
- PowerShell variables ignore case: a local `$value` is the parameter `$Value`, and assigning to it converts or overwrites the parameter (a typed `[object[]]$Value` made a number an array). Never name a local like a parameter of the same function.
- A native program's error output goes into the transcript as a PowerShell error with this script's line number, also when it is redirected to `$null`. Where the report's log would show that, use the .NET or Windows interface instead (the event logs: `EventLogSession`).
- `Invoke-Expression` gives the text it runs no arguments, also inside a function or block that has some. The launcher takes options only as a script block.
- `[IO.File]::ReadLines` keeps the file open until the last line was read, so a `Select-Object -First` leaves it locked. Read a file that is replaced a moment later with `ReadAllText`.
- An SVG element's `className` is not a string, in any browser. The page's script asks for classes with `getAttribute('class')`.
- The console window is hidden while the window is up. Under Windows Terminal the console is a pseudo window, so its root owner is minimised instead (`Set-ConsoleWindowVisible`).

## Learned rules
- Make the project support all Windows versions, including Server, Workstation, and variants; detect the platform at script initialization.
<!-- end claude-reflect -->
