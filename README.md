# Win-Maint

Maintenance for any Windows machine, workstation or server, in one PowerShell script: it repairs the
component store from a verified Windows image, checks the volumes, cleans up, installs Windows
updates, writes a report about the run and the machine, and restarts.

Started at a desktop it opens its own window with progress bars and a live log. Everywhere else
(remote sessions, scheduled tasks, Server Core) it runs in the console.

![The Win-Maint window after a preview run](docs/window.png)

## Run it

> **A run changes the machine and restarts it.** It deletes temp files, caches, old logs and
> user profiles that have not been used for a long time, clears the event logs after archiving
> them, installs updates and then restarts. It counts down for 15 seconds first, and the window
> has a **Pause** button and a tick box for every step. To see what it would do without changing
> anything, use `-WhatIf` (below).

In PowerShell, on the machine:

```powershell
irm daviddandrews.github.io/win | iex
```

That line asks for administrator rights (the usual Windows prompt), puts Win-Maint in
`C:\Win-Maint`, checks the download against its SHA256, puts a **Win-Maint** shortcut on the
desktop and starts it. Win-Maint stays on the machine: the shortcut starts it again, as
administrator, without the web. There is no batch file any more; the shortcut starts Windows
PowerShell with the script, and the script asks for admin rights itself when it has none.

`C:\Win-Maint` gets permissions of its own: administrators and the system have full access,
everyone else may read. A folder made in the root of the system drive otherwise lets every
signed-in user change what is in it, and whoever can change a script that runs as administrator
can do anything as administrator (see "Who can change the folder" below).

Run the line again to **upgrade**: a Win-Maint that is older than the published one is replaced,
a newer one is kept, and nothing is replaced unless the whole download arrived and matched. The
version before Win-Maint (a script in `C:\SVC` named for its Windows, `PS-FixW11.ps1`,
`PS-FixW10.ps1`, `PS-FixW2022.ps1` and so on, with its **Maintenance** shortcut) is removed where
it is found, once the new one is in place, and with it the Windows ISO it kept there
(`W11PRO-25H2.ISO` and the like), which Win-Maint does not use. The folder `C:\SVC` itself stays,
with whatever else is in it.

A line that ends in `| iex` cannot take options (PowerShell gives a text that is run that way no
arguments). To give some, run the same text as a script block:

```powershell
& ([scriptblock]::Create((irm daviddandrews.github.io/win))) -WhatIf
```

The launcher's own options are `-InstallOnly`, `-Folder <path>`, `-NoDesktopLink`, `-KeepOld` and
`-Source <address>`; everything else is passed on to Win-Maint.

If `daviddandrews.github.io` cannot be reached, this address has the same launcher:

```powershell
irm https://raw.githubusercontent.com/DavidDAndrews/win/main/Get-WinMaint.ps1 | iex
```

Windows 8.1, Server 2012 R2 and Server 2016 do not use TLS 1.2 by themselves. Switch it on first,
in the same PowerShell window:

```powershell
[Net.ServicePointManager]::SecurityProtocol = 'Tls12'
```

Without the launcher, copy `Win-Maint.ps1` to `C:\Win-Maint` and start it:

```powershell
powershell -ExecutionPolicy Bypass -File C:\Win-Maint\Win-Maint.ps1
```

```powershell
.\Win-Maint.ps1 -WhatIf                # show what it would do; changes nothing
.\Win-Maint.ps1 -NoGui -NoRestart      # console, no restart at the end
.\Win-Maint.ps1 -SetAiKey              # store an AI provider's API key for the report (see below)
.\Win-Maint.ps1 -NoUpdateCheck         # don't ask GitHub for a newer version first (see below)
.\Win-Maint.ps1 -AutoUpdate            # install a newer version without asking, then run it
Get-Help .\Win-Maint.ps1 -Full         # every option
```

It needs Windows PowerShell 5.1, which Windows 10, Windows 11 and Server 2016 and later already
have. On Windows 7, 8.1 and Server 2008 R2, 2012 and 2012 R2, install Windows Management
Framework 5.1 first (the launcher and PowerShell itself say so if it is missing).

### The check for a newer version

Before anything else, Win-Maint asks its home on GitHub whether a newer version is published:
one small request for the kit list at `daviddandrews.github.io/win` and one at
`raw.githubusercontent.com/DavidDAndrews/win`, both at the same time. The requests carry
Win-Maint's version and nothing about the machine.

- **This is the newest version**: one line says so, and the run starts.
- **A newer version is published**: Win-Maint says which one, lists what is new in it and asks
  whether to install it now. In the window that is a dialog with **Update now**, **Not now** and
  **Skip this version**; in the console it is a question answered with `Y`, `N` or `S`.
  - **Update now** downloads the new script, checks it against the SHA256 in the kit list, puts
    it in place of the installed one and starts it with the same options. Nothing is replaced
    unless the whole download arrived and matched. The script it replaces is kept beside it
    (`Win-Maint.ps1.old`) until the new one has started; a new version that does not start is
    taken away again, and the run goes on with the one that was installed.
  - **Not now**, or no answer within 60 seconds, runs the installed version.
  - **Skip this version** does the same and does not offer that version again on this machine;
    the next one is offered as usual.
- **GitHub cannot be reached** (no internet connection, a firewall, a proxy that says no):
  Win-Maint says that its repository on GitHub cannot be reached, with the reason for each
  address, and goes on with the installed version. It waits six seconds at most.

**The kit list is signed.** The script holds the public half of Win-Maint's signing key and
takes a kit list only when its signature fits; the list names each file's size and SHA256. So a
web address that answers in GitHub's place, or a changed copy of the repository, cannot hand a
machine another script: a list that is unsigned or signed with another key is not used, the run
says so and goes on with the installed version.

Nobody is asked where nobody is there to answer. A scheduled task, a remote PowerShell session
and a run with `-NoCountdown` say that a newer version is published and run the installed one,
and so does a preview at the console (`-WhatIf`), which changes nothing. `-AutoUpdate` is for
those runs: it installs a newer version without a question (a version that was skipped too) and
goes on with it. What the check found is in the run's log, and a newer version or an unreachable
GitHub is also under **Notes from the run** in the report, so it is seen afterwards.

`-NoUpdateCheck` leaves the check out. `-UpdateSource <address>` asks another address in place
of GitHub: a folder on a web server that holds a signed `Win-Maint.kit.json` and `Win-Maint.ps1`,
over `https`, or over `http` on the machine itself (several addresses are separated by `|`). A
copy of the script under another name than `Win-Maint.ps1` is told about a newer version and is
not replaced. A Win-Maint that the launcher has just installed or checked does not ask again.

## The window

- **Steps** on the left: untick the ones you don't want. The cleanup step has its own five
  options (**Shadow copies** is the one that starts unticked), the volume check has one, **Disk
  check at restart**, and Windows Update has one, **Repair Windows Update first** (both below).
  The ticks show how far the run is, with the time each step took.
- **Progress** at the top: the bar for the current activity (hash check, download, DISM, SFC,
  volume check) and the bar for the whole run.
- **Log** on the right: the same text the console run prints. It follows the output until you
  scroll up.
- The run **starts by itself after 15 seconds**. **Pause** holds the countdown and **Resume**
  goes on with it from where it stopped; changing an option pauses it too. **Start now** starts
  at once.
- **Preview only** runs everything as `-WhatIf`: it lists what would happen and changes nothing.
- When a **newer version** is published, a dialog asks before the window opens: what is new,
  and **Update now**, **Not now** or **Skip this version** (see "The check for a newer version"
  above). The line under the title says what the check found: the newest, a newer version is
  published, updated a moment ago, or not checked.
- **Stop** ends the run and whatever it started (DISM, SFC, Disk Cleanup), after a question.
- A finished run **restarts the machine after 30 seconds**. "Cancel restart" stops that.
- **Open the report when done** shows the run's report in the browser when the run ends. If the
  machine restarts first, the report opens at the next sign-in instead. **Open report** shows
  the report of this run, or of the last run before it, at any time.
- **Delete all earlier logs**, the first step, in red and unticked: it is the one step that
  is off unless you tick it. It removes everything Win-Maint kept of its earlier runs in the
  work folder's `Logs` folder (their reports, the event logs they saved before they cleared
  them, their DISM and CBS logs), for a clean start without that history. A tick is answered
  with a warning that says so, how many runs and how much are there, and that they cannot be
  brought back; **Cancel** takes the tick away. The log and the report of the run itself are
  kept, a preview only says what would be deleted, and after a run the box is unticked again.
  A log that something holds open stays: the step then says how much really went and what
  was left, ends as a warning, and the next run with the step deletes the rest.
  On the command line it is `-DeleteOldLogs`.
- **Describe events with AI**, under the Report step, has an AI provider describe the events the
  report lists. It can be ticked once a key is stored: **AI key** beside it opens a dialog to
  choose the provider, type its API key, test it and store it (see "Event descriptions from an
  AI provider" below).

## What it does

| Step | What happens | Switch to skip it |
|---|---|---|
| Component store repair | Looks for damage with `DISM /ScanHealth`. Only if it finds some: finds a repair image for this machine (the work folder, then Microsoft, then the ISO share; see below), runs `DISM /RestoreHealth` with it as the only source and falls back to Windows Update if that isn't enough. Then `sfc /scannow` | `-SkipRepair` |
| Volume check | A full check (`chkdsk /f`) of every fixed volume: at once if nothing is using it, otherwise at the next restart, before Windows starts (see below) | `-SkipVolumeRepair`, or `-SkipBootCheck` to only scan |
| Cleanup | Archives and clears the event logs (a log Windows lets nobody clear is named and left); deletes temp files, caches, dumps, old logs, the Windows Update download cache (after the updates; it stays while a downloaded update waits to be installed or for a restart), the recycle bins of every account (on every fixed volume; what the account of the run may not delete stays and is named) and user profiles unused for 30 days. Nothing is deleted that a link leads to (a junction, a symbolic link, a mounted folder): a link among what is deleted goes as the link, and a folder that is a link, or that a link is on the way to, is named and left. VSS shadow copies (restore points, previous versions of files) are kept unless `-DeleteShadowCopies` is given | `-SkipCleanup`, or one of `-SkipEventLogs`, `-SkipProfileCleanup`, `-SkipBrowserCache`, `-SkipRecycleBin` |
| Windows Update | Downloads and installs the updates Windows offers, through Windows' own update interface, and shows how far each update is (see below). Then has Windows check for updates itself, so that its page in Settings does not go on listing what is installed. Repairs Windows Update first when asked to (`-RepairWindowsUpdate`), and without being asked when it is found not to be working (see below) | `-SkipWindowsUpdate` |
| Disk Cleanup | Runs `cleanmgr` with a fixed set of handlers (not the recycle bin: the Cleanup step empties it, and a handler that is not in the set is switched off for the run). A Disk Cleanup window that stops doing anything is given the focus, as a click on it would, and stopped if it stays idle for 8 minutes; the run goes on either way | `-SkipCleanMgr` |
| Report | Reads the machine for the report: hardware, configuration and metrics, disk use by folder, and the events since the event logs were last cleared. With a stored API key it also asks an AI provider to describe the events (see below). It changes nothing on the machine, so it runs in a preview too | `-SkipReport`; `-NoAiLookup` for the AI part |
| Summary, report and restart | Status and time of each step, disk space before and after; the report is written and shown (see below); then a restart | `-NoRestart`, `-NoReportOpen` |

A step that fails doesn't stop the run; the summary and the report show it. `-WhatIf` works for
every step.

The first step in the window, **Delete all earlier logs**, is not in this list because it is
off unless it is asked for (`-DeleteOldLogs`, or its tick box): it then runs before the others
and deletes the logs of all earlier runs from the work folder's `Logs` folder.

### The disk check at restart

By default the volume check gives every fixed volume (NTFS, FAT, FAT32, exFAT) a full check:

- A volume that is **in use**, which the Windows volume always is, is scheduled for the next
  restart. Windows checks it before it starts ("Scanning and repairing drive"), so that restart
  takes longer: seconds on a small SSD, a long time on a large or slow disk. Nothing is
  dismounted while programs have files open on it.
- A volume **nothing is using** is checked during the run, and the log shows what chkdsk found.

Where a long restart is unwelcome, untick **Disk check at restart** in the window or give
`-SkipBootCheck`. The NTFS volumes are then scanned while Windows runs, and a repair is
scheduled only for a volume where the scan finds something. With `-NoRestart` the scheduled
check waits for whenever the machine is next restarted.

### Windows Update progress

The updates that were found are listed by number and title. Windows only knows how much of an
update a machine needs once the download runs (beforehand it names the most it could be, which
for a cumulative update is tens of GB), so the sizes come after the downloads: a second list
shows what each one really was. An update that was on the machine before the run is listed as
**already downloaded**.

Updates are downloaded and installed one after the other, and the window's bar is the update
that is being worked on: its title, which one of how many it is, and its own percentage (for a
download also how much of it has arrived). In a console window the same is a line that is
redrawn, and the log gets a line when an update begins and one every two minutes while it
lasts.

A large update can stand at one figure for a long time. After a minute without a change the
line says for how long, and whether Windows is still working on it: Win-Maint looks at the
programs that install updates (Windows' servicing, the installer, and whatever the update
services start) and says **Windows is still working on it** while they use the processor, and
**no sign of work** when they do not. It never ends an update itself.

Windows Update calls a large update installed long before Windows has finished with it, and
gives no percentage for that last part. Win-Maint then says **finishing**, with the time it has
taken so far, in place of a figure that stands at 100%.

Updates are found, downloaded and installed through Windows' own update interface, which every
Windows has. The PSWindowsUpdate module, which earlier versions fetched from the PowerShell
Gallery, is no longer needed. Windows Update does not install anything for a remote PowerShell
session; start Win-Maint at the machine, over Remote Desktop, or from a scheduled task.

### Windows Update repair

The repair is Microsoft's own reset procedure ("Reset Windows Update components manually", and the
`Windows_WUA_Update_Reset.ps1` script in Azure/azure-support-scripts): stop the update services,
delete the BITS queue files, set the `SoftwareDistribution` and `catroot2` folders aside so that
Windows builds new ones, register the update libraries again and start the services. The folders
that were set aside are kept for 7 days as `SoftwareDistribution.WinMaint.bak` and
`catroot2.WinMaint.bak`; a later cleanup step deletes them.

It runs when you ask for it (**Repair Windows Update first** in the window, off by default, or
`-RepairWindowsUpdate`), and by itself, once per run, when Windows Update is found not to be
working: a service it needs is disabled, its last three installations failed with an error of
Windows Update's own, or looking for or installing updates fails with such an error. Errors that a
reset would not mend (network, a restart that is due, policy, disk space, a damaged component
store, the update's own installer) are reported with what they mean and are not reset away. Left
out on purpose, because they change more than Windows Update: `netsh winsock reset`, the WinHTTP
proxy, the services' security descriptors and the update policy keys.

## The report

Every run, a preview too, ends with one HTML file,
`C:\Win-Maint\Logs\<date_time>\Win-Maint-Report.html`. It needs no other file and no network, and
it prints. It opens in the browser when the run ends; when the run ends in a restart, it opens
at the next sign-in instead (`-NoReportOpen` turns both off).

- **Summary**: tiles with the result, the time, the steps, the problems and the space gained; a
  ring chart of the problems by how serious they are, bars for the time each step took and for
  how full each drive is; then the steps with their status, free space before and after, and how
  the run was started.
- **Problems**: what needs a look, most serious first, from three places: steps that failed or
  warned, findings about the machine (a full drive, a disk that reports a failure, protection
  that is off, a restart that is due, devices without a driver, services that should run and
  don't), and serious events of the last 30 days. Each problem says what happened and then, in
  this order: **What it means** (a plain paragraph, then the technical ones: the component, the
  codes, the usual causes), **Recommendations** (what the documentation and the forums advise,
  and what not to do) and **What to do** (numbered actions, with the commands in boxes that
  have a **Copy** button and say where they belong: PowerShell, Command Prompt or an SSH
  session).
- **Ask AI**: every problem and every event has a row with a box to choose the assistant
  (Claude, ChatGPT, Copilot, Perplexity or Google's AI search) and one **Ask** button. One click
  opens that assistant in the browser with the question already written, under the account the
  browser is signed in to; the choice is remembered for every row and every later report. The
  computer, user and domain names and the serial number are replaced first. **Copy the
  question** and **Show the question** give the same text, and **Search the web** and
  **Microsoft Learn** look the event up without an AI. Nothing goes out through these buttons
  until one is clicked.
- **Disk use**: all drives on one scale, then for every fixed drive how full it is, a ring chart
  of its folders, the biggest folders one level down and the space each user profile takes.
- **Machine**, in tabs. **Overview** shows the machine in a few tiles and charts: protection at a
  glance (Defender, firewall, UAC, encryption, Secure Boot, TPM, activation and more, each with
  its state in colour), the load, the services, updates per month, the biggest processes and the
  programs by publisher. The other tabs hold the detail: **Hardware** (computer, firmware,
  processors, memory modules, disks with their health counters, volumes, graphics, monitors,
  power, devices and drivers), **Windows** (version, updates, features), **Security and users**,
  **Network** (adapters, shares, printers), **Activity** (load, processes, services) and
  **Software** (programs, start-up programs, scheduled tasks). **Everything** shows all of them
  on one page.
- **Event history**: the critical, error and warning events since Win-Maint last cleared the
  event logs: totals, a chart of the events over time, the sources and the logs with the most
  events, and the events grouped by kind with how often, first and last time, and a description.
  What a clearing took out of the logs is not listed again: a run that clears the logs lists
  only what was logged after it cleared them, and a later report goes on from the newest
  clearing. The logs are saved before they are cleared, the archives stay on disk, and
  `-ReportAllEvents` lists the events of all of them again. What Windows wrote about Win-Maint itself is left out: PowerShell's record of the
  script's text and commands and of the Windows modules it loads, and what a run asked WMI
  that the machine has no answer for.
  More than 340 events (by source and ID) that are common on Windows machines have a
  description, 131 of them in all, built into the script so that they are there offline: what
  the event means, the technical detail, recommendations and what to do. Every other event gets the general description, with the
  commands to read that event on the machine, and the Ask AI row. With an API key stored, an
  AI provider describes the events as well, when the report is written (below). The list can be
  filtered by level and text and put in order of seriousness, date, count or source.
  The usually harmless events are counted apart. Windows writes many events in the normal
  course of its work, and one of them repeated two thousand times makes a healthy machine look
  bad. So the figures for **Critical**, **Errors** and **Warnings** count the events to look
  at, each says under it how many usually harmless ones there are besides, and
  **Usually harmless** adds those up. An event is usually harmless when its built-in
  description says so, or, for an event that has none, when the AI provider's description
  does. Nothing is hidden: the harmless events are in the list, after the others and in grey,
  the **Show** box picks all events, those to look at or the harmless ones, the bars of the
  sources and the logs draw them in grey, and the Report step says in the log how many events
  and kinds of event are to look at.
- **Log**: everything the run wrote, step by step, in the colours of the console.

Every card is a way in. The badge at the top (**Needs attention**, for one), the tiles of the
Summary (**Result**, **Steps**, **Problems**, **Disk space** and the others), the lines and the slices of the
problem chart (**Critical**, **Errors**, **Warnings**, **Notes**), the bars of the steps and the
drives, the tiles and the rows of the Machine overview and the tiles and bars of the Event
history take the reader to what they count: the problem list showing only that level, the event
list showing only that level, source or log, the table with its filter set, or the tab and the
part of the page. The problem list has the same choice as a row of buttons above it (**All**,
**Critical**, **Errors**, **Warnings**, **Notes**).

The tables work like a small pivot table: click a column heading to sort by it, pick a column
under **Group by** to fold the rows into groups (each with its count, a bar and the total of its
sizes), and type in the filter box of a long table to narrow it. Values that say how something
is are coloured labels (green as it should be, yellow and red for what needs a look, grey for
off), and percentages have a small bar. Every field, column and chart has a plain description
that shows when the mouse is held on it. The page is 90% of the browser window wide at every
window size. It opens light; the **Dark mode** button at the top right switches to the dark
colours and back, and the browser remembers the choice. It prints light with everything open,
and also works in Internet Explorer 11.
With `-SkipReport` the report is still written, with the summary, the run's problems and the
log only. To get only the report, without changing anything:

```powershell
.\Win-Maint.ps1 -NoGui -SkipRepair -SkipVolumeRepair -SkipCleanup -SkipWindowsUpdate -SkipCleanMgr -NoRestart
```

### Event descriptions from an AI provider

The built-in descriptions cover the common events. For the others, and for a description that
is written for the event as it happened on this machine, the Report step can ask an AI provider
while it writes the report. It does that when an API key is stored:

```powershell
.\Win-Maint.ps1 -SetAiKey
```

It asks for the provider (Claude, ChatGPT, Gemini, or **Other**: any service that speaks the
OpenAI chat format, by its address), for the key, which is typed unseen, and for the model;
checks the key with the provider; stores it and ends. In the window the same is **AI key**,
beside **Describe events with AI**. From then on a run, a preview too, sends the events to that
provider and puts the answer into the report: under each event, in a box of its own marked
**Looked up with ...**, what it means, the technical detail, recommendations and the actions
with their commands. An event that has a built-in description keeps it, with the AI's text under
it; an event without one gets the AI's title in the list. Events the AI describes carry the
mark **AI**, and a line above the list says who was asked and about how many.

- **It needs an API key, not an account password.** A script can call Claude or ChatGPT only
  with an API key from the provider's developer console (platform.claude.com,
  platform.openai.com, aistudio.google.com), and the requests are billed to that key's account.
  The sign-in of claude.ai or chatgpt.com is something else and cannot be used for this. With
  such an account and no key, use the **Ask** button in the report: it opens the assistant in
  the browser, where you are signed in.
- **What is sent.** For each kind of event: the log, the source, the ID, the level, how often it
  happened, the date of the newest one and its text; and the Windows version of the machine.
  Taken out first: the computer name, the name of whoever runs the script, the local account
  names, the domain, the serial number, account numbers (SIDs), e-mail addresses, IP and
  hardware addresses, the folder names under `\Users`, the server of a network path and
  whatever follows the `?` of a web address. What the script cannot know stays: the name of
  another machine written in an event's text, for one. Nothing else of the report is sent.
- **A Claude key for the whole organization needs a workspace.** In the Claude Console an API
  key is scoped either to one workspace or to the whole organization. A key of the first kind
  needs nothing more. One of the second kind is taken only when each request says which
  workspace it is for, so Win-Maint asks for the **Workspace ID**: a box in the **AI key**
  dialog, a question of `-SetAiKey` when the service says the key needs one, or `-AiWorkspace`
  for one run. The ID starts with `wrkspc_` and is in the ID column of the Workspaces page in
  the Console; the name of a workspace is not its ID. Without it the key test says what is
  missing, and a run asks nobody.
- **Where the key is.** In `%ProgramData%\Win-Maint\ai.json`, sealed with Windows' data
  protection for this machine, in a folder only administrators and the system can read. It is
  never written to the report, the log or a command line. `-ForgetAiKey` deletes it (with
  `-AiProvider`, that provider's key only). A key in the environment is used too:
  `ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, `GEMINI_API_KEY`, or `WINMAINT_AI_KEY` for any provider.
- **How much it asks.** At most 120 kinds of event and five minutes in one run. Answers are
  kept for 90 days in `ai-cache.jsonl` in the work folder, so a later run asks only about what
  is new; what did not fit waits for the next run, and the report says so.
- **Options.** `-AiProvider` and `-AiModel` choose another provider or model for one run,
  `-AiEndpoint` another address (it must be `https://`, or `http://` on this machine itself, so
  that a key never crosses a network unprotected), `-AiWorkspace` the workspace of a Claude key
  for the whole organization, `-AiEvents Missing` asks only about the
  events without a built-in description, and `-NoAiLookup` asks nobody in this run.
- **Offline, or without a key**, the report has its built-in descriptions and the Ask AI row,
  and says in a line above the event list why nobody was asked. A provider that cannot be
  reached or does not accept the key costs the run nothing but that.
- **An AI can be wrong.** Its text is kept apart from the built-in description and marked, and
  it is shown as plain text whatever it contains. The event texts go out as data: the provider
  is told that nothing in them is an instruction.

## Which Windows

The script works out what it is running on when it starts, and each step adapts.

| Windows | Component repair | Image downloaded from Microsoft, if the work folder has none |
|---|---|---|
| Windows 11 24H2, 25H2, 26H2 | DISM, then SFC | Install image for the machine's edition, language and architecture |
| Windows 11 21H2, 22H2, 23H2 | DISM, then SFC | Same |
| Windows 10 22H2 (and 2004 to 21H2) | DISM, then SFC | Same |
| Windows 10 and 11 Enterprise LTSC 2019, 2021, 2024, IoT LTSC 2024 | DISM, then SFC | Evaluation ISO (x64) |
| Windows Server 2012 R2, 2016, 2019, 2022, 2025 | DISM, then SFC | Evaluation ISO (x64) |
| Windows 8, 8.1, Server 2012, Server 23H2, Azure Stack HCI, other Windows 10 releases | DISM, then SFC | None: an ISO in the work folder or the share, or Windows Update |
| Windows 7, Server 2008 R2 | SFC only (there is no `DISM /RestoreHealth`) | Not needed |

x64, x86 and ARM64. Server Core, N editions, evaluation editions, multi-session and domain
controllers are recognised. Where a Windows version can't do a step, the step reports itself as
skipped, with the reason.

Tested so far: full runs on Windows 11 26H2 ARM64; preview runs on Windows 11 26H2 x64 and on
Windows Server 2022 (the report on all three, and in Internet Explorer's engine). The other
platforms are covered by the unit tests of the detection logic, not yet by a run on a real
machine.

## Where the repair image comes from

A repair image is needed only when DISM's scan finds damage in the component store. A machine
whose store is healthy looks for none and downloads nothing. When one is needed, it comes from
these places, in this order, and every image is checked against the machine (build, architecture,
installation type) before DISM uses it:

1. **`-IsoPath`**, if you give one (an ISO, or an install `.wim`/`.esd`).
2. **The work folder** (`C:\Win-Maint`): an ISO or install image that is already there and is of
   the machine's own Windows release. Nothing is downloaded. An image the script downloaded must
   still have the size and hash recorded with it; one you copied there yourself gets its SHA1
   recorded on first use. An image of another release of the same code base (a 24H2 image on a
   26H2 machine) is used only when no other place has a closer one; if the script downloaded it
   itself, it is removed once the machine's own image is in the folder beside it. The image in
   use, and any image you put there yourself, always stay for later runs.
3. **Microsoft**, if the work folder has none of the machine's release (`-NoMicrosoftDownload`
   turns this off): the install image Microsoft's Media Creation Tool would fetch, with its
   published SHA256 or SHA1, or the Evaluation Center ISO. For Windows 11 24H2 and later that is
   the current image, which Microsoft builds again with each month's updates; where Microsoft has
   more than one image, the one closest to the machine's update level is taken. The download is
   resumable, shows a progress bar and is hash verified, and the file is kept in the work folder
   for later runs.
4. **The ISO share**, if Microsoft has no image that fits or can't be reached: a OneDrive folder
   shared by link, if you give one with `-IsoShareUrl` (there is none by default). Downloaded and verified the same way.
5. **Windows Update**, if there is no image or DISM can't repair everything from it.

How close the image is to the machine matters: DISM takes a damaged file from an image only when
the image holds that very version of the file, and files change with every monthly update. The
log says what the image is: at the machine's own update level (build 26300.10251 for a machine at
26300.10251), of its release at another update level, or of another release. Whatever the image
does not hold comes from Windows Update.

ISO names the script looks for in the share (in the work folder, a file with one of these names is
tried before any other image there):

| Machine | Name |
|---|---|
| Windows 11 | `W11-<release>.iso`, `W11-<release>-Arm64.iso` (for example `W11-25H2.iso`, `W11-26H2-Arm64.iso`) |
| Windows 10 | `W10-<release>.iso` (for example `W10-22H2.iso`) |
| Enterprise LTSC | `W10-LTSC2021*.iso`, `W11-LTSC2024*.iso`; the release ISO is the fallback |
| Windows Server | `W2012R2*.iso`, `W2016*.iso`, `W2019*.iso`, `W2022*.iso`, `W2025*.iso` |
| Older | `W8.1*.iso`, `W8*.iso`, `W7*.iso` |

## Files it keeps

Everything is under the work folder, `C:\Win-Maint` unless `-WorkFolder` says otherwise:

- `Logs\<date_time>\`: `Win-Maint-Report.html` (the report, with the run's transcript as its Log
  section), the archived event logs, and copies of `CBS.log` and `dism.log` from the repair. A
  run that was stopped has no report; its transcript, `Win-Maint.log`, is there instead.
- The repair image, once a run has needed one, with a `.source.json` record of where it came
  from and its hash.
- `ai-cache.jsonl`, when an AI provider describes the events: its answers, kept for 90 days.
  The API key is not in the work folder: it is in `%ProgramData%\Win-Maint\ai.json`.
- `last-clearing.json`, after a run with `-DeleteOldLogs`: when the event logs were last
  cleared and which processes the runs since then had. The earlier logs are gone by then, and
  the next reports still count the events from that clearing on.
- `pending-undo.jsonl`, only while a step has something to put back (a mounted ISO, the repair
  source policy on WSUS machines, stopped update services). If a run is cut off, the next run, or
  the window after Stop, puts those back.

Outside the work folder, in `%ProgramData%\Win-Maint` (administrators and the system only):
`ai.json`, when an API key is stored, and `update.json`, when a version was skipped at the
question about a newer one.

### Who can change the folder

Win-Maint runs as administrator, so its script and the repair images in its work folder must
not be open to others. `C:\Win-Maint` and a work folder that a run makes itself get permissions
of their own, nothing inherited: full access for administrators and the system, reading for
users. The launcher does this when it installs, and a run does it for a `C:\Win-Maint` that an
earlier version left open (a preview only says so). Any other folder is left as it is: when
others than administrators can change the folder the script is in, or the work folder, the run
says who, in its log and under **Notes from the run** in the report. A folder on a share or on
a FAT volume has no permissions to set and is not looked at.

## Development

The sources are in `src/`: the script is one file, ASCII with CRLF line endings, written for
Windows PowerShell 5.1, and the web launcher is a second one. The files in the root
(`Win-Maint.ps1`, `Get-WinMaint.ps1`, `index.html`, `Win-Maint.kit.json`) are the released kit,
which `irm daviddandrews.github.io/win | iex` downloads. They are built from `src/`, never
edited:

```bash
pwsh -NoProfile -File tools/Build-Kit.ps1
```

`Build-Kit.ps1` signs the kit list with the private half of Win-Maint's signing key, which is
not in this repository (`-KeyFile`, or the `WINMAINT_KIT_KEY` variable), checks the signature
with the public half in the script, and takes what is new in the version from `src/News.txt`.
Without the key it writes nothing.

`CLAUDE.md` has the design notes. Checks that run anywhere PowerShell runs:

```bash
pwsh -NoProfile -File tests/Test-Syntax.ps1
```

```bash
pwsh -NoProfile -File tests/Test-Platform.ps1
```

```bash
pwsh -NoProfile -File tests/Test-Report.ps1 -OutFile sample-report.html
```

```bash
pwsh -NoProfile -File tests/Test-Update.ps1
```

The third one also writes a sample report from made-up data, to look at in a browser. The last
one serves stand-in kits from the machine itself (`tests/Start-KitServer.ps1`) and installs them
into a folder of its own: signed, unsigned and changed kit lists, addresses that hang, and the
putting back of a script. `tests/New-TestKit.ps1` makes a stand-in kit, signed with a key of its
own, for trying the update on a Windows test machine.

`tests/Save-ReportShots.py` and `tests/Test-ReportPage.py` open a report in a headless browser
(Python Playwright): pictures of every section, and the tabs, sorting, grouping, filters, the
drilldowns of the cards and the Ask AI row worked through. `tests/Test-ReportInIE.ps1` does the same in Internet Explorer's engine on a
Windows test machine. `tests/Start-InDesktopSession.ps1`, `tests/Invoke-WindowTest.ps1` and
`tests/Save-WindowShot.ps1` drive the window there and take pictures of it.

(C) 2022-2026 David Andrews. All rights reserved. Use it at your own risk: it is made for
machines you are responsible for, and it changes them.
