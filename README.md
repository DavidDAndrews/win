# Win-Maint

Maintenance for any Windows machine, workstation or server, in one PowerShell script. It repairs
the component store from a verified Windows image, checks the volumes, cleans up, installs
Windows updates, writes a report about the run and the machine, and restarts.

## Run it

In PowerShell, on the machine:

```powershell
irm daviddandrews.github.io/win | iex
```

That line asks for administrator rights (the usual Windows prompt), puts Win-Maint in
`C:\Win-Maint`, checks the download against its SHA256, puts a **Win-Maint** shortcut on the
desktop and starts it. At a desktop Win-Maint opens its own window, with progress bars and a
live log; everywhere else it runs in the console.

> **A run changes the machine and restarts it.** It deletes temp files, caches, old logs and
> user profiles that have not been used for a long time, clears the event logs after archiving
> them, installs updates and then restarts. It counts down for 15 seconds first, and the window
> has a **Pause** button and a tick box for every step. To see what it would do without changing
> anything, use `-WhatIf` (below).

Win-Maint stays on the machine. The desktop shortcut starts it again, as administrator, without
this page and without the web.

## Options

A line that ends in `| iex` cannot take options: PowerShell gives a text that is run that way
no arguments. To give some, run the same text as a script block:

```powershell
& ([scriptblock]::Create((irm daviddandrews.github.io/win))) -WhatIf
```

```powershell
& ([scriptblock]::Create((irm daviddandrews.github.io/win))) -InstallOnly
```

```powershell
& ([scriptblock]::Create((irm daviddandrews.github.io/win))) -NoGui -NoRestart
```

The launcher's own options:

| Option | What it does |
|---|---|
| `-InstallOnly` | Download and check Win-Maint, make the shortcuts, do not start it |
| `-Folder <path>` | Where Win-Maint goes (default `C:\Win-Maint`) |
| `-NoDesktopLink` | No shortcut on the desktop |
| `-KeepOld` | Leave an earlier version in `C:\SVC` where it is |
| `-Source <address>` | Take the kit from another address |

Everything else is passed on to Win-Maint. The ones used most:

| Option | What it does |
|---|---|
| `-WhatIf` | Show what a run would do; change nothing, no restart |
| `-NoGui` | Run in the console, also at a desktop |
| `-NoRestart` | No restart at the end |
| `-SkipRepair`, `-SkipVolumeRepair`, `-SkipCleanup`, `-SkipWindowsUpdate`, `-SkipCleanMgr`, `-SkipReport` | Leave a step out |
| `-SkipBootCheck` | Scan the volumes while Windows runs instead of checking them at the restart |
| `-DeleteShadowCopies` | Also delete restore points and previous versions of files |

Every option, once Win-Maint is on the machine:

```powershell
Get-Help C:\Win-Maint\Win-Maint.ps1 -Full
```

## Upgrading

Run the line again. A Win-Maint on the machine that is older than the one here is replaced; one
that is newer is kept. Nothing is replaced unless the whole download arrived and matched its
SHA256.

The version before Win-Maint (`PS-FixW11.ps1` in `C:\SVC`, with its **Maintenance** shortcut) is
removed where it is found, once the new one is in place: the shortcuts to it and its folder. A
Windows image in that folder is moved to `C:\Win-Maint`, which uses it.

## What a run does

1. **Component store repair.** DISM `/RestoreHealth` from a Windows image that fits the machine
   (build, architecture, edition), downloaded from Microsoft and checked, then SFC.
2. **Volume check.** `chkdsk /f` of every fixed volume: at once where nothing uses the volume,
   otherwise at the restart, before Windows starts.
3. **Cleanup.** Temp files, caches, dumps, old logs, the Windows Update download cache, recycle
   bins and unused profiles. Event logs are archived, then cleared.
4. **Windows Update.** Searches and installs. If Windows Update itself is not working, it is
   reset first, the way Microsoft describes.
5. **Disk Cleanup.** Windows' own Disk Cleanup, for what only it can remove.
6. **Report.** `Win-Maint-Report.html` in `C:\Win-Maint\Logs`: what the run did, what it found,
   the machine's hardware and configuration, disk use and the event history, with plain
   explanations and the steps to take. One page in colour, with charts, tables that sort,
   group and filter, and a light and a dark mode. It opens when the run ends, or at the next
   sign-in when the machine restarted.

A step that a Windows version cannot do is reported as skipped, with the reason. A step that
fails does not stop the run.

## Requirements

- Windows 7 to 11, Windows Server 2008 R2 to 2025, on x64, x86 or ARM64.
- Windows PowerShell 5.1. Windows 10, Windows 11 and Server 2016 and later have it. On older
  versions, install Windows Management Framework 5.1 first; the launcher says so if it is missing.
- Windows 8.1, Server 2012 R2 and Server 2016 do not use TLS 1.2 by themselves. Switch it on
  first, in the same PowerShell window:

  ```powershell
  [Net.ServicePointManager]::SecurityProtocol = 'Tls12'
  ```

- If `daviddandrews.github.io` cannot be reached, this address has the same launcher:

  ```powershell
  irm https://raw.githubusercontent.com/DavidDAndrews/win/main/Get-WinMaint.ps1 | iex
  ```

## Files

| File | What it is |
|---|---|
| `Get-WinMaint.ps1`, `index.html` | The launcher (the same text twice; `index.html` is what the short address serves) |
| `Win-Maint.ps1` | The script |
| `Win-Maint.kit.json` | The version, and the size and SHA256 the launcher checks the script against |

(C) 2022-2026 David Andrews. All rights reserved. Use it at your own risk: it is made for
machines you are responsible for, and it changes them.
