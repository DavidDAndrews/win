#Requires -Version 5.1
<#
.SYNOPSIS
    Win-Maint: maintenance for any Windows machine, workstation or server. Component store
    repair from a verified Windows image, volume checks, cleanup, Windows Update and a restart.

.DESCRIPTION
    Started by a person at a desktop, the script opens its own window: choose the steps, follow
    the progress bars and the log, cancel the restart if you need to. Everywhere else (remote
    sessions, scheduled tasks, Server Core, redirected output, or with -NoGui) it runs in the
    console. It needs admin rights and re-launches itself elevated if it doesn't have them.

    The platform is worked out at start-up: Windows 7 to 11, Windows Server 2008 R2 to 2025,
    LTSC, IoT, Server Core and Azure Stack HCI, on x64, x86 and ARM64. Each step adapts to what
    it finds, or reports itself as skipped where that Windows version can't do it.

    Steps (each one can be switched off, and -WhatIf shows what would happen):

      1. Component store repair. Finds a repair image for this machine, in this order:
           a. the work folder: an image already there that fits this machine. Nothing is
              downloaded. A downloaded image must still have the hash recorded with it; one
              copied there by hand gets its SHA1 recorded the first time it is used.
           b. Microsoft, if the work folder has none: the install image (ESD) for this
              machine's edition, language and architecture from the Media Creation Tool
              catalogs (Windows 10 and 11), or the Evaluation Center ISO (Windows Server
              2012 R2 to 2025, Windows 10 and 11 Enterprise LTSC). The download is
              resumable, has a progress bar and is hash verified.
           c. the shared OneDrive ISO folder, if Microsoft has no image that fits or can't
              be reached. Downloaded and verified the same way.
         Every image is opened and checked against this machine (build, architecture,
         installation type) before use. DISM /RestoreHealth then runs with the matching image
         index as the only source. If there is no image, or DISM can't repair everything from
         it, DISM repairs from Windows Update instead. Then SFC.
      2. Volume check. A full check (chkdsk /f) of every fixed volume: at once when nothing is
         using the volume, otherwise, and always for the Windows volume, at the next restart,
         before Windows starts. With -SkipBootCheck the NTFS volumes are only scanned while
         Windows runs, and repaired only where the scan reports something.
      3. Cleanup. Archives and clears event logs, deletes temp files, caches, dumps, old logs,
         the Windows Update download cache, recycle bins and user profiles unused for
         -ProfileAge days. VSS shadow copies (restore points, previous versions of files) are
         kept unless -DeleteShadowCopies asks for them to go.
      4. Windows Update through the PSWindowsUpdate module. Windows Update itself is repaired
         first (Microsoft's reset procedure: services, BITS queue, SoftwareDistribution and
         catroot2, the update libraries) when -RepairWindowsUpdate asks for it, and without
         being asked when it is found not to be working: a service it needs is disabled, it
         does not answer, its last three installations failed, or looking for or installing
         updates fails with an error of Windows Update's own. Network, policy and servicing
         errors are reported, not reset away.
      5. Disk Cleanup (cleanmgr) with a fixed set of handlers.
      6. Report. Reads the machine for the run's report: the hardware, how Windows is set up
         and how it is doing, how the used space of every fixed volume divides among its
         folders, and the critical, error and warning events in the event logs and in every
         archived event log (the archives this script keeps and the ones Windows makes). It
         changes nothing on the machine, so it runs in a preview as well.
      7. Summary, the report, then a restart.

    The report is one HTML file, <WorkFolder>\Logs\<date_time>\Win-Maint-Report.html. It shows
    the result of every step and the problems found in the run, on the machine and in its event
    history, each with a plain explanation, what to do about it, commands in boxes to copy,
    and buttons that put the question to an AI assistant. Then come the disk use with charts,
    the machine's inventory, the event history and the run's log. Every field has a
    description that shows when the mouse is held on it. The report opens in the browser when
    the run ends; when the run ends in a restart, it opens at the next sign-in instead.

    ISO names the script looks for in the share (in the work folder, a file with one of these
    names is tried before any other image there):
      W11-<release>.iso, W11-<release>-Arm64.iso   e.g. W11-25H2.iso, W11-26H2-Arm64.iso
      W10-<release>.iso                            e.g. W10-22H2.iso
      W10-LTSC2021*.iso, W11-LTSC2024*.iso         (Enterprise LTSC; the release ISO is the fallback)
      W2012R2*.iso, W2016*.iso, W2019*.iso, W2022*.iso, W2025*.iso (Windows Server)
      W8.1*.iso, W8*.iso, W7*.iso

    Beside the report, <WorkFolder>\Logs\<date_time>\ keeps the archived event logs and copies
    of CBS.log and dism.log from the repair. The run's transcript is the report's Log section.

.PARAMETER IsoShareUrl
    "Anyone with the link" share of the OneDrive folder that holds the repair ISOs. It is the
    second place an image is downloaded from, after Microsoft. Give '' to leave the share out.

.PARAMETER WorkFolder
    Local folder for the repair images and the logs. Default C:\Win-Maint. An image that is
    already here and fits the machine is used before anything is downloaded.

.PARAMETER IsoPath
    Use this ISO (or install .wim/.esd) instead of looking for one. It is still checked
    against this machine; if it doesn't fit, the work folder, Microsoft and the share are used
    as usual.

.PARAMETER NoMicrosoftDownload
    Don't download an install image from Microsoft: go from the work folder straight to the
    ISO share.

.PARAMETER DaysToDelete
    Temp files last written more than this many days ago are deleted. Default 1.

.PARAMETER ProfileAge
    User profiles not used for this many days are deleted. Default 30.

.PARAMETER IisLogAge
    IIS log files older than this many days are deleted. Default 60.

.PARAMETER SkipRepair
    Skip DISM and SFC (and the image download).

.PARAMETER SkipVolumeRepair
    Skip the volume check.

.PARAMETER SkipBootCheck
    No full disk check, so the next restart is not held up by a disk check before Windows
    starts. The NTFS volumes are scanned while Windows runs instead, and repaired only where
    the scan reports something.

.PARAMETER SkipCleanup
    Skip all of the cleanup step, including the parts that have their own switches below.

.PARAMETER SkipEventLogs
    Don't archive and clear the event logs.

.PARAMETER DeleteShadowCopies
    Also delete all VSS shadow copies in the cleanup step: the restore points and the previous
    versions of files. They are kept unless this switch is given.

.PARAMETER SkipProfileCleanup
    Don't delete old user profiles.

.PARAMETER SkipBrowserCache
    Don't delete users' IE/INet caches, cookies and the Remote Desktop bitmap cache.

.PARAMETER SkipRecycleBin
    Don't empty the recycle bins.

.PARAMETER SkipWindowsUpdate
    Skip Windows Update.

.PARAMETER RepairWindowsUpdate
    Reset Windows Update before looking for updates: stop the update services, delete the BITS
    queue files, set the SoftwareDistribution and catroot2 folders aside so that Windows builds
    new ones, register the update libraries again and start the services. For a machine where
    updates fail or never arrive. Without this switch the same reset is made only when Windows
    Update is found not to be working (see step 4 above).

.PARAMETER SkipCleanMgr
    Skip Disk Cleanup (cleanmgr).

.PARAMETER SkipReport
    Skip the Report step. The report is still written, with the results of the steps, the
    problems of the run and its log, but without the machine's inventory, the disk use by
    folder and the event history.

.PARAMETER NoReportOpen
    Don't open the report in the browser when the run ends, or at the next sign-in after a
    restart. It is still written.

.PARAMETER NoRestart
    Don't restart at the end.

.PARAMETER NoCountdown
    Start at once, without the 15-second countdown (for unattended runs).

.PARAMETER Silent
    No beeps or tunes.

.PARAMETER NoGui
    Run in the console even where the window could be shown.

.EXAMPLE
    .\Win-Maint.ps1
    At a desktop: opens the window, which starts after 15 seconds unless you pause the countdown
    or change an option.
    Elsewhere: full maintenance in the console with a restart at the end.

.EXAMPLE
    .\Win-Maint.ps1 -WhatIf
    Shows the image it would use and everything it would delete, without changing anything.

.EXAMPLE
    .\Win-Maint.ps1 -NoGui -DeleteShadowCopies -SkipProfileCleanup -NoRestart

.EXAMPLE
    .\Win-Maint.ps1 -NoGui -SkipRepair -SkipVolumeRepair -SkipCleanup -SkipWindowsUpdate -SkipCleanMgr -NoRestart
    Only the report: reads the machine, writes Win-Maint-Report.html and opens it. Nothing is
    changed.

.NOTES
    Author: David Andrews (C) 2022-2026. All rights reserved.
#>
[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium',
    HelpUri = 'https://github.com/DavidDAndrews/win')]
param(
    [string]$IsoShareUrl = '',
    [string]$WorkFolder = "$env:SystemDrive\Win-Maint",
    [string]$IsoPath,
    [switch]$NoMicrosoftDownload,
    [ValidateRange(0, 3650)][int]$DaysToDelete = 1,
    [ValidateRange(1, 3650)][int]$ProfileAge = 30,
    [ValidateRange(1, 3650)][int]$IisLogAge = 60,
    [switch]$SkipRepair,
    [switch]$SkipVolumeRepair,
    [switch]$SkipBootCheck,
    [switch]$SkipCleanup,
    [switch]$SkipEventLogs,
    [switch]$DeleteShadowCopies,
    [switch]$SkipProfileCleanup,
    [switch]$SkipBrowserCache,
    [switch]$SkipRecycleBin,
    [switch]$SkipWindowsUpdate,
    [switch]$RepairWindowsUpdate,
    [switch]$SkipCleanMgr,
    [switch]$SkipReport,
    [switch]$NoReportOpen,
    [switch]$NoRestart,
    [switch]$NoCountdown,
    [switch]$Silent,
    [switch]$NoGui,
    # Internal: set by the window when it runs this script as its engine (see "Window" below)
    [Parameter(DontShow = $true)][switch]$UiEvents,
    # Internal: the window will restart the machine after this run (the engine itself never does)
    [Parameter(DontShow = $true)][switch]$UiRestart,
    # From the time when shadow copies were deleted unless this was given. They are kept by
    # default now (-DeleteShadowCopies deletes them); the switch still keeps them, so command
    # lines that have it go on working.
    [Parameter(DontShow = $true)][switch]$SkipShadowCopies
)

#region Start-up: Windows only, elevate
if ($env:OS -ne 'Windows_NT') {
    throw 'Win-Maint runs only on Windows.'
}
# The parameters as given, for the elevated relaunch and for the window's engine
$BoundParameters = $PSBoundParameters

$currentPrincipal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $currentPrincipal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host 'Restarting the script as administrator...' -ForegroundColor Yellow
    $relaunch = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"{0}"' -f $PSCommandPath))
    foreach ($bound in $BoundParameters.GetEnumerator()) {
        if ($bound.Value -is [System.Management.Automation.SwitchParameter]) {
            if ($bound.Value.IsPresent) { $relaunch += ('-{0}' -f $bound.Key) }
        }
        else {
            $relaunch += ('-{0}' -f $bound.Key)
            $relaunch += ('"{0}"' -f $bound.Value)
        }
    }
    Start-Process -FilePath (Get-Process -Id $PID).Path -ArgumentList ($relaunch -join ' ') -Verb RunAs
    exit
}
#endregion

#region Settings
$ErrorActionPreference = 'Stop'

# Load the modules up front with -WhatIf off: under -WhatIf their alias set-up otherwise prints a
# "What if: Set Alias" line for every alias when they auto-load.
$requestedWhatIf = $WhatIfPreference
$WhatIfPreference = $false
foreach ($module in 'CimCmdlets', 'Storage', 'Dism', 'Microsoft.PowerShell.Management', 'PSWindowsUpdate') {
    Import-Module -Name $module -ErrorAction SilentlyContinue
}
$WhatIfPreference = $requestedWhatIf

if ($UiEvents) {
    # Running as the window's engine: output goes down a pipe as UTF-8, and progress goes as
    # ##WM| marker lines (see Send-UiEvent) instead of Write-Progress
    try { [Console]::OutputEncoding = New-Object Text.UTF8Encoding($false) }
    catch { Write-Verbose ('Output encoding not changed: {0}' -f $_.Exception.Message) }
    $ProgressPreference = 'SilentlyContinue'
}
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 }
catch { Write-Verbose ('TLS 1.2 not switched on: {0}' -f $_.Exception.Message) }

$ScriptVersion = '2026.12.05.4'
$UserAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) Win-Maint/' + $ScriptVersion

# The steps, in the order they run. Key names the step's controls in the window, Skip is the
# switch that turns it off, About is the line under its name in the window.
$StepDefinitions = @(
    @{ Key = 'Repair'; Name = 'Component store repair'; Skip = 'SkipRepair'
        About = 'DISM from a verified Windows image, then SFC'
        Action = { param($p) Invoke-ComponentRepair -Platform $p }
    }
    @{ Key = 'Volume'; Name = 'Volume check'; Skip = 'SkipVolumeRepair'
        About = 'Checks every fixed volume, repairs what it finds'
        Action = { Invoke-VolumeRepair }
    }
    @{ Key = 'Cleanup'; Name = 'Cleanup'; Skip = 'SkipCleanup'
        About = 'Temp files, caches, dumps and old logs'
        Action = { Invoke-Cleanup }
    }
    @{ Key = 'Update'; Name = 'Windows Update'; Skip = 'SkipWindowsUpdate'
        About = 'Installs the updates Windows offers'
        Action = { Invoke-WindowsUpdate }
    }
    @{ Key = 'CleanMgr'; Name = 'Disk Cleanup'; Skip = 'SkipCleanMgr'
        About = 'cleanmgr with a fixed set of handlers'
        Action = { Invoke-CleanMgr }
    }
    @{ Key = 'Report'; Name = 'Report'; Skip = 'SkipReport'
        About = 'Machine inventory, disk use by folder, event history'
        Action = { param($p) Invoke-ReportCollection -Platform $p }
    }
)

# Where Microsoft offers a repair image for a platform: the first place an image is downloaded
# from when the work folder has none that fits (see Get-RepairSourceOrder).
# A source fits a machine of the same family whose servicing range holds Build (see
# Resolve-PlatformProfile: the 26100 images also repair 25H2 and 26H2).
#   Catalog: a Media Creation Tool catalog (products.cab). It lists the install ESD for every
#            edition, language and architecture with its size, SHA1 and download URL.
#   Iso:     an Evaluation Center ISO (x64, en-us). No hash is published for these, so the SHA1
#            is recorded after the first download and checked on later runs.
$MicrosoftSources = @(
    @{ Family = 'Windows 11'; Build = 26100; Kind = 'Catalog'; Url = 'https://go.microsoft.com/fwlink/?LinkId=2156292' }
    @{ Family = 'Windows 11'; Build = 22631; Kind = 'Catalog'; Url = 'https://download.microsoft.com/download/6/2/b/62b47bc5-1b28-4bfa-9422-e7a098d326d4/products_win11_20231208.cab' }
    @{ Family = 'Windows 11'; Build = 22621; Kind = 'Catalog'; Url = 'https://download.microsoft.com/download/b/1/9/b19bd7fd-78c4-4f88-8c40-3e52aee143c2/products_win11_20230510.cab.cab' }
    @{ Family = 'Windows 11'; Build = 22000; Kind = 'Catalog'; Url = 'https://download.microsoft.com/download/1/b/4/1b4e06e2-767a-4c9a-9899-230fe94ba530/products_Win11_20211115.cab' }
    @{ Family = 'Windows 10'; Build = 19045; Kind = 'Catalog'; Url = 'https://go.microsoft.com/fwlink/?LinkId=841361' }
    @{ Family = 'Windows 11'; Build = 26100; Kind = 'Iso'; Ltsc = $true; Url = 'https://go.microsoft.com/fwlink/?linkid=2289029&clcid=0x409&culture=en-us&country=us' }
    @{ Family = 'Windows 11'; Build = 26100; Kind = 'Iso'; Ltsc = $true; Iot = $true; Url = 'https://go.microsoft.com/fwlink/?linkid=2270353&clcid=0x409&culture=en-us&country=us' }
    @{ Family = 'Windows 10'; Build = 19044; Kind = 'Iso'; Ltsc = $true; Url = 'https://go.microsoft.com/fwlink/p/?LinkID=2195404&clcid=0x409&culture=en-us&country=US' }
    @{ Family = 'Windows 10'; Build = 17763; Kind = 'Iso'; Ltsc = $true; Url = 'https://software-download.microsoft.com/download/pr/17763.107.101029-1455.rs5_release_svc_refresh_CLIENT_LTSC_EVAL_x64FRE_en-us.iso' }
    @{ Family = 'Server 2025'; Build = 26100; Kind = 'Iso'; Url = 'https://go.microsoft.com/fwlink/?linkid=2293312&clcid=0x409&culture=en-us&country=us' }
    @{ Family = 'Server 2022'; Build = 20348; Kind = 'Iso'; Url = 'https://go.microsoft.com/fwlink/p/?LinkID=2195280&clcid=0x409&culture=en-us&country=US' }
    @{ Family = 'Server 2019'; Build = 17763; Kind = 'Iso'; Url = 'https://go.microsoft.com/fwlink/p/?LinkID=2195167&clcid=0x409&culture=en-us&country=US' }
    @{ Family = 'Server 2016'; Build = 14393; Kind = 'Iso'; Url = 'https://go.microsoft.com/fwlink/p/?LinkID=2195174&clcid=0x409&culture=en-us&country=US' }
    @{ Family = 'Server 2012 R2'; Build = 9600; Kind = 'Iso'; Url = 'https://go.microsoft.com/fwlink/p/?LinkID=2195443&clcid=0x409&culture=en-us&country=US' }
)
# What the places of Get-RepairSourceOrder are called in the output
$RepairSourceNames = @{ Given = '-IsoPath'; Local = 'the work folder'; Microsoft = 'Microsoft'; Share = 'the ISO share' }
$DownloadPlanned = $null
$Cmdlet = $PSCmdlet
$StepResults = New-Object System.Collections.Generic.List[object]
$StepStatus = $null
$StepNote = ''
# What the run records for its report (see #region Report)
$ReportMarks = @{}             # coloured log lines (text -> colour), so the report's log keeps them
$ReportProblems = New-Object System.Collections.Generic.List[object]
$ReportNotices = New-Object System.Collections.Generic.List[object]
$ReportNotes = New-Object System.Collections.Generic.List[string]
$ReportStep = ''               # the step that is running
$ReportData = @{}              # what the Report step collected
$ReportCatalog = $null
$ReportGuides = $null
$ReportTones = $null
$RunStamp = Get-Date -Format 'yyyy-MM-dd_HHmm'
$RunLogFolder = Join-Path $WorkFolder ('Logs\' + $RunStamp)
$PendingUndoFile = Join-Path $WorkFolder 'pending-undo.jsonl'
$UsersRoot = Join-Path $env:SystemDrive 'Users'

# Disk Cleanup handlers turned on for the cleanmgr run (registry StateFlags slot 99). Without
# 'Recycle Bin': the Cleanup step empties the recycle bins itself, and it is the handler
# cleanmgr's window was showing when it stopped until someone clicked it (2026-12-05).
$CleanMgrSlot = 99
# The longest a Disk Cleanup run may take. When it has done nothing at all for
# $CleanMgrWakeSeconds its window is given the focus, again each time it stays idle that
# long; after $CleanMgrIdleMinutes without anything happening it is stopped.
$CleanMgrMinutes = 60
$CleanMgrWakeSeconds = 45
$CleanMgrIdleMinutes = 8
# What counts as Disk Cleanup doing something (Test-CleanMgrBusy): Io, file operations of its
# own per second; HelperCpu, the part of one processor Windows' servicing uses for it; OwnCpu,
# the part of one processor it uses itself. Its window, sitting there with nothing going on,
# was seen to use 1 to 2 per cent of a processor and to make no file operation at all
# (2026-12-05). So its own processor time counts only when it is far more than a window needs
# to draw itself; counted from the first second, it kept the guard from ever acting.
$CleanMgrBusy = @{ Io = 1.0; HelperCpu = 0.01; OwnCpu = 0.25 }
$CleanMgrHandlers = @(
    'Active Setup Temp Folders', 'BranchCache', 'Downloaded Program Files', 'Internet Cache Files',
    'Memory Dump Files', 'Old ChkDsk Files', 'Previous Installations',
    'Service Pack Cleanup', 'Setup Log Files', 'System error memory dump files',
    'System error minidump files', 'Temporary Files', 'Temporary Setup Files', 'Thumbnail Cache',
    'Update Cleanup', 'Upgrade Discarded Files', 'User file versions', 'Windows Defender',
    'Windows Error Reporting Archive Files', 'Windows Error Reporting Queue Files',
    'Windows Error Reporting System Archive Files', 'Windows Error Reporting System Queue Files',
    'Windows ESD installation files', 'Windows Upgrade Log Files'
)

# Folders removed outright
$LeftoverFolders = @(
    (Join-Path $env:SystemDrive 'Config.Msi'),
    (Join-Path $env:SystemDrive 'Intel'),
    (Join-Path $env:SystemDrive 'Dell'),
    (Join-Path $env:SystemDrive 'PerfLogs')
)
#endregion

#region Console output
function Get-ConsoleWidth {
    try {
        $width = $Host.UI.RawUI.WindowSize.Width
        if ($width -gt 20) { return $width }
    }
    catch { }
    return 80
}

function Write-BoxedText {
    param(
        [string]$Title,
        [string[]]$Messages = @(),
        [string]$ForegroundColor = 'White'
    )
    $lines = @($Messages | Where-Object { $null -ne $_ })
    $width = $Title.Length
    foreach ($line in $lines) { if ($line.Length -gt $width) { $width = $line.Length } }

    if ($UiEvents) {
        # The window writes its own heading for a box and passes over the box lines that follow
        Send-UiEvent box @($ForegroundColor, $Title)
        foreach ($line in $lines) { Send-UiEvent boxline @($ForegroundColor, $line) }
        $count = 2 + $lines.Count
        if ($Title) { $count++; if ($lines.Count -gt 0) { $count++ } }
        Send-UiEvent skip @([string]$count)
    }

    $h = [string][char]0x2500
    $v = [char]0x2502
    $rule = $h * ($width + 2)
    $pad = ' ' * [Math]::Max(0, [Math]::Floor(((Get-ConsoleWidth) - ($width + 4)) / 2))

    Write-Host ($pad + [char]0x250C + $rule + [char]0x2510) -ForegroundColor $ForegroundColor
    if ($Title) {
        Write-Host ($pad + $v + ' ' + $Title.PadRight($width) + ' ' + $v) -ForegroundColor $ForegroundColor
        if ($lines.Count -gt 0) {
            Write-Host ($pad + [char]0x251C + $rule + [char]0x2524) -ForegroundColor $ForegroundColor
        }
    }
    foreach ($line in $lines) {
        Write-Host ($pad + $v + ' ' + $line.PadRight($width) + ' ' + $v) -ForegroundColor $ForegroundColor
    }
    Write-Host ($pad + [char]0x2514 + $rule + [char]0x2518) -ForegroundColor $ForegroundColor
}

function Write-WarningBox {
    param([string]$Message)
    Add-ReportProblem -Severity Warning -Text $Message
    Write-BoxedText -Title '! WARNING' -Messages @($Message) -ForegroundColor Yellow
}

function Write-ErrorBox {
    param([string]$Message)
    Add-ReportProblem -Severity Error -Text $Message
    Write-BoxedText -Title 'X ERROR' -Messages @($Message) -ForegroundColor Red
}

function Write-SuccessBox { param([string]$Message) Write-BoxedText -Title ([string][char]0x221A + ' SUCCESS') -Messages @($Message) -ForegroundColor Green }

function Send-UiEvent {
    # A marker line for the window that runs this script as its engine (-UiEvents):
    #   ##WM|<type>|<field>|<field>...
    # Written straight to standard output, so the markers stay out of the transcript. Types:
    #   meta|logs|<folder>                     where this run's logs go
    #   meta|report|<file>                     the run's report, when it has been written
    #   step|start|<name>                      step|skip|<name>|<reason>
    #   step|end|<name>|<status>|<minutes>|<note>
    #   progress|<percent>|<activity>|<status> percent -1 = busy; progress|done clears it
    #   color|<color>                          colour of the next output line
    #   box|<color>|<title>, boxline|<color>|<text>, skip|<n>   a box; the next n lines draw it
    #   disk|<drive>|<change GB>|<free GB>|<size GB>
    #   done|<failed steps>                    the run got to its end
    param([string]$Type, [string[]]$Field = @())
    if (-not $UiEvents) { return }
    $parts = @($Type) + @($Field | ForEach-Object { ([string]$_) -replace '[\r\n]+', ' ' })
    [Console]::Out.WriteLine('##WM|' + ($parts -join '|'))
}

function Set-UiProgress {
    # Tells the window what is happening now. -Percent -1 (the default) shows a busy bar;
    # -Done clears the bar.
    param([string]$Activity, [string]$Status = '', [double]$Percent = -1, [switch]$Done)
    if (-not $UiEvents) { return }
    if ($Done) { Send-UiEvent progress @('done'); return }
    Send-UiEvent progress @($Percent.ToString('0.#', [Globalization.CultureInfo]::InvariantCulture), $Activity, $Status)
}

function Write-Info {
    param([string]$Message, [string]$ForegroundColor = 'Gray')
    $text = $Message.Trim()
    if ($ForegroundColor -ne 'Gray' -and $text) {
        Send-UiEvent color @($ForegroundColor)
        # For the report: the colour of the line in its log, a yellow line as a notice of its
        # step, a red line as a problem
        $ReportMarks[$text] = $ForegroundColor
        if ($ForegroundColor -eq 'Yellow') {
            $notice = [pscustomobject]@{ Step = $(if ($ReportStep) { $ReportStep } else { 'Run' }); Text = $text }
            $ReportNotices.Add($notice)
        }
        elseif ($ForegroundColor -eq 'Red') { Add-ReportProblem -Severity Error -Text $text }
    }
    Write-Host ('  ' + $Message) -ForegroundColor $ForegroundColor
}

function Write-Section {
    # A heading inside a step; in the window it is also the current activity
    param([string]$Title)
    Write-Info $Title Cyan
    Set-UiProgress -Activity $Title
}

function Invoke-Beep {
    param([int]$Frequency, [int]$Duration)
    if ($Silent) { return }
    try { [console]::Beep($Frequency, $Duration) } catch { }
}

function Invoke-IntroTune {
    # A few notes of Mission Impossible
    Invoke-Beep 784 150; Start-Sleep -Milliseconds 300
    Invoke-Beep 784 150; Start-Sleep -Milliseconds 300
    Invoke-Beep 932 150; Start-Sleep -Milliseconds 150
    Invoke-Beep 1047 150; Start-Sleep -Milliseconds 150
    Invoke-Beep 784 150; Start-Sleep -Milliseconds 300
    Invoke-Beep 784 150
}

function Format-Size {
    param([double]$Bytes)
    if ($Bytes -ge 1TB) { return ('{0:N2} TB' -f ($Bytes / 1TB)) }
    if ($Bytes -ge 1GB) { return ('{0:N2} GB' -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ('{0:N1} MB' -f ($Bytes / 1MB)) }
    return ('{0:N0} KB' -f ($Bytes / 1KB))
}

function Format-Duration {
    param([double]$Seconds)
    if ($Seconds -lt 0) { return '?' }
    if ($Seconds -lt 60) { return ('{0:N0} s' -f $Seconds) }
    if ($Seconds -lt 3600) { return ('{0:N0} min' -f ($Seconds / 60)) }
    return ('{0:N1} h' -f ($Seconds / 3600))
}

function Test-LiveConsole {
    # True when output goes to a real console window, where a progress line can be redrawn in place.
    # Not under a scheduled task, WinRM or redirected output.
    if ($Host.Name -ne 'ConsoleHost') { return $false }
    try { return -not [Console]::IsOutputRedirected } catch { return $false }
}

function Write-ProgressLine {
    # Redraws one console line in place: [=========>          ]  42.0%  <status>.
    # Call with -Clear to blank the line before writing anything else.
    param([double]$Percent, [string]$Status, [switch]$Clear)
    $width = (Get-ConsoleWidth) - 1
    if ($Clear) { [Console]::Write("`r" + (' ' * $width) + "`r"); return }
    $barWidth = 30
    $filled = [int][Math]::Floor($barWidth * [Math]::Min(100, [Math]::Max(0, $Percent)) / 100)
    $bar = ('=' * $filled)
    if ($filled -lt $barWidth) { $bar += '>' + (' ' * ($barWidth - $filled - 1)) }
    $line = ('  [{0}] {1,5:N1}%  {2}' -f $bar, $Percent, $Status)
    if ($line.Length -gt $width) { $line = $line.Substring(0, $width) }
    $previous = [Console]::ForegroundColor
    [Console]::ForegroundColor = 'Cyan'
    [Console]::Write("`r" + $line.PadRight($width))
    [Console]::ForegroundColor = $previous
}
#endregion

#region Step runner
function Confirm-Action {
    param([string]$Target, [string]$Action)
    return $Cmdlet.ShouldProcess($Target, $Action)
}

function Set-StepOutcome {
    # Called from inside a step to report something other than plain success
    param([ValidateSet('Warning', 'Skipped')][string]$Status, [string]$Note)
    $script:StepStatus = $Status
    $script:StepNote = $Note
}

function Invoke-Step {
    param(
        [string]$Name,
        [scriptblock]$Action,
        $Platform,
        [bool]$Skip = $false,
        [string]$SkipReason = 'switched off'
    )
    if ($Skip) {
        $StepResults.Add([pscustomobject]@{ Step = $Name; Status = 'Skipped'; Minutes = 0; Note = $SkipReason })
        Send-UiEvent step @('skip', $Name, $SkipReason)
        Write-Info ('{0}: {1}' -f $Name, $SkipReason) DarkGray
        return
    }

    Write-Host ''
    Send-UiEvent step @('start', $Name)
    Write-BoxedText -Title $Name.ToUpper() -ForegroundColor Cyan
    $script:StepStatus = $null
    $script:StepNote = ''
    $script:ReportStep = $Name     # what the step warns about from here on goes to the report under its name
    $timer = [Diagnostics.Stopwatch]::StartNew()
    try {
        & $Action $Platform
        $status = if ($script:StepStatus) { $script:StepStatus } else { 'OK' }
        $note = $script:StepNote
    }
    catch {
        $status = 'Failed'
        $note = $_.Exception.Message
        # The report shows a failed step as a problem of its own; this box would repeat it
        $script:ReportStep = ''
        Write-ErrorBox ('{0} failed: {1}' -f $Name, $note)
    }
    $script:ReportStep = ''
    $timer.Stop()
    $minutes = [Math]::Round($timer.Elapsed.TotalMinutes, 1)
    $StepResults.Add([pscustomobject]@{ Step = $Name; Status = $status; Minutes = $minutes; Note = $note })
    Set-UiProgress -Done
    Send-UiEvent step @('end', $Name, $status, $minutes.ToString('0.0', [Globalization.CultureInfo]::InvariantCulture), $note)
}

function Invoke-Native {
    # Runs an external program, shows its output (and puts it in the transcript), returns its exit
    # code. With -Activity, the window follows the program's percentage.
    param([string]$FilePath, [string[]]$ArgumentList = @(), [string]$Activity)

    Write-Info ('> {0} {1}' -f $FilePath, ($ArgumentList -join ' ')) DarkGray
    if ($Activity) { Set-UiProgress -Activity $Activity }
    $ErrorActionPreference = 'Continue'
    # Progress lines (DISM's [==== 42.0% ] bar, SFC's "Verification 42% complete.") are shown only
    # when they reach the next 10%, so the transcript doesn't get one line per update. The window
    # gets every one.
    $progressBucket = @{ Value = -1 }
    & $FilePath @ArgumentList 2>&1 | ForEach-Object {
        # sfc.exe writes UTF-16, which arrives with a NUL after every character. Dropping the NULs
        # is reliable everywhere; switching [Console]::OutputEncoding is not (without a real
        # console it isn't undone and turns all later output into UTF-16).
        ([string]$_) -replace "`0", ''
    } | Where-Object {
        $line = $_.Trim()
        if ($line.Length -eq 0) { return $false }
        # A percentage that comes before any other number on the line, in any language
        if ($line -match '^\D{0,40}?(\d{1,3})([.,]\d+)?\s?%') {
            $percent = [double]$Matches[1]
            if ($Matches[2]) { $percent += [double]('0.' + $Matches[2].Substring(1)) }
            if ($Activity) { Set-UiProgress -Activity $Activity -Percent ([Math]::Min(100, $percent)) }
            $bucket = [int][Math]::Floor($percent / 10)
            if ($bucket -le $progressBucket.Value) { return $false }
            $progressBucket.Value = $bucket
        }
        return $true
    } | Out-Host
    if ($Activity) { Set-UiProgress -Done }
    return $LASTEXITCODE
}

function Get-FixedVolume {
    # Drive letters of the fixed volumes; with -Detail, letter and file system. From WMI, which
    # every Windows version has (Get-Volume arrived with Windows 8).
    param([switch]$Detail)
    $disks = @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' | Where-Object { $_.DeviceID -match '^[A-Za-z]:$' })
    if ($Detail) {
        return @($disks | ForEach-Object { [pscustomobject]@{ Letter = $_.DeviceID.Substring(0, 1); FileSystem = [string]$_.FileSystem } })
    }
    @($disks | ForEach-Object { $_.DeviceID.Substring(0, 1) })
}

function Get-EditionFamily {
    # An edition without its Server Core and Evaluation markers, to compare a machine's edition
    # with the editions in an image: ServerStandardEvalCor, ServerStandardCor and
    # ServerStandardEval are all ServerStandard
    param([string]$EditionId)
    return ($EditionId -replace 'Cor$', '' -replace 'Eval$', '' -replace 'Cor$', '')
}
#endregion

#region Interrupted runs
# A run that is cut off (the window's Stop button, a crash, a power cut) never reaches its
# finally blocks. So whatever a step changes only for its own duration is first written down in
# <WorkFolder>\pending-undo.jsonl, one JSON object per line, and crossed off once the step has put
# it back. The next run, and the window after a stop, put back whatever is still on the list.
function Add-PendingUndo {
    param([string]$Kind, [hashtable]$Data)
    $Data['Kind'] = $Kind
    try {
        if (-not (Test-Path -LiteralPath $WorkFolder)) { New-Item -ItemType Directory -Path $WorkFolder -Force -WhatIf:$false | Out-Null }
        Add-Content -LiteralPath $PendingUndoFile -Value ([pscustomobject]$Data | ConvertTo-Json -Compress -Depth 4) -Encoding UTF8 -WhatIf:$false
    }
    catch { Write-Verbose ('Undo list not written: {0}' -f $_.Exception.Message) }
}

function Remove-PendingUndo {
    # Crosses every entry of one kind off the list
    param([string]$Kind)
    if (-not (Test-Path -LiteralPath $PendingUndoFile)) { return }
    try {
        $left = @(Get-Content -LiteralPath $PendingUndoFile -Encoding UTF8 | Where-Object { $_ -and $_ -notmatch ('"Kind":"{0}"' -f $Kind) })
        if ($left) { Set-Content -LiteralPath $PendingUndoFile -Value $left -Encoding UTF8 -WhatIf:$false }
        else { Remove-Item -LiteralPath $PendingUndoFile -Force -WhatIf:$false }
    }
    catch { Write-Verbose ('Undo list not updated: {0}' -f $_.Exception.Message) }
}

function Restore-ServicingPolicy {
    # Puts the repair source policy back as Invoke-OnlineRepair found it. Saved holds the values
    # that were there: a hashtable, or the object read back from the undo list.
    param([bool]$KeyExisted, $Saved)
    $servicingKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Servicing'
    if (-not $KeyExisted) {
        Remove-Item -Path $servicingKey -Recurse -Force -ErrorAction SilentlyContinue -WhatIf:$false
        return
    }
    foreach ($name in 'RepairContentServerSource', 'UseWindowsUpdate') {
        $value = $null
        if ($Saved -is [hashtable]) { if ($Saved.ContainsKey($name)) { $value = $Saved[$name] } }
        elseif ($Saved -and $Saved.PSObject.Properties[$name]) { $value = $Saved.$name }
        if ($null -ne $value) { Set-ItemProperty -Path $servicingKey -Name $name -Value ([int]$value) -Type DWord -WhatIf:$false }
        else { Remove-ItemProperty -Path $servicingKey -Name $name -ErrorAction SilentlyContinue -WhatIf:$false }
    }
}

function Invoke-PendingUndo {
    # Puts back what an interrupted run left changed and returns one line per thing it did.
    # Also under -WhatIf: these are the script's own temporary changes, not maintenance.
    if (-not (Test-Path -LiteralPath $PendingUndoFile)) { return }
    foreach ($line in @(Get-Content -LiteralPath $PendingUndoFile -Encoding UTF8 | Where-Object { $_ })) {
        try {
            $entry = $line | ConvertFrom-Json
            switch ([string]$entry.Kind) {
                'MountedImage' {
                    $image = Get-DiskImage -ImagePath $entry.Path -ErrorAction Stop
                    if ($image.Attached) {
                        Dismount-DiskImage -ImagePath $entry.Path -WhatIf:$false | Out-Null
                        'Dismounted {0}.' -f $entry.Path
                    }
                }
                'ServicingPolicy' {
                    Restore-ServicingPolicy -KeyExisted ([bool]$entry.KeyExisted) -Saved $entry.Saved
                    'Repair source policy put back.'
                }
                'StoppedServices' {
                    foreach ($name in @($entry.Names)) { Start-Service -Name $name -ErrorAction SilentlyContinue -WhatIf:$false }
                    'Started again: {0}.' -f (@($entry.Names) -join ', ')
                }
            }
        }
        catch { 'Could not put back {0}: {1}' -f $line, $_.Exception.Message }
    }
    Remove-Item -LiteralPath $PendingUndoFile -Force -ErrorAction SilentlyContinue -WhatIf:$false
}
#endregion

#region Platform detection
function Resolve-PlatformProfile {
    # Turns the raw facts about a Windows installation into the profile the rest of the script
    # works from. No registry or WMI calls in here, so it can be tested on any machine.
    param(
        [int]$Build, [int]$UBR = 0, [int]$ProductType = 1, [string]$EditionID, [string]$InstallationType = 'Client',
        [string]$Architecture = 'AMD64', [string]$Release, [string]$BuildLabEx, [string]$Caption,
        [string]$Language = 'en-us', [string]$ComputerName
    )
    # Windows 10/11 Enterprise multi-session (Azure Virtual Desktop) calls itself a server
    # product but is a client release, repaired from client images
    $isServer = $ProductType -ne 1 -and $EditionID -ne 'ServerRdsh'

    if ($EditionID -match 'AzureStackHCI') { $family = 'Azure Stack HCI' }
    elseif (-not $isServer) {
        $family = if ($Build -ge 22000) { 'Windows 11' }
        elseif ($Build -ge 10240) { 'Windows 10' }
        elseif ($Build -ge 9600) { 'Windows 8.1' }
        elseif ($Build -ge 9200) { 'Windows 8' }
        elseif ($Build -ge 7600) { 'Windows 7' }
        else { 'Windows (build {0})' -f $Build }
    }
    else {
        $family = if ($Build -ge 26100 -and $Build -le 26999) { 'Server 2025' }
        elseif ($Build -eq 25398) { 'Server 23H2' }
        elseif ($Build -eq 20348) { 'Server 2022' }
        elseif ($Build -eq 17763) { 'Server 2019' }
        elseif ($Build -eq 14393) { 'Server 2016' }
        elseif ($Build -eq 9600) { 'Server 2012 R2' }
        elseif ($Build -eq 9200) { 'Server 2012' }
        elseif ($Build -ge 7600 -and $Build -le 7601) { 'Server 2008 R2' }
        else { 'Server (build {0})' -f $Build }   # Semi-Annual Channel and preview builds
    }

    # Enterprise LTSC (EnterpriseS, IoTEnterpriseS and their N and Eval forms)
    $isLtsc = (-not $isServer) -and ($EditionID -match '^(IoT)?EnterpriseS')
    $ltscYear = $null
    if ($isLtsc) {
        $ltscYear = if ($Build -ge 26100) { '2024' }
        elseif ($Build -ge 19044) { '2021' }
        elseif ($Build -ge 17763) { '2019' }
        elseif ($Build -ge 14393) { '2016' }
        else { '2015' }
    }

    # Servicing base: releases delivered as an enablement package keep the component store of the
    # release they sit on (26H2 = 26300 and 25H2 = 26200 on 24H2's 26100; 22H2 = 19045 on 19041),
    # and BuildLabEx still names that base. A repair image of any build in the same range carries
    # the same components, so 26100 media repairs a 26300 machine.
    $baseBuild = $Build
    if ($BuildLabEx -match '^(\d{4,5})\.' -and [int]$Matches[1] -le $Build) { $baseBuild = [int]$Matches[1] }
    $maxBuild = $Build
    foreach ($range in @(@(18362, 18363), @(19041, 19045), @(22621, 22635), @(26100, 26999))) {
        if ($baseBuild -ge $range[0] -and $baseBuild -le $range[1]) {
            $baseBuild = $range[0]
            $maxBuild = [Math]::Max($Build, $range[1])
        }
    }

    $variants = @()
    if ($isLtsc) { $variants += 'LTSC {0}' -f $ltscYear }
    if ($EditionID -match '^IoT') { $variants += 'IoT' }
    if ($InstallationType -eq 'Server Core') { $variants += 'Server Core' }
    if ($EditionID -match 'Eval') { $variants += 'Evaluation' }
    if ($EditionID -cmatch 'N$') { $variants += 'N edition' }
    if ($EditionID -eq 'ServerRdsh') { $variants += 'Multi-session' }
    if ($ProductType -eq 2) { $variants += 'Domain controller' }

    [pscustomobject]@{
        ComputerName      = $ComputerName
        Caption           = $Caption
        Family            = $family
        Release           = $Release
        Build             = $Build
        BaseBuild         = $baseBuild
        MaxBuild          = $maxBuild
        UBR               = $UBR
        EditionID         = $EditionID
        InstallationType  = $InstallationType
        Architecture      = $Architecture
        ProductType       = $ProductType
        IsServer          = $isServer
        IsLtsc            = $isLtsc
        LtscYear          = $ltscYear
        Variants          = $variants
        Language          = $Language
        # DISM /RestoreHealth, image mounting and Repair-Volume arrived with Windows 8 / Server 2012
        DismRestoreHealth = $Build -ge 9200
    }
}

function Get-PlatformInfo {
    # Reads this machine's Windows facts and resolves them into the platform profile
    $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $os = Get-CimInstance Win32_OperatingSystem
    $arch = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment').PROCESSOR_ARCHITECTURE

    $facts = @{
        Build        = [int]$cv.CurrentBuildNumber
        ProductType  = [int]$os.ProductType
        Architecture = [string]$arch
        Caption      = ([string]$os.Caption).Trim()
        ComputerName = $env:COMPUTERNAME
    }
    foreach ($name in 'UBR', 'EditionID', 'InstallationType', 'BuildLabEx') {
        if ($cv.PSObject.Properties[$name]) { $facts[$name] = $cv.$name }
    }
    if ($cv.PSObject.Properties['DisplayVersion'] -and $cv.DisplayVersion) { $facts['Release'] = $cv.DisplayVersion }
    elseif ($cv.PSObject.Properties['ReleaseId']) { $facts['Release'] = $cv.ReleaseId }

    # Install language (e.g. en-us), to pick the matching image from Microsoft's catalogs
    try {
        $lcid = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Nls\Language').InstallLanguage
        $facts['Language'] = ([Globalization.CultureInfo]::GetCultureInfo([Convert]::ToInt32([string]$lcid, 16))).Name.ToLowerInvariant()
    }
    catch { Write-Verbose ('Install language not readable; using en-us: {0}' -f $_.Exception.Message) }

    Resolve-PlatformProfile @facts
}

function Get-IsoNamePattern {
    # Regexes for this machine's ISO as it is named in the share, best first; none if there is
    # no naming rule for this platform. In the work folder, files with these names are tried
    # before the other images there (Get-LocalImageOrder).
    param($Platform)
    $suffix = switch ($Platform.Architecture) { 'ARM64' { '-Arm64' } 'x86' { '-x86' } default { '' } }
    $release = [regex]::Escape([string]$Platform.Release)
    $any = '([-_][^.]*)?'
    $patterns = @()
    switch -Regex ($Platform.Family) {
        '^Windows 1[01]$' {
            $prefix = if ($Platform.Family -eq 'Windows 11') { 'W11' } else { 'W10' }
            if ($Platform.IsLtsc) { $patterns += '^{0}-LTSC-?{1}[^.]*{2}\.iso$' -f $prefix, $Platform.LtscYear, $suffix }
            if ($release) {
                if ($prefix -eq 'W11') { $patterns += '^W11-{0}{1}\.iso$' -f $release, $suffix }
                else { $patterns += '^W10[^.]*-{0}{1}\.iso$' -f $release, $suffix }
            }
        }
        '^Windows 8\.1$' { $patterns += '^W8\.1{0}{1}\.iso$' -f $any, $suffix }
        '^Windows 8$' { $patterns += '^W8{0}{1}\.iso$' -f $any, $suffix }
        '^Windows 7$' { $patterns += '^W7{0}{1}\.iso$' -f $any, $suffix }
        '^Server (\d{4})( R2)?$' {
            if (-not $suffix) { $patterns += '^W{0}{1}{2}\.iso$' -f $Matches[1], $(if ($Matches[2]) { 'R2' } else { '' }), $any }
        }
        '^Server 23H2$' { if (-not $suffix) { $patterns += '^WS23H2{0}\.iso$' -f $any } }
        '^Azure Stack HCI$' { if ($release) { $patterns += '^HCI-{0}{1}\.iso$' -f $release, $any } }
    }
    return $patterns
}

function Format-IsoNamePattern {
    # Turns Get-IsoNamePattern's regexes into the file names a person would look for, e.g.
    # ^W11-26H2-Arm64\.iso$ -> W11-26H2-Arm64.iso and ^W2022([-_][^.]*)?\.iso$ -> W2022*.iso
    param([string[]]$Pattern)
    $names = foreach ($one in @($Pattern | Where-Object { $_ })) {
        $name = $one -replace '^\^', '' -replace '\$$', ''
        $name = $name.Replace('([-_][^.]*)?', '*').Replace('[^.]*', '*').Replace('-?', '')
        [regex]::Unescape($name)
    }
    if (-not $names) { return 'none for this system' }
    return @($names) -join ' or '
}

function Test-PendingReboot {
    $keys = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'
    )
    foreach ($key in $keys) { if (Test-Path $key) { return $true } }
    return $false
}
#endregion

#region Repair image: work folder, Microsoft, OneDrive share
$QuickXorSource = @'
using System;
using System.IO;

namespace WinMaint
{
    // OneDrive/SharePoint QuickXorHash, as published by Microsoft
    public static class QuickXor
    {
        public static string HashFile(string path)
        {
            const int WidthInBits = 160;
            const int Shift = 11;
            const int BitsInLastCell = 32;
            ulong[] data = new ulong[(WidthInBits - 1) / 64 + 1];
            long lengthSoFar = 0;
            int shiftSoFar = 0;
            byte[] buffer = new byte[4 * 1024 * 1024];

            using (FileStream fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read, 1024 * 1024, FileOptions.SequentialScan))
            {
                int cbSize;
                while ((cbSize = fs.Read(buffer, 0, buffer.Length)) > 0)
                {
                    int vectorArrayIndex = shiftSoFar / 64;
                    int vectorOffset = shiftSoFar % 64;
                    int iterations = Math.Min(cbSize, WidthInBits);

                    for (int i = 0; i < iterations; i++)
                    {
                        bool isLastCell = vectorArrayIndex == data.Length - 1;
                        int bitsInVectorCell = isLastCell ? BitsInLastCell : 64;

                        if (vectorOffset <= bitsInVectorCell - 8)
                        {
                            for (int j = i; j < cbSize; j += WidthInBits)
                                data[vectorArrayIndex] ^= (ulong)buffer[j] << vectorOffset;
                        }
                        else
                        {
                            int index1 = vectorArrayIndex;
                            int index2 = isLastCell ? 0 : (vectorArrayIndex + 1);
                            int low = bitsInVectorCell - vectorOffset;
                            byte xoredByte = 0;
                            for (int j = i; j < cbSize; j += WidthInBits)
                                xoredByte ^= buffer[j];
                            data[index1] ^= (ulong)xoredByte << vectorOffset;
                            data[index2] ^= (ulong)xoredByte >> low;
                        }

                        vectorOffset += Shift;
                        while (vectorOffset >= bitsInVectorCell)
                        {
                            vectorArrayIndex = isLastCell ? 0 : vectorArrayIndex + 1;
                            vectorOffset -= bitsInVectorCell;
                        }
                    }

                    shiftSoFar = (shiftSoFar + Shift * (cbSize % WidthInBits)) % WidthInBits;
                    lengthSoFar += cbSize;
                }
            }

            byte[] rgb = new byte[(WidthInBits - 1) / 8 + 1];
            for (int i = 0; i < data.Length - 1; i++)
                Buffer.BlockCopy(BitConverter.GetBytes(data[i]), 0, rgb, i * 8, 8);
            Buffer.BlockCopy(BitConverter.GetBytes(data[data.Length - 1]), 0, rgb, (data.Length - 1) * 8, rgb.Length - (data.Length - 1) * 8);

            byte[] lengthBytes = BitConverter.GetBytes(lengthSoFar);
            for (int i = 0; i < lengthBytes.Length; i++)
                rgb[(WidthInBits / 8) - lengthBytes.Length + i] ^= lengthBytes[i];

            return Convert.ToBase64String(rgb);
        }
    }
}
'@

function Get-QuickXorHash {
    param([string]$Path)
    if (-not ('WinMaint.QuickXor' -as [type])) {
        Add-Type -TypeDefinition $QuickXorSource -Language CSharp
    }
    return [WinMaint.QuickXor]::HashFile((Resolve-Path -LiteralPath $Path).ProviderPath)
}

function ConvertTo-ShareToken {
    param([string]$Url)
    $base64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Url))
    return 'u!' + $base64.TrimEnd('=').Replace('/', '_').Replace('+', '-')
}

function Get-ShareFileList {
    # Lists the files in the shared folder. Needs an "Anyone with the link" share: opening the link
    # gives a guest cookie, and the v2.0 shares API (with $expand=children) lists the folder with a
    # short-lived (about an hour) download URL and the quickXorHash of each file.
    param([string]$ShareUrl)

    $previousProgress = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'
    try {
        $session = $null
        $null = Invoke-WebRequest -Uri $ShareUrl -UseBasicParsing -SessionVariable session -UserAgent $UserAgent -MaximumRedirection 10 -TimeoutSec 60
        $api = 'https://{0}/_api/v2.0/shares/{1}/driveItem?$expand=children' -f ([uri]$ShareUrl).Host, (ConvertTo-ShareToken $ShareUrl)
        $folder = Invoke-RestMethod -Uri $api -WebSession $session -UserAgent $UserAgent -Headers @{ Accept = 'application/json' } -TimeoutSec 60
    }
    finally {
        $ProgressPreference = $previousProgress
    }

    if ($folder.PSObject.Properties['children@odata.nextLink']) {
        Write-Warning 'The share lists more files than one page holds; only the first page is used.'
    }
    $listed = Get-Date
    foreach ($child in @($folder.children)) {
        if (-not $child.PSObject.Properties['file']) { continue }
        $hash = $null
        if ($child.file.PSObject.Properties['hashes'] -and $child.file.hashes.PSObject.Properties['quickXorHash']) {
            $hash = $child.file.hashes.quickXorHash
        }
        [pscustomobject]@{
            Name         = [string]$child.name
            Size         = [long]$child.size
            Modified     = [datetime]$child.lastModifiedDateTime
            QuickXorHash = $hash
            Sha1         = $null
            DownloadUrl  = [string]$child.'@content.downloadUrl'
            Listed       = $listed
            Source       = 'Share'
        }
    }
}

function Get-ExpectedHash {
    # The hash a remote item publishes: QuickXorHash (OneDrive share) or SHA1 (Microsoft catalog)
    param($Item)
    if ($Item.QuickXorHash) { return [string]$Item.QuickXorHash }
    if ($Item.Sha1) { return ([string]$Item.Sha1).ToLowerInvariant() }
    return $null
}

function Get-LocalHash {
    # Computes, for a local file, the same kind of hash $Item publishes
    param([string]$Path, $Item)
    if ($Item.QuickXorHash) { return Get-QuickXorHash -Path $Path }
    if ($Item.Sha1) { return Get-Sha1Hash -Path $Path }
    return $null
}

function Get-Sha1Hash {
    # SHA1 as lower-case hex. Not Get-FileHash: in Windows PowerShell 5.1 it returns nothing under
    # -WhatIf (it uses ForEach-Object with a member name, which -WhatIf turns into a no-op).
    param([string]$Path)
    $sha1 = [Security.Cryptography.SHA1]::Create()
    $stream = New-Object IO.FileStream($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read, 4MB)
    try { return ([BitConverter]::ToString($sha1.ComputeHash($stream)) -replace '-', '').ToLowerInvariant() }
    finally { $stream.Dispose(); $sha1.Dispose() }
}

function Test-LocalCopy {
    # True when the local file has the size and hash of $Item. The hash is computed every time
    # (about 10-20 s for an ISO on an SSD), so a copy damaged on disk after the download is caught.
    # -Recorded: $Item is the file's own download record, not a fresh listing of the source.
    param([string]$Path, $Item, [switch]$Recorded)
    if (-not (Test-Path -LiteralPath $Path)) { return $false }
    $file = Get-Item -LiteralPath $Path
    if ($file.Length -ne [long]$Item.Size) {
        Write-Info ('{0} is {1}; it should be {2}.' -f $file.Name, (Format-Size $file.Length), (Format-Size $Item.Size)) Yellow
        return $false
    }
    $expected = Get-ExpectedHash $Item
    if (-not $expected) {
        Write-Info ('{0}: the size is right (no hash to check it against).' -f $file.Name) Yellow
        return $true
    }
    Write-Info ('Checking the hash of {0} ({1})...' -f $file.Name, (Format-Size $file.Length))
    Set-UiProgress -Activity ('Checking {0}' -f $file.Name) -Status ('Hashing {0}' -f (Format-Size $file.Length))
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $actual = Get-LocalHash -Path $Path -Item $Item
    Set-UiProgress -Done
    if ($actual -ne $expected) {
        Write-Info ('Hash mismatch for {0}: the local copy is damaged or out of date.' -f $file.Name) Yellow
        return $false
    }
    $against = if ($Recorded -and $Item.Source -eq 'Local') { 'the hash recorded when it was first used' }
    elseif ($Recorded) { 'the hash recorded when it was downloaded' }
    elseif ($Item.Source -eq 'Microsoft') { 'the hash Microsoft publishes' }
    else { 'the copy in the share' }
    Write-Info ('Hash OK for {0} ({1:N0} s); it matches {2}.' -f $file.Name, $timer.Elapsed.TotalSeconds, $against) Green
    return $true
}

function Save-RemoteFile {
    # Downloads $Item to $Destination through "$Destination.partial", resuming a partial file left
    # by an earlier run and verifying size and hash before the file takes its final name. Shows a
    # progress bar. For share items the expiring download URL is fetched again on every retry.
    param(
        [Parameter(Mandatory = $true)]$Item,
        [Parameter(Mandatory = $true)][string]$Destination,
        [string]$ShareUrl,
        [int]$MaxAttempts = 20
    )
    $partial = $Destination + '.partial'
    $total = [long]$Item.Size
    $url = $Item.DownloadUrl
    $urlTime = $Item.Listed
    # Progress: a bar redrawn in place every second when there is a console window, plus a log
    # line (which also goes to the transcript) at each new 10%.
    $liveConsole = Test-LiveConsole
    $loggedBucket = -1
    $activity = 'Downloading {0}' -f $Item.Name
    Set-UiProgress -Activity $activity -Status 'Connecting'

    for ($attempt = 1; $attempt -le $MaxAttempts; $attempt++) {
        $have = 0L
        if (Test-Path -LiteralPath $partial) { $have = (Get-Item -LiteralPath $partial).Length }
        if ($have -gt $total) { Remove-Item -LiteralPath $partial -Force -WhatIf:$false; $have = 0L }
        if ($have -eq $total) { break }

        try {
            if ($ShareUrl -and ($attempt -gt 1 -or ((Get-Date) - $urlTime).TotalMinutes -gt 40)) {
                $fresh = Get-ShareFileList -ShareUrl $ShareUrl | Where-Object { $_.Name -eq $Item.Name } | Select-Object -First 1
                if (-not $fresh) { throw ('{0} is no longer in the share.' -f $Item.Name) }
                if ($fresh.Size -ne $total -or $fresh.QuickXorHash -ne $Item.QuickXorHash) {
                    throw ('{0} changed in the share during the download. Run the script again.' -f $Item.Name)
                }
                $url = $fresh.DownloadUrl
                $urlTime = $fresh.Listed
            }

            if ($have -gt 0) { Write-Info ('Resuming at {0} of {1}' -f (Format-Size $have), (Format-Size $total)) }
            $request = [Net.HttpWebRequest]::Create($url)
            $request.UserAgent = $UserAgent
            $request.Timeout = 60000
            $request.ReadWriteTimeout = 120000
            if ($have -gt 0) { $request.AddRange([long]$have) }
            $response = $request.GetResponse()
            try {
                $mode = [IO.FileMode]::Append
                if ($have -gt 0 -and [int]$response.StatusCode -ne 206) {
                    Write-Info 'The server ignored the resume request; starting over.' Yellow
                    $have = 0L
                    $mode = [IO.FileMode]::Create
                }
                $inStream = $response.GetResponseStream()
                $outStream = New-Object IO.FileStream($partial, $mode, [IO.FileAccess]::Write, [IO.FileShare]::None, 1MB)
                try {
                    $buffer = New-Object byte[] (4MB)
                    $timer = [Diagnostics.Stopwatch]::StartNew()
                    $startedAt = $have
                    $lastReport = -1000L
                    while (($read = $inStream.Read($buffer, 0, $buffer.Length)) -gt 0) {
                        $outStream.Write($buffer, 0, $read)
                        $have += $read
                        if ($timer.ElapsedMilliseconds - $lastReport -ge 1000 -or $have -eq $total) {
                            $lastReport = $timer.ElapsedMilliseconds
                            $percent = 100.0 * $have / $total
                            $rate = ($have - $startedAt) / [Math]::Max(0.001, $timer.Elapsed.TotalSeconds)
                            $left = if ($rate -gt 0) { ($total - $have) / $rate } else { -1 }
                            $status = '{0} of {1}  {2}/s  {3} left' -f (Format-Size $have), (Format-Size $total), (Format-Size $rate), (Format-Duration $left)
                            $bucket = [int][Math]::Floor($percent / 10)
                            if ($bucket -gt $loggedBucket) {
                                $loggedBucket = $bucket
                                if ($liveConsole) { Write-ProgressLine -Clear }
                                Write-Info ('Downloaded {0,3}%: {1}' -f ($bucket * 10), $status) DarkGray
                            }
                            if ($liveConsole) { Write-ProgressLine -Percent $percent -Status $status }
                            Set-UiProgress -Activity $activity -Status $status -Percent $percent
                        }
                    }
                }
                finally {
                    if ($liveConsole) { Write-ProgressLine -Clear }
                    $outStream.Dispose()
                    $inStream.Dispose()
                }
            }
            finally {
                $response.Close()
            }
        }
        catch {
            Write-Warning ('Download attempt {0} of {1} stopped: {2}' -f $attempt, $MaxAttempts, $_.Exception.Message)
            if ($_.Exception.Message -match 'changed in the share|no longer in the share') { throw }
            Start-Sleep -Seconds ([Math]::Min(60, 5 * $attempt))
        }
    }

    $have = 0L
    if (Test-Path -LiteralPath $partial) { $have = (Get-Item -LiteralPath $partial).Length }
    if ($have -ne $total) {
        throw ('Download incomplete ({0} of {1}). The partial file is kept and the next run resumes it.' -f (Format-Size $have), (Format-Size $total))
    }

    $expected = Get-ExpectedHash $Item
    Set-UiProgress -Activity ('Checking {0}' -f $Item.Name) -Status ('Hashing {0}' -f (Format-Size $total))
    if ($expected) {
        Write-Info 'Verifying the download against the published hash...'
        if ((Get-LocalHash -Path $partial -Item $Item) -ne $expected) {
            Remove-Item -LiteralPath $partial -Force -WhatIf:$false
            throw ('{0} failed the hash check and was deleted.' -f $Item.Name)
        }
    }
    else {
        # No hash is published for this file (Microsoft's evaluation ISOs, which come over https
        # from a microsoft.com host). Its SHA1 is recorded now, so later runs can tell whether the
        # copy has changed on disk since the download.
        $Item.Sha1 = Get-Sha1Hash -Path $partial
        Write-Info ('No hash is published for this file; recorded its SHA1 ({0}) for later checks.' -f $Item.Sha1)
    }
    Set-UiProgress -Done
    Move-Item -LiteralPath $partial -Destination $Destination -Force -WhatIf:$false
    Write-SourceRecord -File $Destination -Item $Item
}

function Write-SourceRecord {
    # <file>.source.json: where a local repair file came from (Microsoft, Share, or Local for one
    # copied into the work folder by hand), with its size and hash. Resolve-LocalImage checks the
    # file against it on every run, so a copy that was damaged on disk is not used. A preview
    # (-WhatIf) writes nothing, also not this record.
    param([string]$File, $Item)
    if ($WhatIfPreference) { return }
    [pscustomobject]@{
        Name         = $Item.Name
        Source       = $Item.Source
        Size         = $Item.Size
        Modified     = $(if ($Item.Modified) { ([datetime]$Item.Modified).ToString('o') } else { $null })
        QuickXorHash = $Item.QuickXorHash
        Sha1         = $Item.Sha1
        DownloadUrl  = $(if ($Item.Source -eq 'Microsoft') { $Item.DownloadUrl } else { $null })
        VerifiedOn   = (Get-Date).ToString('o')
    } | ConvertTo-Json | Set-Content -LiteralPath ($File + '.source.json') -Encoding UTF8 -WhatIf:$false
}

function Read-SourceRecord {
    # The recorded item for a local repair file, shaped like a share or catalog item, or $null
    param([string]$File)
    $path = $File + '.source.json'
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    try { $record = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json } catch { return $null }
    $source = 'Share'
    if ($record.PSObject.Properties['Source'] -and $record.Source) { $source = [string]$record.Source }
    $sha1 = $null
    if ($record.PSObject.Properties['Sha1']) { $sha1 = $record.Sha1 }
    [pscustomobject]@{
        Name         = $record.Name
        Size         = [long]$record.Size
        QuickXorHash = $record.QuickXorHash
        Sha1         = $sha1
        Source       = $source
    }
}

function Test-RepairSource {
    # Checks that a repair source (an ISO, or an install .esd/.wim) can repair this machine:
    # an image of a build in the machine's servicing range (BaseBuild to MaxBuild, e.g. 26100 to
    # 26999 for 24H2, 25H2 and 26H2), the same architecture and an image of the same installation
    # type (Client, Server, Server Core). A missing edition is only noted: Select-InstallImage falls back to
    # Professional or ServerDatacenter. An ISO is mounted read-only for the check, also under -WhatIf.
    param([string]$Path, $Platform)

    $archNames = @{ 0 = 'x86'; 5 = 'ARM'; 9 = 'AMD64'; 12 = 'ARM64' }
    $problems = @()
    $summary = $null
    $hasEdition = $true
    $attachedHere = $false
    $isIso = [IO.Path]::GetExtension($Path) -eq '.iso'
    Set-UiProgress -Activity ('Checking {0}' -f (Split-Path $Path -Leaf)) -Status 'Reading the images it holds'
    try {
        if ($isIso) {
            $wasAttached = [bool](Get-DiskImage -ImagePath $Path -ErrorAction Stop).Attached
            $drive = Mount-RepairIso -Path $Path
            $attachedHere = -not $wasAttached
            $imageFile = Get-InstallImageFile -Drive $drive
        }
        else {
            $imageFile = [pscustomobject]@{ Path = $Path; Kind = [IO.Path]::GetExtension($Path).TrimStart('.').ToUpperInvariant() }
        }
        if (-not $imageFile) {
            $problems += 'it has no sources\install.wim or install.esd'
        }
        else {
            # Install ESDs from Microsoft also hold setup and WinPE images; only Windows images count
            $images = @(Get-WindowsImage -ImagePath $imageFile.Path | ForEach-Object {
                    Get-WindowsImage -ImagePath $imageFile.Path -Index $_.ImageIndex
                } | Where-Object { $_.InstallationType -in 'Client', 'Server', 'Server Core' })
            if (-not $images) { throw 'it holds no Windows install image' }
            $builds = @($images | ForEach-Object { ([version]$_.Version).Build } | Sort-Object -Unique)
            $arches = @($images | ForEach-Object {
                    $name = $archNames[[int]$_.Architecture]
                    if ($name) { $name } else { 'unknown ({0})' -f $_.Architecture }
                } | Sort-Object -Unique)
            $types = @($images | ForEach-Object { $_.InstallationType } | Sort-Object -Unique)
            $editions = @($images | ForEach-Object { $_.EditionId } | Sort-Object -Unique)
            $summary = 'build {0}, {1}, {2} image(s): {3}' -f ($builds -join '/'), ($arches -join '/'), $images.Count, ($editions -join ', ')

            $fitting = @($builds | Where-Object { $_ -ge $Platform.BaseBuild -and $_ -le $Platform.MaxBuild })
            if (-not $fitting) {
                $range = if ($Platform.BaseBuild -eq $Platform.MaxBuild) { [string]$Platform.Build } else { '{0} to {1}' -f $Platform.BaseBuild, $Platform.MaxBuild }
                $problems += ('it is build {0}; this machine needs build {1}' -f ($builds -join '/'), $range)
            }
            if ($arches -notcontains $Platform.Architecture) {
                $problems += ('it is for {0}; this machine is {1}' -f ($arches -join '/'), $Platform.Architecture)
            }
            if ($types -notcontains $Platform.InstallationType) {
                $problems += ('it has no {0} image (it has {1})' -f $Platform.InstallationType, ($types -join ', '))
            }
            $wanted = Get-EditionFamily $Platform.EditionID
            $hasEdition = @($editions | Where-Object { (Get-EditionFamily $_) -eq $wanted }).Count -gt 0
        }
    }
    catch {
        $problems += ('it could not be read: {0}' -f $_.Exception.Message)
    }
    finally {
        if ($attachedHere) {
            Dismount-DiskImage -ImagePath $Path -WhatIf:$false | Out-Null
            Remove-PendingUndo -Kind MountedImage
        }
        Set-UiProgress -Done
    }

    $name = Split-Path $Path -Leaf
    if ($problems.Count -gt 0) {
        $lines = @($problems | ForEach-Object { '- ' + $_ })
        if ($summary) { $lines += $summary }
        Write-BoxedText -Title ('! NOT A REPAIR SOURCE FOR THIS MACHINE: {0}' -f $name) -Messages $lines -ForegroundColor Yellow
        return $false
    }
    Write-Info ('Image check passed for {0}: {1}' -f $name, $summary) Green
    if (-not $hasEdition) {
        Write-Info ('It has no {0} image; the repair will use the closest edition.' -f $Platform.EditionID) Yellow
    }
    return $true
}

function Request-Download {
    # Free space check, -WhatIf/-Confirm, banner, then Save-RemoteFile. Returns $true when the
    # file is in place and verified.
    param($Item, [string]$Destination, [string]$ShareUrl)

    $partialSize = 0L
    if (Test-Path -LiteralPath ($Destination + '.partial')) { $partialSize = (Get-Item -LiteralPath ($Destination + '.partial')).Length }
    $needed = [long]$Item.Size - $partialSize + 1GB
    $free = (New-Object IO.DriveInfo((Split-Path -Qualifier $Destination))).AvailableFreeSpace
    if ($free -lt $needed) {
        Write-WarningBox ('Not enough free space for {0}: need {1}, have {2}.' -f $Item.Name, (Format-Size $needed), (Format-Size $free))
        return $false
    }

    $from = if ($Item.Source -eq 'Microsoft') { 'Microsoft' } else { 'the ISO share' }
    if (-not (Confirm-Action $Destination ('Download {0} ({1}) from {2}' -f $Item.Name, (Format-Size $Item.Size), $from))) {
        if ($WhatIfPreference) { $script:DownloadPlanned = $Item.Name }
        return $false
    }

    $image = Get-DiskImage -ImagePath $Destination -ErrorAction SilentlyContinue
    if ($image -and $image.Attached) { Dismount-DiskImage -ImagePath $Destination -WhatIf:$false | Out-Null }

    Write-BoxedText -Title ('DOWNLOAD FROM {0}' -f $from.ToUpperInvariant()) -Messages @(
        ('{0} ({1})' -f $Item.Name, (Format-Size $Item.Size)),
        ('to {0}' -f $Destination)
    ) -ForegroundColor DarkYellow
    Invoke-Beep 100 1000
    try {
        Save-RemoteFile -Item $Item -Destination $Destination -ShareUrl $ShareUrl
    }
    catch {
        Write-WarningBox $_.Exception.Message
        return $false
    }
    Write-SuccessBox ('Downloaded and verified {0}' -f $Item.Name)
    return $true
}

function Get-RepairSourceOrder {
    # The places a repair image is looked for, in the order they are tried. Pure, so the order
    # can be tested anywhere:
    #   Given      -IsoPath
    #   Local      an image already in the work folder; nothing is downloaded
    #   Microsoft  the first download source ($MicrosoftSources)
    #   Share      the second download source (the shared OneDrive ISO folder)
    # Windows Update comes after all of them (Invoke-ComponentRepair).
    param([bool]$HasIsoPath, [bool]$NoMicrosoft, [string]$ShareUrl)
    $order = @()
    if ($HasIsoPath) { $order += 'Given' }
    $order += 'Local'
    if (-not $NoMicrosoft) { $order += 'Microsoft' }
    if ($ShareUrl -and $ShareUrl.Trim()) { $order += 'Share' }
    return $order
}

function Format-RepairSourceOrder {
    # The order for this run in words: "work folder, then Microsoft, then ISO share, then Windows Update"
    $order = @(Get-RepairSourceOrder -HasIsoPath ([bool]$IsoPath) -NoMicrosoft ([bool]$NoMicrosoftDownload) -ShareUrl $IsoShareUrl)
    $names = @($order | ForEach-Object { $RepairSourceNames[$_] -replace '^the ', '' }) + 'Windows Update'
    return $names -join ', then '
}

function Get-LocalImageOrder {
    # The image files among $Files (the work folder's files), in the order Resolve-LocalImage
    # tries them: names that fit the platform's ISO naming rule first (best rule first), then
    # every other .iso, .esd and .wim, newest first within each group. Pure.
    param($Files, [string[]]$Pattern)
    $patterns = @($Pattern | Where-Object { $_ })
    $ranked = foreach ($file in @($Files | Where-Object { $_.Extension -in '.iso', '.esd', '.wim' })) {
        $rank = $patterns.Count
        for ($i = 0; $i -lt $patterns.Count; $i++) {
            if ($file.Name -match $patterns[$i]) { $rank = $i; break }
        }
        [pscustomobject]@{ Rank = $rank; File = $file }
    }
    @($ranked | Sort-Object Rank, @{ Expression = { $_.File.LastWriteTime }; Descending = $true } | ForEach-Object { $_.File })
}

function Resolve-LocalImage {
    # A repair image that is already in the work folder and fits this machine, or $null. Nothing
    # is downloaded and nothing outside the machine is asked. An image with a download record
    # must still have the recorded size and hash. One without a record (copied here by hand)
    # is used as it is, and its SHA1 is recorded so that later runs can tell if it changes.
    param($Platform)

    Set-UiProgress -Activity 'Looking for a repair image' -Status ('Looking in {0}' -f $WorkFolder)
    Write-Info ('Looking in {0} for a repair image...' -f $WorkFolder)
    $files = @(Get-ChildItem -LiteralPath $WorkFolder -File -ErrorAction SilentlyContinue)
    $candidates = @(Get-LocalImageOrder -Files $files -Pattern @(Get-IsoNamePattern -Platform $Platform))
    Set-UiProgress -Done
    if (-not $candidates) {
        Write-Info 'It holds no ISO or install image yet.'
        return $null
    }

    foreach ($file in $candidates) {
        Write-Info ('Local image: {0}, {1}, modified {2:yyyy-MM-dd}' -f $file.Name, (Format-Size $file.Length), $file.LastWriteTime)
        if (-not (Test-RepairSource -Path $file.FullName -Platform $Platform)) { continue }

        $record = Read-SourceRecord -File $file.FullName
        if ($record -and (Get-ExpectedHash $record)) {
            if (Test-LocalCopy -Path $file.FullName -Item $record -Recorded) { return $file.FullName }
            Write-Info ('{0} is not used: it no longer matches the record made when it was saved.' -f $file.Name) Yellow
            continue
        }

        if ($WhatIfPreference) {
            Write-Info ('{0} has no record yet; a real run records its SHA1 for later checks.' -f $file.Name)
            return $file.FullName
        }
        try {
            Write-Info ('{0} has no record yet; recording its SHA1 for later checks...' -f $file.Name)
            Set-UiProgress -Activity ('Checking {0}' -f $file.Name) -Status ('Hashing {0}' -f (Format-Size $file.Length))
            $item = [pscustomobject]@{
                Name = $file.Name; Source = 'Local'; Size = $file.Length; Modified = $file.LastWriteTime
                QuickXorHash = $null; Sha1 = (Get-Sha1Hash -Path $file.FullName); DownloadUrl = $null
            }
            Write-SourceRecord -File $file.FullName -Item $item
        }
        catch {
            Write-Info ('Its SHA1 could not be recorded: {0}' -f $_.Exception.Message) Yellow
        }
        finally {
            Set-UiProgress -Done
        }
        return $file.FullName
    }
    return $null
}

function Resolve-ShareIso {
    # The share's ISO for this machine, as a verified local copy in the work folder: the copy
    # already there if its hash matches the share, otherwise a fresh download. $null if the share
    # has none, can't be read, or its ISO doesn't fit this machine. The share is the second
    # download source, after Microsoft (Get-RepairSourceOrder).
    param($Platform)

    $patterns = @(Get-IsoNamePattern -Platform $Platform)
    if (-not $patterns) {
        Write-Info ('The share has no naming rule for {0} {1} ({2}).' -f $Platform.Family, $Platform.Release, $Platform.Architecture) Yellow
        return $null
    }
    # Files whose name fits one of the patterns: best pattern first, newest first within a pattern
    $rank = {
        param($files, $dateProperty)
        foreach ($pattern in $patterns) {
            $files | Where-Object { $_.Name -match $pattern } | Sort-Object $dateProperty -Descending
        }
    }

    Set-UiProgress -Activity 'Looking for a repair image' -Status 'Reading the shared ISO folder on OneDrive'
    $shareFiles = $null
    try {
        Write-Info 'Checking the shared ISO folder on OneDrive...'
        $shareFiles = @(Get-ShareFileList -ShareUrl $IsoShareUrl)
    }
    catch {
        Write-Info ('Could not read the ISO share: {0}' -f $_.Exception.Message) Yellow
    }
    # Unreachable or empty: the images already in the work folder were tried before this
    # (Resolve-LocalImage), so there is nothing more to do here
    if (-not $shareFiles) { return $null }

    $candidates = @(& $rank $shareFiles 'Modified')
    if (-not $candidates) {
        Write-Info ('The share has no ISO for {0} {1} ({2}); expected a name like {3}.' -f $Platform.Family, $Platform.Release, $Platform.Architecture, (Format-IsoNamePattern $patterns)) Yellow
        return $null
    }

    $tried = @()
    foreach ($remote in $candidates) {
        if ($tried -contains $remote.Name) { continue }
        $tried += $remote.Name
        Write-Info ('Share copy: {0}, {1}, modified {2:yyyy-MM-dd}' -f $remote.Name, (Format-Size $remote.Size), $remote.Modified)
        $destination = Join-Path $WorkFolder $remote.Name

        if (Test-LocalCopy -Path $destination -Item $remote) {
            Write-SourceRecord -File $destination -Item $remote
        }
        else {
            if (-not (Test-Path -LiteralPath $destination)) { Write-Info ('No verified local copy of {0} yet.' -f $remote.Name) }
            if (-not (Request-Download -Item $remote -Destination $destination -ShareUrl $IsoShareUrl)) {
                if ($DownloadPlanned) { return $null }
                continue
            }
        }

        if (Test-RepairSource -Path $destination -Platform $Platform) { return $destination }
        Write-WarningBox ('{0} in the share does not fit this machine. Upload the right ISO under that name.' -f $remote.Name)
    }
    return $null
}

function Get-MicrosoftSource {
    # The entries of $MicrosoftSources that can repair this machine, best first
    param($Platform)
    $isIot = $Platform.EditionID -match '^IoT'
    $ranked = foreach ($source in $MicrosoftSources) {
        if ($source.Family -ne $Platform.Family) { continue }
        if ($source.Build -lt $Platform.BaseBuild -or $source.Build -gt $Platform.MaxBuild) { continue }
        if ($source.Kind -eq 'Iso' -and $Platform.Architecture -ne 'AMD64') { continue }
        $ltsc = [bool]$source['Ltsc']
        if ($ltsc -and -not $Platform.IsLtsc) { continue }
        # LTSC machines: the LTSC ISO first (IoT or not, as the machine is), then the ordinary
        # images of the same release as a fallback
        $rank = if ($ltsc -and ([bool]$source['Iot']) -eq $isIot) { 0 } elseif ($ltsc) { 1 } else { 2 }
        [pscustomobject]@{ Rank = $rank; Build = $source.Build; Source = $source }
    }
    @($ranked | Sort-Object Rank, @{ Expression = { $_.Build }; Descending = $true } | ForEach-Object { $_.Source })
}

function Get-MicrosoftCatalogItem {
    # Reads one Media Creation Tool catalog and returns the install ESD for this machine's
    # edition, language and architecture (falling back to Professional, then to en-us), or $null
    param($Source, $Platform)

    $folder = Join-Path $env:TEMP ('Win-Maint-catalog-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $folder -Force -WhatIf:$false | Out-Null
    try {
        $cab = Join-Path $folder 'products.cab'
        $previousProgress = $ProgressPreference
        $ProgressPreference = 'SilentlyContinue'
        try { Invoke-WebRequest -Uri $Source.Url -OutFile $cab -UseBasicParsing -UserAgent $UserAgent -TimeoutSec 60 }
        finally { $ProgressPreference = $previousProgress }
        # expand.exe unpacks a one-file cabinet under the cabinet's own name, whatever -F says,
        # so it gets its own folder and whichever file lands there is the catalog XML
        $unpacked = Join-Path $folder 'out'
        New-Item -ItemType Directory -Path $unpacked -Force -WhatIf:$false | Out-Null
        $null = & (Join-Path $env:windir 'System32\expand.exe') $cab '-F:*' $unpacked
        $xmlFile = Get-ChildItem -LiteralPath $unpacked -File | Sort-Object Length -Descending | Select-Object -First 1
        if (-not $xmlFile) { throw 'The catalog could not be unpacked.' }
        $xml = New-Object xml
        $xml.Load($xmlFile.FullName)
    }
    finally {
        Remove-Item -LiteralPath $folder -Recurse -Force -ErrorAction SilentlyContinue -WhatIf:$false
    }

    $arch = @{ AMD64 = 'x64'; ARM64 = 'ARM64'; x86 = 'x86' }[[string]$Platform.Architecture]
    $entries = @($xml.SelectNodes('//File') | Where-Object { [string]$_.Architecture -eq $arch })
    if (-not $entries) { return $null }

    $edition = Get-EditionFamily $Platform.EditionID
    $pick = $null
    foreach ($try in @(
            @{ Edition = $edition; Language = $Platform.Language },
            @{ Edition = 'Professional'; Language = $Platform.Language },
            @{ Edition = $edition; Language = 'en-us' },
            @{ Edition = 'Professional'; Language = 'en-us' })) {
        $pick = $entries | Where-Object { [string]$_.Edition -eq $try.Edition -and [string]$_.LanguageCode -eq $try.Language } | Select-Object -First 1
        if ($pick) {
            if ($try.Edition -ne $edition -or $try.Language -ne $Platform.Language) {
                Write-Info ('Microsoft has no {0} {1} image; using {2} {3}.' -f $edition, $Platform.Language, $try.Edition, $try.Language) Yellow
            }
            break
        }
    }
    if (-not $pick) { return $null }

    [pscustomobject]@{
        Name         = [string]$pick.FileName
        Size         = [long]$pick.Size
        Sha1         = ([string]$pick.Sha1).ToLowerInvariant()
        QuickXorHash = $null
        # Plain http, as the catalog gives it (the https name has no valid certificate). The file
        # is trusted because its SHA1 comes from the catalog, which was fetched over https.
        DownloadUrl  = [string]$pick.FilePath
        Modified     = $null
        Listed       = Get-Date
        Source       = 'Microsoft'
    }
}

function Get-MicrosoftIsoItem {
    # Follows an Evaluation Center link to its ISO and returns it as a download item: name and
    # size from Microsoft's server. No hash is published for these.
    param($Source)
    $request = [Net.HttpWebRequest]::Create($Source.Url)
    $request.Method = 'HEAD'
    $request.UserAgent = $UserAgent
    $request.Timeout = 60000
    $response = $request.GetResponse()
    try {
        $final = $response.ResponseUri
        $length = [long]$response.ContentLength
    }
    finally { $response.Close() }

    $name = [IO.Path]::GetFileName($final.LocalPath)
    if ($name -notmatch '\.iso$' -or $length -lt 1GB -or $final.Host -notmatch '\.microsoft\.com$') {
        throw ('The Microsoft link no longer leads to an ISO (it ends at {0}).' -f $final.Host)
    }
    # Some of these are just SERVER_EVAL_x64FRE_en-us.iso, so the local name says what it is
    $label = ($Source.Family -replace '[^A-Za-z0-9]', '')
    if ($Source['Ltsc']) { $label += 'LTSC' }
    [pscustomobject]@{
        Name         = 'MS-{0}-{1}' -f $label, $name
        Size         = $length
        Sha1         = $null
        QuickXorHash = $null
        DownloadUrl  = $final.AbsoluteUri
        Modified     = $null
        Listed       = Get-Date
        Source       = 'Microsoft'
    }
}

function Resolve-MicrosoftImage {
    # Microsoft's own image for this machine, as a verified local copy in the work folder: the
    # copy already there if its hash still matches, otherwise a download from Microsoft. This
    # is the first download source (Get-RepairSourceOrder).
    #   Windows 10 and 11: the install ESD for this edition, language and architecture. DISM
    #                      repairs from the ESD directly; no ISO is needed.
    #   Server and LTSC:   the Evaluation Center ISO.
    # If Microsoft can't be reached there is nothing to fall back on here: the images already
    # in the work folder were tried before this (Resolve-LocalImage).
    param($Platform)

    $sources = @(Get-MicrosoftSource -Platform $Platform)
    if (-not $sources) {
        Write-Info ('Microsoft offers no direct download for {0} {1} ({2}).' -f $Platform.Family, $Platform.Release, $Platform.Architecture) Yellow
        return $null
    }

    foreach ($source in $sources) {
        $item = $null
        Set-UiProgress -Activity 'Looking for a repair image' -Status ('Asking Microsoft for {0} build {1}' -f $source.Family, $source.Build)
        try {
            if ($source.Kind -eq 'Catalog') {
                Write-Info ('Reading Microsoft''s {0} catalog (build {1})...' -f $source.Family, $source.Build)
                $item = Get-MicrosoftCatalogItem -Source $source -Platform $Platform
            }
            else {
                Write-Info ('Checking Microsoft''s evaluation ISO for {0}...' -f $source.Family)
                $item = Get-MicrosoftIsoItem -Source $source
            }
        }
        catch {
            Write-Info ('Could not read it: {0}' -f $_.Exception.Message) Yellow
            continue
        }
        if (-not $item) {
            Write-Info ('It has no image for {0} {1}.' -f $Platform.EditionID, $Platform.Architecture) Yellow
            continue
        }

        Write-Info ('Microsoft image: {0}, {1}' -f $item.Name, (Format-Size $item.Size))
        if ($source.Kind -eq 'Iso' -and $Platform.Language -ne 'en-us') {
            Write-Info ('The evaluation ISO is English; files specific to {0} come from Windows Update.' -f $Platform.Language) Yellow
        }
        $destination = Join-Path $WorkFolder $item.Name
        $ready = $false
        if ($item.Sha1) {
            $ready = Test-LocalCopy -Path $destination -Item $item
            if ($ready) { Write-SourceRecord -File $destination -Item $item }
        }
        elseif (Test-Path -LiteralPath $destination) {
            # Microsoft publishes no hash for this one: the copy must still have the SHA1 that
            # was recorded when it was downloaded, and the size Microsoft reports now
            $record = Read-SourceRecord -File $destination
            if ($record -and $record.Sha1 -and $record.Size -eq $item.Size) {
                $ready = Test-LocalCopy -Path $destination -Item $record -Recorded
            }
            else {
                Write-Info ('{0} has no download record or differs from Microsoft''s copy.' -f $item.Name) Yellow
            }
        }

        if (-not $ready -and -not (Request-Download -Item $item -Destination $destination)) {
            if ($DownloadPlanned) { return $null }
            continue
        }
        if (Test-RepairSource -Path $destination -Platform $Platform) { return $destination }
    }
    return $null
}

function Resolve-RepairIso {
    # The repair source for DISM: a verified local ISO or install image, or $null (the caller
    # then repairs from Windows Update). The places are tried in Get-RepairSourceOrder's order:
    # -IsoPath, the work folder, a download from Microsoft, a download from the ISO share.
    param($Platform)

    $order = @(Get-RepairSourceOrder -HasIsoPath ([bool]$IsoPath) -NoMicrosoft ([bool]$NoMicrosoftDownload) -ShareUrl $IsoShareUrl)
    if ($NoMicrosoftDownload) { Write-Info '-NoMicrosoftDownload: Microsoft is left out as a download source.' }
    for ($i = 0; $i -lt $order.Count; $i++) {
        $place = $order[$i]
        $found = $null
        if ($place -eq 'Given') {
            if (-not (Test-Path -LiteralPath $IsoPath)) { throw ('-IsoPath not found: {0}' -f $IsoPath) }
            $given = (Resolve-Path -LiteralPath $IsoPath).ProviderPath
            Write-Info ('Checking the image given with -IsoPath: {0}' -f $given)
            if (Test-RepairSource -Path $given -Platform $Platform) { $found = $given }
        }
        elseif ($place -eq 'Local') { $found = Resolve-LocalImage -Platform $Platform }
        elseif ($place -eq 'Microsoft') { $found = Resolve-MicrosoftImage -Platform $Platform }
        elseif ($place -eq 'Share') { $found = Resolve-ShareIso -Platform $Platform }

        if ($found) { return $found }
        # Under -WhatIf, a download that a real run would make ends the search: it is the answer
        if ($DownloadPlanned) { return $null }
        $next = if ($i + 1 -lt $order.Count) { $RepairSourceNames[$order[$i + 1]] } else { 'Windows Update' }
        Write-Info ('No usable image from {0}; trying {1}.' -f $RepairSourceNames[$place], $next) Yellow
    }
    return $null
}
#endregion

#region Repair
function Mount-RepairIso {
    param([string]$Path)
    $image = Get-DiskImage -ImagePath $Path
    if (-not $image.Attached) {
        Add-PendingUndo -Kind MountedImage -Data @{ Path = $Path }
        $null = Mount-DiskImage -ImagePath $Path -WhatIf:$false
    }
    for ($i = 0; $i -lt 15; $i++) {
        $letter = (Get-DiskImage -ImagePath $Path | Get-Volume).DriveLetter
        if ($letter) { return ('{0}:' -f $letter) }
        Start-Sleep -Seconds 1
    }
    throw ('Mounted {0} but it got no drive letter.' -f $Path)
}

function Get-InstallImageFile {
    # The install image on a mounted ISO: Path and Kind (WIM or ESD, as DISM's /Source wants it)
    param([string]$Drive)
    foreach ($candidate in @(@('install.wim', 'WIM'), @('install.esd', 'ESD'))) {
        $path = Join-Path $Drive ('sources\' + $candidate[0])
        if (Test-Path -LiteralPath $path) { return [pscustomobject]@{ Path = $path; Kind = $candidate[1] } }
    }
    return $null
}

function Select-InstallImage {
    # Picks the image in install.wim/esd that matches this machine's edition and installation type
    param([string]$ImageFile, $Platform)

    # Microsoft's install ESDs also hold setup media and WinPE images; only Windows images count
    $images = @(Get-WindowsImage -ImagePath $ImageFile | ForEach-Object {
            Get-WindowsImage -ImagePath $ImageFile -Index $_.ImageIndex
        } | Where-Object { $_.InstallationType -in 'Client', 'Server', 'Server Core' })
    if (-not $images) { throw ('No Windows images found in {0}' -f $ImageFile) }

    $sameType = @($images | Where-Object { $_.InstallationType -eq $Platform.InstallationType })
    if (-not $sameType) { $sameType = $images }

    # The machine's own edition first. Then its twin (Enterprise LTSC and IoT Enterprise LTSC are
    # the same files under two names), then the edition every image set has.
    $wanted = Get-EditionFamily $Platform.EditionID
    $choices = @($wanted)
    if ($wanted -match '^IoT(.+)$') { $choices += $Matches[1] }
    elseif ($wanted -match '^EnterpriseS') { $choices += 'IoT' + $wanted }
    $choices += if ($Platform.IsServer) { 'ServerDatacenter', 'ServerStandard' } else { 'Professional', 'Enterprise' }

    $pick = $null
    foreach ($choice in $choices) {
        $pick = $sameType | Where-Object { (Get-EditionFamily $_.EditionId) -eq $choice } | Select-Object -First 1
        if ($pick) { break }
    }
    if (-not $pick) { $pick = $sameType | Select-Object -First 1 }

    [pscustomobject]@{
        Index        = $pick.ImageIndex
        Name         = $pick.ImageName
        EditionId    = $pick.EditionId
        Build        = ([version]$pick.Version).Build
        ExactEdition = (Get-EditionFamily $pick.EditionId) -eq $wanted
    }
}

function Invoke-OnlineRepair {
    # DISM /RestoreHealth with Windows Update as the source. On WSUS-managed machines the repair
    # source policy is pointed at Windows Update for the run and put back afterwards.
    $servicingKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Servicing'
    $auKey = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU'
    $usesWsus = $false
    $auSettings = Get-ItemProperty -Path $auKey -ErrorAction SilentlyContinue
    if ($auSettings -and $auSettings.PSObject.Properties['UseWUServer'] -and $auSettings.UseWUServer -eq 1) { $usesWsus = $true }

    $saved = @{}
    $keyExisted = Test-Path $servicingKey
    if ($keyExisted) {
        $current = Get-ItemProperty -Path $servicingKey
        foreach ($name in 'RepairContentServerSource', 'UseWindowsUpdate') {
            if ($current.PSObject.Properties[$name]) { $saved[$name] = $current.$name }
        }
    }
    $blocksWu = $saved.ContainsKey('UseWindowsUpdate') -and $saved['UseWindowsUpdate'] -eq 2
    $changed = $false

    try {
        if ($usesWsus -or $blocksWu) {
            Write-Info 'Repair content normally comes from WSUS or is blocked by policy; allowing Windows Update for this repair.' Yellow
            Add-PendingUndo -Kind ServicingPolicy -Data @{ KeyExisted = $keyExisted; Saved = $saved }
            $changed = $true
            if (-not $keyExisted) { New-Item -Path $servicingKey -Force -WhatIf:$false | Out-Null }
            Set-ItemProperty -Path $servicingKey -Name RepairContentServerSource -Value 2 -Type DWord -WhatIf:$false
            if ($blocksWu) { Remove-ItemProperty -Path $servicingKey -Name UseWindowsUpdate -WhatIf:$false }
        }
        $code = Invoke-Native -FilePath 'dism.exe' -ArgumentList @('/Online', '/Cleanup-Image', '/RestoreHealth') -Activity 'Repairing the component store from Windows Update'
    }
    finally {
        if ($changed) {
            Restore-ServicingPolicy -KeyExisted $keyExisted -Saved $saved
            Remove-PendingUndo -Kind ServicingPolicy
            Write-Info 'Repair source policy put back.' DarkGray
        }
    }
    return $code
}

function Invoke-ComponentRepair {
    param($Platform)

    if (-not $Platform.DismRestoreHealth) {
        # Windows 7 and Server 2008 R2: no DISM /RestoreHealth, no image mounting. SFC repairs
        # from the machine's own component store.
        Write-Info ('{0} has no DISM /RestoreHealth; running the System File Checker only.' -f $Platform.Family) Yellow
        if ($WhatIfPreference) { Write-Info 'What if: sfc /scannow'; return }
        $null = Invoke-Native -FilePath 'sfc.exe' -ArgumentList @('/scannow') -Activity 'System File Checker'
        Copy-Item -LiteralPath (Join-Path $env:windir 'Logs\CBS\CBS.log') -Destination $RunLogFolder -ErrorAction SilentlyContinue -WhatIf:$false
        $script:StepNote = 'SFC only (no DISM /RestoreHealth on this Windows version)'
        return
    }

    if (Test-PendingReboot) {
        Write-WarningBox 'A restart is already pending; DISM may not be able to repair until after it.'
    }

    $iso = Resolve-RepairIso -Platform $Platform
    if ($WhatIfPreference) {
        $what = if ($iso) { $iso } elseif ($DownloadPlanned) { '{0} (after downloading it)' -f $DownloadPlanned } else { 'Windows Update (no usable ISO or image)' }
        Write-Info ('What if: DISM /RestoreHealth from {0}, then sfc /scannow' -f $what)
        return
    }

    $code = Invoke-Native -FilePath 'dism.exe' -ArgumentList @('/Online', '/Cleanup-Image', '/CheckHealth') -Activity 'Checking the component store'
    $repaired = $false
    $notes = @()

    if ($iso) {
        $mounted = $false
        try {
            if ([IO.Path]::GetExtension($iso) -eq '.iso') {
                Write-Info ('Mounting {0}' -f $iso)
                $drive = Mount-RepairIso -Path $iso
                $mounted = $true
                $install = Get-InstallImageFile -Drive $drive
                if (-not $install) { throw ('{0} has no sources\install.wim or install.esd' -f $iso) }
                $where = '{0} on {1}' -f (Split-Path $iso -Leaf), $drive
            }
            else {
                # An install image downloaded from Microsoft: DISM reads it directly
                $install = [pscustomobject]@{ Path = $iso; Kind = [IO.Path]::GetExtension($iso).TrimStart('.').ToUpperInvariant() }
                $where = Split-Path $iso -Leaf
            }
            $imageFile = $install.Path
            $kind = $install.Kind

            $image = Select-InstallImage -ImageFile $imageFile -Platform $Platform
            Write-BoxedText -Title 'REPAIR SOURCE' -Messages @(
                ('Source:  {0}' -f $where),
                ('Image:   {0} {1} (index {2})' -f $kind, $image.Name, $image.Index),
                ('Machine: {0}, build {1}' -f $Platform.EditionID, $Platform.Build)
            ) -ForegroundColor White
            if (-not $image.ExactEdition) {
                Write-Info ('The source has no {0} image; using {1}.' -f $Platform.EditionID, $image.EditionId) Yellow
                $notes += ('edition fallback {0}' -f $image.EditionId)
            }
            if ($image.Build -ne $Platform.Build) {
                Write-Info ('The source is build {0} and this machine is {1}; files changed by later updates come from Windows Update.' -f $image.Build, $Platform.Build) Yellow
            }

            $source = '/Source:{0}:{1}:{2}' -f $kind, $imageFile, $image.Index
            $code = Invoke-Native -FilePath 'dism.exe' -ArgumentList @('/Online', '/Cleanup-Image', '/RestoreHealth', $source, '/LimitAccess') -Activity ('Repairing the component store from {0}' -f (Split-Path $iso -Leaf))
            if ($code -eq 0 -or $code -eq 3010) {
                $repaired = $true
                $notes += ('repaired from {0} index {1}' -f (Split-Path $iso -Leaf), $image.Index)
            }
            else {
                Write-WarningBox ('DISM could not repair everything from {0} (exit code 0x{1:X8}).' -f (Split-Path $iso -Leaf), $code)
            }
        }
        catch {
            Write-WarningBox ('Repair from {0} failed: {1}' -f (Split-Path $iso -Leaf), $_.Exception.Message)
        }
        finally {
            if ($mounted) {
                Dismount-DiskImage -ImagePath $iso -WhatIf:$false | Out-Null
                Remove-PendingUndo -Kind MountedImage
                Write-Info 'ISO dismounted.' DarkGray
            }
        }
    }

    if (-not $repaired) {
        $why = if ($iso) { 'The local image does not have every file needed, so DISM' } else { 'No usable ISO or image for this machine, so DISM' }
        Write-BoxedText -Title 'REPAIR FROM WINDOWS UPDATE' -Messages @(
            $why,
            'downloads the missing components from Windows Update.'
        ) -ForegroundColor DarkYellow
        $code = Invoke-OnlineRepair
        if ($code -eq 0 -or $code -eq 3010) {
            $repaired = $true
            $notes += 'repaired from Windows Update'
        }
        else {
            $notes += ('DISM exit code {0}' -f $code)
        }
    }

    Write-BoxedText -Title 'SYSTEM FILE CHECK' -ForegroundColor White
    $null = Invoke-Native -FilePath 'sfc.exe' -ArgumentList @('/scannow') -Activity 'System File Checker'

    foreach ($log in @((Join-Path $env:windir 'Logs\CBS\CBS.log'), (Join-Path $env:windir 'Logs\DISM\dism.log'))) {
        Copy-Item -LiteralPath $log -Destination $RunLogFolder -ErrorAction SilentlyContinue -WhatIf:$false
    }

    if (-not $repaired) { Set-StepOutcome -Status Warning -Note ($notes -join '; ') }
    else { $script:StepNote = $notes -join '; ' }
}
#endregion

#region Volumes
function Get-VolumeCheckPlan {
    # What the volume step does with each fixed volume. Pure, so it can be tested anywhere.
    #   Full    chkdsk /f: at once when nothing is using the volume, otherwise at the next
    #           restart, before Windows starts. The default; -SkipBootCheck turns it off.
    #   Scan    online scan (Windows 8 and later); repairs only what the scan reports
    #   Chkdsk  read-only chkdsk (before Windows 8); a full check only if it finds errors
    #   Skip    no check for this file system; Reason says why
    param([object[]]$Volumes = @(), [bool]$BootCheck = $true, [bool]$Modern = $true)
    foreach ($volume in $Volumes) {
        $fileSystem = [string]$volume.FileSystem
        $action = 'Skip'
        $reason = ''
        if (-not $fileSystem) { $reason = 'no file system Windows can read (RAW, or locked)' }
        elseif ($BootCheck) {
            if ($fileSystem -in 'NTFS', 'FAT', 'FAT32', 'exFAT') { $action = 'Full' }
            else { $reason = 'chkdsk does not check {0}' -f $fileSystem }
        }
        elseif ($fileSystem -ne 'NTFS') { $reason = 'no online scan for {0}' -f $fileSystem }
        elseif ($Modern) { $action = 'Scan' }
        else { $action = 'Chkdsk' }
        [pscustomobject]@{ Letter = [string]$volume.Letter; FileSystem = $fileSystem; Action = $action; Reason = $reason }
    }
}

function Invoke-FullVolumeCheck {
    # chkdsk /f through WMI (Win32_Volume, which Windows 7 already has): it asks no question, in
    # any language. A volume nothing is using is checked at once. A volume in use, the Windows
    # volume always, stays mounted and is checked at the next restart, before Windows starts.
    # Repair-Volume -OfflineScanAndFix is not used: it dismounts a data volume under the
    # programs that have files open on it.
    # Returns Now, AtRestart or Failed; None when a preview or the user's answer left it out.
    param([string]$Letter)
    $drive = '{0}:' -f $Letter
    if (-not (Confirm-Action $drive 'Full disk check: now if nothing is using the volume, otherwise at the next restart')) { return 'None' }
    try {
        $volume = Get-CimInstance Win32_Volume -Filter ("DriveLetter='{0}'" -f $drive)
        if (-not $volume) { throw 'Windows lists no volume for this drive letter' }
        $since = Get-Date
        $answer = Invoke-CimMethod -InputObject $volume -MethodName Chkdsk -WhatIf:$false -Confirm:$false -Arguments @{
            FixErrors = $true; VigorousIndexCheck = $true; SkipFolderCycle = $false
            ForceDismount = $false; RecoverBadSectors = $false; OkToRunAtBootUp = $true
        }
        $code = [int]$answer.ReturnValue
    }
    catch {
        Write-Info ('  {0} could not be checked: {1}' -f $drive, $_.Exception.Message) Yellow
        return 'Failed'
    }
    if ($code -eq 1) {
        Write-Info ('  {0} is in use: it is checked at the next restart, before Windows starts' -f $drive) Yellow
        return 'AtRestart'
    }
    if ($code -ne 0) {
        $why = switch ($code) {
            2 { 'chkdsk does not support its file system' }
            3 { 'its file system is not known' }
            4 { 'there is no media in the drive' }
            default { 'chkdsk error {0}' -f $code }
        }
        Write-Info ('  {0} could not be checked: {1}' -f $drive, $why) Yellow
        return 'Failed'
    }
    Write-Info ('  {0} checked now (nothing was using it)' -f $drive)
    # What chkdsk found is in the Application log (it writes none for FAT volumes). Its headline
    # lines are shown; the indented counts and timings are left out.
    try {
        $logged = Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = 'Chkdsk'; StartTime = $since.AddSeconds(-2) } -ErrorAction Stop |
            Where-Object { $_.Message -match ('\b{0}:' -f $Letter) } | Select-Object -First 1
        if ($logged) {
            foreach ($line in @($logged.Message -split '\r?\n' | Where-Object { $_ -match '^\S' })) { Write-Info ('    ' + $line.TrimEnd()) DarkGray }
        }
    }
    catch { Write-Verbose ('No chkdsk report for {0}: {1}' -f $drive, $_.Exception.Message) }
    return 'Now'
}

function Invoke-VolumeRepair {
    # Repair-Volume arrived with Windows 8 / Server 2012; before that it is chkdsk
    $modern = [bool](Get-Command -Name Repair-Volume -ErrorAction SilentlyContinue)
    $plan = @(Get-VolumeCheckPlan -Volumes @(Get-FixedVolume -Detail) -BootCheck (-not $SkipBootCheck) -Modern $modern)
    if ($SkipBootCheck) { Write-Info 'No full disk check (-SkipBootCheck): the NTFS volumes are scanned while Windows runs.' DarkGray }
    $atRestart = @()
    $checked = @()
    $planned = @()
    $failed = @()
    $notes = @()
    $clean = 0
    $number = 0
    foreach ($item in $plan) {
        $number++
        $letter = $item.Letter
        $drive = '{0}:' -f $letter
        if ($item.Action -eq 'Skip') {
            Write-Info ('{0} is not checked: {1}' -f $drive, $item.Reason) DarkGray
            $notes += ('{0} not checked' -f $drive)
            continue
        }
        Set-UiProgress -Activity ('Checking volume {0}' -f $drive) -Status ('Volume {0} of {1}' -f $number, $plan.Count)
        $outcome = $null
        if ($item.Action -eq 'Full') {
            Write-Info ('Full check of {0} ({1})' -f $drive, $item.FileSystem)
            $outcome = Invoke-FullVolumeCheck -Letter $letter
        }
        elseif ($item.Action -eq 'Scan') {
            Write-Info ('Scanning {0}' -f $drive)
            $state = [string](Repair-Volume -DriveLetter $letter -Scan -WhatIf:$false)
            Write-Info ('  {0} {1}' -f $drive, $state)
            if ($state -eq 'SpotFixNeeded') {
                if (Confirm-Action $drive 'Spot fix (may take the volume offline briefly, or run at restart for the system drive)') {
                    Repair-Volume -DriveLetter $letter -SpotFix -WhatIf:$false | Out-Null
                }
                $notes += ('{0} spot fix' -f $drive)
            }
            elseif ($state -eq 'FullRepairNeeded') { $outcome = Invoke-FullVolumeCheck -Letter $letter }
            else { $clean++ }
        }
        else {
            # Read-only chkdsk. Exit code 3 = errors it did not fix: those get the full check.
            $code = Invoke-Native -FilePath 'chkdsk.exe' -ArgumentList @($drive)
            Write-Info ('  {0} chkdsk exit code {1}' -f $drive, $code)
            if ($code -ge 3) { $outcome = Invoke-FullVolumeCheck -Letter $letter }
            else { $clean++ }
        }
        if ($outcome -eq 'AtRestart') { $atRestart += $drive }
        elseif ($outcome -eq 'Now') { $checked += $drive }
        elseif ($outcome -eq 'Failed') { $failed += $drive }
        elseif ($outcome -eq 'None') {
            if ($WhatIfPreference) { $planned += $drive } else { $notes += ('{0} left alone' -f $drive) }
        }
    }
    if ($atRestart) {
        Write-Info ('The next restart takes longer: the disk check of {0} runs before Windows starts.' -f ($atRestart -join ', ')) Yellow
    }
    $parts = @()
    if ($atRestart) { $parts += ('check at restart: {0}' -f ($atRestart -join ', ')) }
    if ($checked) { $parts += ('checked: {0}' -f ($checked -join ', ')) }
    if ($planned) { $parts += ('full check: {0}' -f ($planned -join ', ')) }
    if ($clean) { $parts += ('{0} volume(s) scanned, no errors' -f $clean) }
    if ($failed) { $parts += ('could not check: {0}' -f ($failed -join ', ')) }
    $parts += $notes
    if (-not $parts) { $parts = @('no fixed volumes') }
    if ($failed) { Set-StepOutcome -Status Warning -Note ($parts -join '; ') }
    else { $script:StepNote = $parts -join '; ' }
}
#endregion

#region Cleanup
function Remove-OldFiles {
    # Deletes files under each path (wildcards allowed) last written before the cutoff, then the
    # folders left empty. One -WhatIf line per folder instead of one per file.
    param([string[]]$Path, [int]$OlderThanDays = 0, [string]$Filter = '*')
    $cutoff = (Get-Date).AddDays(-$OlderThanDays)
    foreach ($pattern in $Path) {
        foreach ($folder in @(Get-Item -Path $pattern -Force -ErrorAction SilentlyContinue)) {
            if (-not $folder.PSIsContainer) { continue }
            $files = @(Get-ChildItem -LiteralPath $folder.FullName -Filter $Filter -File -Recurse -Force -ErrorAction SilentlyContinue |
                    Where-Object { $_.LastWriteTime -lt $cutoff })
            if (-not $files) { continue }
            $bytes = ($files | Measure-Object -Property Length -Sum).Sum
            $age = if ($OlderThanDays -gt 0) { ' older than {0} day(s)' -f $OlderThanDays } else { '' }
            if (-not (Confirm-Action $folder.FullName ('Delete {0} file(s){1}, {2}' -f $files.Count, $age, (Format-Size $bytes)))) { continue }

            $files | Remove-Item -Force -ErrorAction SilentlyContinue -WhatIf:$false
            Get-ChildItem -LiteralPath $folder.FullName -Directory -Recurse -Force -ErrorAction SilentlyContinue |
                Sort-Object { $_.FullName.Length } -Descending |
                Where-Object { -not (Get-ChildItem -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue | Select-Object -First 1) } |
                Remove-Item -Force -ErrorAction SilentlyContinue -WhatIf:$false
            Write-Info ('{0}: {1} file(s), {2}' -f $folder.FullName, $files.Count, (Format-Size $bytes))
        }
    }
}

function Remove-Folder {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return }
    if (Confirm-Action $Path 'Delete folder') {
        Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction SilentlyContinue -WhatIf:$false
        Write-Info ('Deleted {0}' -f $Path)
    }
}

function Invoke-EventLogArchive {
    $archive = Join-Path $RunLogFolder 'EventLogs'
    $logs = @(Get-WinEvent -ListLog * -ErrorAction SilentlyContinue | Where-Object { $_.RecordCount -gt 0 })
    if (-not (Confirm-Action $archive ('Export {0} event log(s) here, then clear them' -f $logs.Count))) { return }

    New-Item -Path $archive -ItemType Directory -Force -WhatIf:$false | Out-Null
    $invalid = [regex]('[{0}]' -f [regex]::Escape(-join [IO.Path]::GetInvalidFileNameChars()))
    # Through Windows' own event log interface and not wevtutil.exe: what a console program
    # writes to its error output goes into the transcript as a PowerShell error with this
    # script's line number, also when it is redirected to $null
    $session = [Diagnostics.Eventing.Reader.EventLogSession]::GlobalSession
    $failed = 0
    $number = 0
    foreach ($log in $logs) {
        $number++
        Set-UiProgress -Activity 'Archiving and clearing event logs' -Status $log.LogName -Percent (100.0 * $number / $logs.Count)
        $file = Join-Path $archive ($invalid.Replace($log.LogName, '_') + '.evtx')
        try {
            # The export does not replace a file that is there
            if (Test-Path -LiteralPath $file) { Remove-Item -LiteralPath $file -Force -WhatIf:$false }
            $session.ExportLog($log.LogName, [Diagnostics.Eventing.Reader.PathType]::LogName, '*', $file)
            $session.ClearLog($log.LogName)
        }
        catch {
            $failed++
            Write-Verbose ('Event log {0} not archived or cleared: {1}' -f $log.LogName, $_.Exception.Message)
        }
    }
    Write-Info ('Archived and cleared {0} log(s) to {1}; {2} could not be exported or cleared.' -f ($logs.Count - $failed), $archive, $failed)
}

function Clear-UpdateDownloadCache {
    $download = Join-Path $env:windir 'SoftwareDistribution\Download'
    if (-not (Test-Path -LiteralPath $download)) { return }
    if (-not (Confirm-Action $download 'Stop Windows Update and BITS, delete the update download cache')) { return }
    $services = @('wuauserv', 'bits')
    try {
        Add-PendingUndo -Kind StoppedServices -Data @{ Names = $services }
        foreach ($name in $services) { Stop-Service -Name $name -Force -ErrorAction SilentlyContinue -WhatIf:$false }
        Remove-OldFiles -Path $download -OlderThanDays 0
    }
    finally {
        foreach ($name in $services) { Start-Service -Name $name -ErrorAction SilentlyContinue -WhatIf:$false }
        Remove-PendingUndo -Kind StoppedServices
    }
}

function Remove-OldProfiles {
    $cutoff = (Get-Date).AddDays(-$ProfileAge)
    $me = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $profiles = @(Get-CimInstance Win32_UserProfile | Where-Object {
            -not $_.Special -and -not $_.Loaded -and $_.SID -ne $me -and $_.SID -notmatch '-500$' -and
            $_.LastUseTime -and $_.LastUseTime -lt $cutoff
        })
    if (-not $profiles) { Write-Info ('No profiles unused for {0} days.' -f $ProfileAge); return }
    foreach ($userProfile in $profiles) {
        if (Confirm-Action $userProfile.LocalPath ('Delete user profile (last used {0:yyyy-MM-dd})' -f $userProfile.LastUseTime)) {
            try {
                Remove-CimInstance -InputObject $userProfile -WhatIf:$false
                Write-Info ('Deleted profile {0}' -f $userProfile.LocalPath)
            }
            catch {
                Write-Warning ('Could not delete {0}: {1}' -f $userProfile.LocalPath, $_.Exception.Message)
            }
        }
    }
}

function Invoke-Cleanup {
    if (-not $SkipEventLogs) {
        Write-Section 'Event logs'
        Invoke-EventLogArchive
    }

    Write-Section 'Windows Update download cache'
    Clear-UpdateDownloadCache
    # What a Windows Update repair set aside, once it is old enough not to be wanted back
    foreach ($backup in @((Join-Path $env:windir ('SoftwareDistribution' + $UpdateBackupSuffix)), (Join-Path $env:windir ('System32\catroot2' + $UpdateBackupSuffix)))) {
        $kept = Get-Item -LiteralPath $backup -Force -ErrorAction SilentlyContinue
        if ($kept -and $kept.LastWriteTime -lt (Get-Date).AddDays(-$UpdateBackupAge)) { Remove-Folder -Path $backup }
    }

    Write-Section 'Temp files, logs and dumps'
    Remove-OldFiles -Path (Join-Path $env:windir 'Temp') -OlderThanDays $DaysToDelete
    Remove-OldFiles -Path (Join-Path $UsersRoot '*\AppData\Local\Temp') -OlderThanDays $DaysToDelete
    Remove-OldFiles -Path (Join-Path $env:windir 'Logs\CBS') -Filter '*.log'
    Remove-OldFiles -Path (Join-Path $env:SystemDrive 'inetpub\logs\LogFiles') -OlderThanDays $IisLogAge
    Remove-OldFiles -Path (Join-Path $env:windir 'minidump')
    Remove-OldFiles -Path (Join-Path $env:windir 'Prefetch')
    Remove-OldFiles -Path (Join-Path $env:ProgramData 'Microsoft\Windows\WER')
    Remove-OldFiles -Path (Join-Path $UsersRoot '*\AppData\Local\Microsoft\Windows\WER')
    $memoryDump = Join-Path $env:windir 'memory.dmp'
    if ((Test-Path -LiteralPath $memoryDump) -and (Confirm-Action $memoryDump 'Delete crash dump')) {
        Remove-Item -LiteralPath $memoryDump -Force -ErrorAction SilentlyContinue -WhatIf:$false
    }
    foreach ($folder in $LeftoverFolders) { Remove-Folder -Path $folder }

    if (-not $SkipBrowserCache) {
        Write-Section 'Browser and Remote Desktop caches'
        foreach ($cache in @('INetCache', 'INetCookies', 'Temporary Internet Files', 'IECompatCache', 'IECompatUaCache', 'IEDownloadHistory')) {
            Remove-OldFiles -Path (Join-Path $UsersRoot ('*\AppData\Local\Microsoft\Windows\' + $cache))
        }
        Remove-OldFiles -Path (Join-Path $UsersRoot '*\AppData\Local\Microsoft\Terminal Server Client\Cache')
    }

    if (-not $SkipRecycleBin) {
        Write-Section 'Recycle bins'
        foreach ($letter in Get-FixedVolume) {
            # Fails on a drive with no recycle bin, and on Server Core, which has no shell
            try { Clear-RecycleBin -DriveLetter $letter -Force -ErrorAction Stop }
            catch { Write-Verbose ('Recycle bin on {0}: {1}' -f $letter, $_.Exception.Message) }
        }
    }

    if (-not $SkipProfileCleanup) {
        Write-Section ('User profiles unused for {0} days' -f $ProfileAge)
        Remove-OldProfiles
    }

    # Shadow copies are what System Restore and Previous Versions work from, so they go only
    # when asked for
    if ($DeleteShadowCopies -and -not $SkipShadowCopies) {
        Write-Section 'VSS shadow copies'
        if (Confirm-Action 'All volumes' 'Delete all VSS shadow copies') {
            $null = Invoke-Native -FilePath 'vssadmin.exe' -ArgumentList @('Delete', 'Shadows', '/All', '/Quiet')
        }
    }
    else { Write-Info 'VSS shadow copies are kept (-DeleteShadowCopies deletes them).' DarkGray }

    $skipped = @()
    foreach ($name in 'SkipEventLogs', 'SkipBrowserCache', 'SkipRecycleBin', 'SkipProfileCleanup') {
        if ((Get-Variable -Name $name -ValueOnly).IsPresent) { $skipped += $name.Substring(4) }
    }
    if ($skipped) { $script:StepNote = 'skipped: ' + ($skipped -join ', ') }
}
#endregion

#region Windows Update and Disk Cleanup
# What a Windows Update error code says about where the trouble is. Only 'Agent' means Windows
# Update's own services, database and download store, which is what the repair resets. For
# every other kind a reset would change nothing, so none is made without being asked for.
# Codes that are not listed: 0x800F.... and 0x80073... are 'Servicing', other 0x8024.... are
# 'Agent' (see Get-UpdateErrorKind).
$UpdateErrorKinds = @{
    Network   = @('80072EE2', '80072EE7', '80072EFD', '80072EFE', '80072F8F', '80072F76', '80072F78', '80072AF9', '8024402C',
        '8024401B', '8024401C', '80244017', '80244018', '80244019', '8024401F', '80244021', '80244022', '80244023', '8024402F',
        '80240438', '80D02002', '80200053')
    Waiting   = @('80242014', '80070BC9', '8024A10A', '80240020', '80240016', '8024000B', '8024001E', '80070652')
    Servicing = @('80070570', '800706BE')
    DiskSpace = @('80070070')
    Policy    = @('8024002E', '8024500C')
    Access    = @('80070005', '80246017')
    Installer = @('80070643')
    Agent     = @('80070422', '80070424', '80080005', '8007000D', '80070002', '80070003')
}
$UpdateErrorAdvice = @{
    Network   = 'this machine could not reach its update server (network, DNS, proxy or firewall); Windows Update itself is not at fault'
    Waiting   = 'Windows is waiting for a restart, a sign-in or another installation to finish; restart and run it again'
    Servicing = 'the component store or the servicing stack is damaged, which the Component store repair step puts right'
    DiskSpace = 'the Windows drive is too full'
    Policy    = 'a policy on this machine blocks Windows Update or its update server'
    Access    = 'access was denied: updates cannot be installed from a remote session, and security software can block the update folders'
    Installer = "the update's own installer failed; Windows Update itself worked"
    Agent     = "an error in Windows Update's own services or files"
}
# The services Windows Update cannot work without, and how each starts on a healthy system
$UpdateServices = @(
    @{ Name = 'wuauserv'; Start = 'Manual' }
    @{ Name = 'bits'; Start = 'Manual' }
    @{ Name = 'cryptsvc'; Start = 'Automatic' }
    @{ Name = 'TrustedInstaller'; Start = 'Manual' }
)
# The BITS and Windows Update libraries Microsoft's reset procedure registers again
$UpdateLibraries = @(
    'atl.dll', 'urlmon.dll', 'mshtml.dll', 'shdocvw.dll', 'browseui.dll', 'jscript.dll', 'vbscript.dll', 'scrrun.dll',
    'msxml.dll', 'msxml3.dll', 'msxml6.dll', 'actxprxy.dll', 'softpub.dll', 'wintrust.dll', 'dssenh.dll', 'rsaenh.dll',
    'gpkcsp.dll', 'sccbase.dll', 'slbcsp.dll', 'cryptdlg.dll', 'oleaut32.dll', 'ole32.dll', 'shell32.dll', 'initpki.dll',
    'wuapi.dll', 'wuaueng.dll', 'wuaueng1.dll', 'wucltui.dll', 'wups.dll', 'wups2.dll', 'wuweb.dll', 'qmgr.dll',
    'qmgrprxy.dll', 'wucltux.dll', 'muweb.dll', 'wuwebv.dll', 'wudriver.dll'
)
# A folder the repair sets aside keeps its name with this ending; the cleanup step deletes it
# once it is older than $UpdateBackupAge days
$UpdateBackupSuffix = '.WinMaint.bak'
$UpdateBackupAge = 7
$UpdateRepaired = $false

function ConvertTo-ErrorCodeText {
    # A Windows error code as 0x8024402C, from a number (negative, as COM gives it) or from text
    # that holds one. '' for no code and for 0.
    param($Code)
    if ($null -eq $Code) { return '' }
    if ($Code -is [string]) {
        if ($Code -match '(?i)0x([0-9a-f]{8})') { return '0x' + $Matches[1].ToUpperInvariant() }
        if ($Code -notmatch '^\s*-?\d+\s*$') { return '' }
    }
    try { $value = [long]$Code } catch { return '' }
    if ($value -eq 0) { return '' }
    if ($value -lt 0) { $value += 4294967296 }
    return '0x{0:X8}' -f $value
}

function Get-UpdateErrorKind {
    # Where a Windows Update error comes from: Network, Waiting, Servicing, DiskSpace, Policy,
    # Access, Installer, Agent or Other (see $UpdateErrorKinds). Pure, for the tests.
    param($Code)
    $text = ConvertTo-ErrorCodeText $Code
    if (-not $text) { return 'Other' }
    $hex = $text.Substring(2)
    foreach ($kind in $UpdateErrorKinds.Keys) { if ($UpdateErrorKinds[$kind] -contains $hex) { return $kind } }
    if ($hex -match '^(800F|80073)') { return 'Servicing' }
    if ($hex -match '^8024') { return 'Agent' }
    return 'Other'
}

function Get-ErrorCodeText {
    # The Windows error code behind an error, as 0x........; '' when it carries none
    param($ErrorRecord)
    $text = ConvertTo-ErrorCodeText ([string]$ErrorRecord)
    if ($text) { return $text }
    $exception = $ErrorRecord.Exception
    while ($exception) {
        $text = ConvertTo-ErrorCodeText $exception.HResult
        # 0x8013.... are .NET's own codes and 0x80004005 is "unspecified": neither says anything
        if ($text -and $text -notmatch '^0x8013' -and $text -ne '0x80004005') { return $text }
        $exception = $exception.InnerException
    }
    return ''
}

function Format-UpdateFailure {
    # One line for a Windows Update action that failed: the code, what kind of error it is and
    # the message that came with it
    param([string]$What, [string]$Code, [string]$Message)
    $text = if ($Code) { '{0} failed with {1}' -f $What, $Code } else { '{0} failed' -f $What }
    $advice = $UpdateErrorAdvice[(Get-UpdateErrorKind $Code)]
    if ($advice) { $text += ': ' + $advice }
    if ($Message) { $text += ' (' + $Message.Trim() + ')' }
    return $text
}

function Get-UpdateService {
    # The services Windows Update needs: there or not, and how each is set to start
    foreach ($entry in $UpdateServices) {
        $service = Get-CimInstance Win32_Service -Filter ("Name='{0}'" -f $entry.Name) -ErrorAction SilentlyContinue
        [pscustomobject]@{
            Name      = $entry.Name
            Exists    = [bool]$service
            StartMode = $(if ($service) { [string]$service.StartMode } else { '' })
            Default   = $entry.Start
        }
    }
}

function Get-UpdateHistory {
    # The newest entries of Windows Update's own history, newest first. Operation 1 is an
    # installation; result 2 is succeeded, 3 succeeded with errors, 4 failed, 5 aborted.
    param([int]$Count = 60)
    try {
        $searcher = (New-Object -ComObject Microsoft.Update.Session).CreateUpdateSearcher()
        $total = $searcher.GetTotalHistoryCount()
        if ($total -le 0) { return }
        foreach ($entry in @($searcher.QueryHistory(0, [Math]::Min($total, $Count)))) {
            [pscustomobject]@{
                Date      = ([datetime]$entry.Date).ToLocalTime()
                Title     = [string]$entry.Title
                Operation = [int]$entry.Operation
                Result    = [int]$entry.ResultCode
                Code      = ConvertTo-ErrorCodeText $entry.HResult
            }
        }
    }
    catch { Write-Verbose ('Windows Update history not readable: {0}' -f $_.Exception.Message) }
}

function Get-UpdateAgentError {
    # '' when Windows Update's own interface answers, otherwise the error code it gives:
    # 0x80080005 when its service cannot start, for one. A service that cannot start takes
    # about two minutes to say so.
    try {
        $null = (New-Object -ComObject Microsoft.Update.Session).CreateUpdateSearcher().GetTotalHistoryCount()
        return ''
    }
    catch {
        Write-Verbose ('Windows Update does not answer: {0}' -f $_.Exception.Message)
        return (Get-ErrorCodeText $_)
    }
}

function Get-UpdateRepairReason {
    # Why Windows Update counts as not working, from its services, from the error its own
    # interface gives when it does not answer (Get-UpdateAgentError) and from its history
    # (newest first). One entry per reason; Repair says whether the reset can put it right.
    # Nothing when it looks healthy. Pure, for the tests.
    param([object[]]$Services = @(), [object[]]$History = @(), [datetime]$Now = (Get-Date), [int]$Days = 60, [string]$AgentError = '')
    foreach ($service in $Services) {
        if (-not $service.Exists) {
            [pscustomobject]@{ Text = 'the {0} service is missing' -f $service.Name; Repair = $false }
        }
        elseif ($service.StartMode -eq 'Disabled') {
            [pscustomobject]@{ Text = 'the {0} service is disabled' -f $service.Name; Repair = $true }
        }
    }
    # It does not answer, with an error of its own (0x80080005: its service cannot start). An
    # error of another kind, access denied for one, is not something the reset would mend; the
    # search then fails with it and says what it means.
    if ($AgentError -and (Get-UpdateErrorKind $AgentError) -eq 'Agent') {
        [pscustomobject]@{ Text = 'Windows Update does not answer ({0})' -f $AgentError; Repair = $true }
    }
    # The three newest installations that came to an end: all failed, each with an error of
    # Windows Update's own. A failure for another reason (network, a restart that is due, the
    # update's own installer) is not a fault the reset would mend.
    $latest = @($History | Where-Object { $_.Operation -eq 1 -and $_.Result -ge 2 -and $_.Date -gt $Now.AddDays(-$Days) } | Select-Object -First 3)
    if ($latest.Count -eq 3 -and -not @($latest | Where-Object { $_.Result -ne 4 -or (Get-UpdateErrorKind $_.Code) -ne 'Agent' })) {
        $codes = @($latest | ForEach-Object { $_.Code } | Select-Object -Unique) -join ', '
        [pscustomobject]@{ Text = 'the last 3 update installations failed ({0})' -f $codes; Repair = $true }
    }
}

function Rename-UpdateStore {
    # Sets a Windows Update folder aside under its name plus $UpdateBackupSuffix (the one an
    # earlier repair left is deleted first), so that Windows builds a new one. The services that
    # hold it open are stopped again before each try: Windows starts some of them by itself
    # within seconds. True when the folder is out of the way.
    param([string]$Path, [string[]]$Service = @())
    if (-not (Test-Path -LiteralPath $Path)) { return $true }
    $backup = $Path + $UpdateBackupSuffix
    for ($attempt = 1; $attempt -le 3; $attempt++) {
        foreach ($name in $Service) { Stop-Service -Name $name -Force -ErrorAction SilentlyContinue -WhatIf:$false }
        try {
            if (Test-Path -LiteralPath $backup) { Remove-Item -LiteralPath $backup -Recurse -Force -ErrorAction Stop -WhatIf:$false }
            Rename-Item -LiteralPath $Path -NewName (Split-Path $backup -Leaf) -ErrorAction Stop -WhatIf:$false
            # The date the cleanup step goes by
            (Get-Item -LiteralPath $backup -Force).LastWriteTime = Get-Date
            return $true
        }
        catch {
            Write-Verbose ('{0} not set aside at try {1}: {2}' -f $Path, $attempt, $_.Exception.Message)
            Start-Sleep -Seconds 3
        }
    }
    return (-not (Test-Path -LiteralPath $Path))
}

function Invoke-UpdateRepair {
    # Resets Windows Update the way Microsoft does it: "Reset Windows Update components manually"
    # on Microsoft Learn, and Windows_WUA_Update_Reset.ps1 in Azure/azure-support-scripts. The
    # update services are stopped, the BITS queue files deleted, SoftwareDistribution and
    # catroot2 set aside so that Windows builds new ones, the update libraries registered again
    # and the services started. Left out on purpose, because they change more than Windows
    # Update: netsh winsock reset, the WinHTTP proxy, the services' security descriptors and the
    # update policy keys. Sets $UpdateRepaired when the reset was made.
    param([string]$Reason)
    Write-Section 'Windows Update repair'
    Write-Info ('Why: {0}.' -f $Reason)
    if (-not (Confirm-Action 'Windows Update' 'Repair: stop the update services, set SoftwareDistribution and catroot2 aside, register the update libraries again, start the services')) { return }

    # A service that was disabled gets its usual start type back
    foreach ($service in @(Get-UpdateService | Where-Object { $_.Exists -and $_.StartMode -eq 'Disabled' })) {
        try {
            Set-Service -Name $service.Name -StartupType $service.Default -ErrorAction Stop -WhatIf:$false
            Write-Info ('  The {0} service was disabled; it is set to {1} again.' -f $service.Name, $service.Default)
        }
        catch { Write-Info ('  The {0} service is disabled and could not be changed: {1}' -f $service.Name, $_.Exception.Message) Yellow }
    }

    # UsoSvc and DoSvc (Windows 10 and later) start Windows Update again by themselves, so they
    # are stopped with it and started again afterwards if they were running
    $present = @('UsoSvc', 'wuauserv', 'bits', 'DoSvc', 'cryptsvc' | Where-Object { Get-Service -Name $_ -ErrorAction SilentlyContinue })
    $core = @('cryptsvc', 'bits', 'wuauserv' | Where-Object { $present -contains $_ })
    $startAgain = $core + @($present | Where-Object { $core -notcontains $_ -and (Get-Service -Name $_).Status -eq 'Running' })
    $stuck = @()
    try {
        Add-PendingUndo -Kind StoppedServices -Data @{ Names = $startAgain }
        Set-UiProgress -Activity 'Windows Update repair' -Status 'Stopping the update services'
        foreach ($name in $present) { Stop-Service -Name $name -Force -ErrorAction SilentlyContinue -WhatIf:$false }

        $queueFiles = @(Get-ChildItem -LiteralPath (Join-Path $env:ALLUSERSPROFILE 'Microsoft\Network\Downloader') -Filter 'qmgr*.dat' -Force -ErrorAction SilentlyContinue)
        if ($queueFiles) {
            $queueFiles | Remove-Item -Force -ErrorAction SilentlyContinue -WhatIf:$false
            Write-Info ('  Deleted {0} BITS queue file(s).' -f $queueFiles.Count)
        }

        Set-UiProgress -Activity 'Windows Update repair' -Status 'Setting SoftwareDistribution and catroot2 aside'
        foreach ($store in @(
                @{ Path = (Join-Path $env:windir 'SoftwareDistribution'); Service = @('UsoSvc', 'wuauserv', 'bits', 'DoSvc') }
                @{ Path = (Join-Path $env:windir 'System32\catroot2'); Service = @('cryptsvc') }
            )) {
            if (Rename-UpdateStore -Path $store.Path -Service @($store.Service | Where-Object { $present -contains $_ })) {
                Write-Info ('  Set aside {0} (kept as {1} for {2} days).' -f $store.Path, ((Split-Path $store.Path -Leaf) + $UpdateBackupSuffix), $UpdateBackupAge)
            }
            else {
                $stuck += (Split-Path $store.Path -Leaf)
                Write-Info ('  {0} is in use and could not be set aside.' -f $store.Path) Yellow
            }
        }

        # Libraries this Windows version does not have are passed over. On Windows 10 and later
        # most of them register themselves and regsvr32 says so; that is not an error.
        Set-UiProgress -Activity 'Windows Update repair' -Status 'Registering the update libraries'
        $regsvr = Join-Path $env:windir 'System32\regsvr32.exe'
        $found = 0
        $registered = 0
        foreach ($library in $UpdateLibraries) {
            $file = Join-Path $env:windir ('System32\' + $library)
            if (-not (Test-Path -LiteralPath $file)) { continue }
            $found++
            $process = Start-Process -FilePath $regsvr -ArgumentList @('/s', (ConvertTo-ArgumentText $file)) -Wait -PassThru -WindowStyle Hidden
            if ($process.ExitCode -eq 0) { $registered++ }
        }
        Write-Info ('  Registered {0} of the {1} update libraries this system has; the others register themselves.' -f $registered, $found)
    }
    finally {
        Set-UiProgress -Activity 'Windows Update repair' -Status 'Starting the update services'
        foreach ($name in $startAgain) { Start-Service -Name $name -ErrorAction SilentlyContinue -WhatIf:$false }
        Remove-PendingUndo -Kind StoppedServices
    }
    $script:UpdateRepaired = $true
    if ($stuck) { Write-Info ('Windows Update was reset, except for {0}.' -f ($stuck -join ' and ')) Yellow }
    else { Write-Info 'Windows Update was reset. Its list of installed updates starts again from empty.' Green }
}

function Get-UpdateSearchError {
    # The error that makes a search that came back a failed one; '' when it is fine. Windows
    # Update can end a search as "succeeded with errors" (result 3, where 2 is succeeded) and
    # name the error only in the result's warnings: one of the machine's update sources did not
    # answer (seen: 0x80240438 for an update server that could not be reached). With nothing
    # found that is a failed search; with updates found it is a warning. Pure, for the tests.
    param([int]$ResultCode, [int]$Count, [string[]]$Codes = @())
    if ($ResultCode -eq 2 -or $Count -gt 0) { return '' }
    $first = @($Codes | Where-Object { $_ }) | Select-Object -First 1
    if ($first) { return $first }
    return '0x80004005'
}

function Invoke-UpdateSearch {
    # Looks for updates. Returns them, or the error with its code and what kind of error it is;
    # Warnings holds the codes of a search that found updates although one source failed.
    # Windows Update's own interface is asked first, because it says when a search fails.
    # PSWindowsUpdate does not: with a Windows Update service that could not start, version
    # 2.2.1.5 waited four minutes and returned nothing and no error, and with an update server
    # that could not be reached it reported 0 updates. Both read as "no updates". It is only
    # asked for the list when there is something to list.
    Set-UiProgress -Activity 'Windows Update' -Status 'Looking for updates'
    try {
        $found = (New-Object -ComObject Microsoft.Update.Session).CreateUpdateSearcher().Search('IsInstalled=0 and IsHidden=0')
        $codes = @()
        if ([int]$found.ResultCode -ne 2) {
            foreach ($warning in $found.Warnings) { $codes += ConvertTo-ErrorCodeText ([int]$warning.HResult) }
            $codes = @($codes | Where-Object { $_ } | Select-Object -Unique)
        }
        $code = Get-UpdateSearchError -ResultCode ([int]$found.ResultCode) -Count ([int]$found.Updates.Count) -Codes $codes
        if ($code) {
            return [pscustomobject]@{ Failed = $true; Updates = @(); Code = $code; Kind = (Get-UpdateErrorKind $code); Message = 'the search ended with errors and found nothing'; Warnings = @() }
        }
        $updates = @()
        if ($found.Updates.Count -gt 0) { $updates = @(Get-WindowsUpdate) }
        return [pscustomobject]@{ Failed = $false; Updates = $updates; Code = ''; Kind = ''; Message = ''; Warnings = $codes }
    }
    catch {
        $code = Get-ErrorCodeText $_
        return [pscustomobject]@{ Failed = $true; Updates = @(); Code = $code; Kind = (Get-UpdateErrorKind $code); Message = $_.Exception.Message; Warnings = @() }
    }
}

function Invoke-UpdateInstall {
    # Installs the updates that were found. Returns how many were installed, how many failed
    # and the error codes Windows Update's history gives for the failures.
    param([int]$Count)
    $activity = 'Installing {0} update(s)' -f $Count
    Set-UiProgress -Activity $activity -Status 'Starting'
    $since = (Get-Date).AddSeconds(-5)
    $state = @{ Seen = 0; Installed = @{}; Failed = @{} }
    # One line comes back per update and stage (accepted, downloaded, installed)
    Install-WindowsUpdate -AcceptAll -IgnoreReboot -Confirm:$false | ForEach-Object {
        $state.Seen++
        $stage = if ($_.PSObject.Properties['Result']) { [string]$_.Result } else { '' }
        $title = if ($_.PSObject.Properties['Title']) { [string]$_.Title } else { '' }
        if ($stage -eq 'Installed') { $state.Installed[$title] = $true }
        elseif ($stage -eq 'Failed') { $state.Failed[$title] = $true }
        Set-UiProgress -Activity $activity -Status ('{0}: {1}' -f $stage, $title) -Percent ([Math]::Min(99, 100.0 * $state.Seen / (3 * [Math]::Max(1, $Count))))
        $_
    } | Out-Host
    $codes = @(Get-UpdateHistory | Where-Object { $_.Operation -eq 1 -and $_.Result -eq 4 -and $_.Date -ge $since -and $_.Code } |
            ForEach-Object { $_.Code } | Select-Object -Unique)
    [pscustomobject]@{ Installed = $state.Installed.Count; Failed = $state.Failed.Count; Codes = $codes }
}

function Invoke-WindowsUpdate {
    if (-not (Get-Module -ListAvailable -Name PSWindowsUpdate)) {
        if (-not (Confirm-Action 'PSWindowsUpdate' 'Install the module from the PowerShell Gallery')) { return }
        $nuget = Get-PackageProvider -ListAvailable -Name NuGet -ErrorAction SilentlyContinue |
            Where-Object { $_.Version -ge [version]'2.8.5.201' }
        if (-not $nuget) {
            Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force -Scope AllUsers | Out-Null
        }
        Install-Module -Name PSWindowsUpdate -Force -Scope AllUsers -Confirm:$false
    }
    # Normally already loaded quietly at start-up; this covers a fresh install above
    Import-Module PSWindowsUpdate

    # Windows Update is repaired first when that was asked for (-RepairWindowsUpdate, the
    # window's tick box), and without being asked when it is found not to be working: a service
    # it needs is disabled, it does not answer, its last installations all failed, or looking
    # for or installing updates fails with an error of Windows Update's own. At most one repair
    # per run.
    $script:UpdateRepaired = $false
    $services = @(Get-UpdateService)
    # Asked only when its services are in order: with one of them disabled it cannot answer
    $agentError = ''
    $history = @()
    if (-not @($services | Where-Object { -not $_.Exists -or $_.StartMode -eq 'Disabled' })) {
        Set-UiProgress -Activity 'Windows Update' -Status 'Checking that Windows Update answers'
        $agentError = Get-UpdateAgentError
    }
    if (-not $agentError) { $history = @(Get-UpdateHistory) }
    $reasons = @(Get-UpdateRepairReason -Services $services -History $history -AgentError $agentError)
    foreach ($reason in @($reasons | Where-Object { -not $_.Repair })) {
        Write-Info ('Windows Update cannot work: {0}. The reset cannot bring it back; Windows itself needs repairing.' -f $reason.Text) Red
    }
    $fixable = @($reasons | Where-Object { $_.Repair } | ForEach-Object { $_.Text })
    if ($RepairWindowsUpdate) { Invoke-UpdateRepair -Reason 'asked for' }
    elseif ($fixable) {
        Write-Info ('Windows Update is not working properly: {0}.' -f ($fixable -join '; ')) Yellow
        Invoke-UpdateRepair -Reason ($fixable -join '; ')
    }

    $search = Invoke-UpdateSearch
    if ($search.Failed -and $search.Kind -eq 'Agent' -and -not $UpdateRepaired) {
        Write-Info ('Looking for updates failed with {0}: {1}.' -f $search.Code, $UpdateErrorAdvice['Agent']) Yellow
        Invoke-UpdateRepair -Reason ('looking for updates failed with {0}' -f $search.Code)
        if ($UpdateRepaired) { $search = Invoke-UpdateSearch }
    }
    if ($search.Failed) { throw (Format-UpdateFailure -What 'Looking for updates' -Code $search.Code -Message $search.Message) }

    $notes = @()
    $result = $null
    # Updates were found, but one of the machine's update sources gave an error
    $searchWarned = $false
    foreach ($code in @($search.Warnings)) {
        $searchWarned = $true
        $advice = $UpdateErrorAdvice[(Get-UpdateErrorKind $code)]
        if ($advice) { Write-Info ('Looking for updates gave the error {0}: {1}.' -f $code, $advice) Yellow }
        else { Write-Info ('Looking for updates gave the error {0}.' -f $code) Yellow }
        $notes += 'search error {0}' -f $code
    }
    $updates = @($search.Updates)
    if (-not $updates) {
        Write-Info 'No updates available.' Green
        $notes += 'no updates'
    }
    else {
        $updates | Format-Table -AutoSize KB, Size, Title | Out-Host
        if (Confirm-Action ('{0} update(s)' -f $updates.Count) 'Install') {
            $result = Invoke-UpdateInstall -Count $updates.Count
            $installed = $result.Installed
            $ownCodes = @($result.Codes | Where-Object { (Get-UpdateErrorKind $_) -eq 'Agent' })
            if ($ownCodes -and -not $UpdateRepaired) {
                Write-Info ('Installing failed with {0}: {1}.' -f ($ownCodes -join ', '), $UpdateErrorAdvice['Agent']) Yellow
                Invoke-UpdateRepair -Reason ('installing updates failed with {0}' -f ($ownCodes -join ', '))
                if ($UpdateRepaired) {
                    $search = Invoke-UpdateSearch
                    if ($search.Failed) { throw (Format-UpdateFailure -What 'Looking for updates after the repair' -Code $search.Code -Message $search.Message) }
                    if ($search.Updates) {
                        $search.Updates | Format-Table -AutoSize KB, Size, Title | Out-Host
                        $result = Invoke-UpdateInstall -Count @($search.Updates).Count
                        $installed += $result.Installed
                    }
                    else { $result = [pscustomobject]@{ Installed = 0; Failed = 0; Codes = @() } }
                }
            }
            $notes += '{0} update(s) installed' -f $installed
            if ($result.Failed -gt 0) {
                $failedNote = '{0} failed' -f $result.Failed
                if ($result.Codes) { $failedNote += ' ({0})' -f ($result.Codes -join ', ') }
                $notes += $failedNote
                foreach ($code in $result.Codes) {
                    $advice = $UpdateErrorAdvice[(Get-UpdateErrorKind $code)]
                    if ($advice) { Write-Info ('{0}: {1}.' -f $code, $advice) Yellow }
                }
            }
        }
    }
    if ($UpdateRepaired) { $notes += 'Windows Update repaired' }
    if (($result -and $result.Failed -gt 0) -or $searchWarned) { Set-StepOutcome -Status Warning -Note ($notes -join '; ') }
    else { $script:StepNote = $notes -join '; ' }
}

function Get-ProcessIoCount {
    # The read, write and other file operations a process has made so far, added up
    # (GetProcessIoCounters), or -1 where Windows does not say.
    param([System.Diagnostics.Process]$Process)
    try {
        if (-not ('WinMaint.ProcessIo' -as [type])) {
            Add-Type -Namespace WinMaint -Name ProcessIo -MemberDefinition @'
[StructLayout(LayoutKind.Sequential)]
public struct IoCounters {
    public ulong ReadOperations;
    public ulong WriteOperations;
    public ulong OtherOperations;
    public ulong ReadBytes;
    public ulong WriteBytes;
    public ulong OtherBytes;
}
[DllImport("kernel32.dll", SetLastError = true)] public static extern bool GetProcessIoCounters(IntPtr process, out IoCounters counters);
public static double Operations(IntPtr process) {
    IoCounters counters;
    if (!GetProcessIoCounters(process, out counters)) { return -1; }
    return (double)counters.ReadOperations + (double)counters.WriteOperations + (double)counters.OtherOperations;
}
'@
        }
        return [WinMaint.ProcessIo]::Operations($Process.Handle)
    }
    catch {
        Write-Verbose ('No file operation count for process {0}: {1}' -f $Process.Id, $_.Exception.Message)
        return -1
    }
}

function Get-CleanMgrActivity {
    # One look at Disk Cleanup and at what works for it (Windows' servicing, for the update
    # cleanup). Own: the processor seconds cleanmgr has used. Io: the file operations it has
    # made, -1 when Windows does not say. Helpers: the processor seconds of the servicing
    # processes. Processes: which of them are running. Test-CleanMgrBusy compares two looks.
    $own = 0.0
    $helpers = 0.0
    $io = 0.0
    $ids = @()
    foreach ($item in @(Get-Process -Name cleanmgr, DismHost, TiWorker, TrustedInstaller -ErrorAction SilentlyContinue | Sort-Object Id)) {
        $ids += $item.Id
        $seconds = 0.0
        try { $seconds = $item.TotalProcessorTime.TotalSeconds }
        catch { Write-Verbose ('No processor time for {0}: {1}' -f $item.ProcessName, $_.Exception.Message) }
        if ($item.ProcessName -eq 'cleanmgr') {
            $own += $seconds
            $count = Get-ProcessIoCount -Process $item
            if ($count -lt 0 -or $io -lt 0) { $io = -1.0 } else { $io += $count }
        }
        else { $helpers += $seconds }
        $item.Dispose()
    }
    return [pscustomobject]@{ Own = $own; Io = $io; Helpers = $helpers; Processes = ($ids -join ',') }
}

function Test-CleanMgrBusy {
    # Pure. Whether Disk Cleanup did something between two looks (Get-CleanMgrActivity) that
    # are $Seconds apart: one of its processes came or went, Windows' servicing used processor
    # time, it made file operations, or it used far more processor time than a window that
    # only draws itself ($CleanMgrBusy has the numbers). Where Windows gives no count of file
    # operations, any processor time of its own counts, which is how the guard worked at first.
    param($Before, $After, [double]$Seconds, [hashtable]$Limit = $CleanMgrBusy)
    if ($null -eq $Before -or $null -eq $After -or $Seconds -le 0) { return $false }
    if ([string]$After.Processes -ne [string]$Before.Processes) { return $true }
    if ((($After.Helpers - $Before.Helpers) / $Seconds) -ge $Limit.HelperCpu) { return $true }
    $ownRate = ($After.Own - $Before.Own) / $Seconds
    if ($Before.Io -lt 0 -or $After.Io -lt 0) { return ($ownRate -ge $Limit.HelperCpu) }
    if ((($After.Io - $Before.Io) / $Seconds) -ge $Limit.Io) { return $true }
    return ($ownRate -ge $Limit.OwnCpu)
}

function Send-WindowWake {
    # Gives the visible windows of a process the focus, as a click on them does: minimised
    # and restored (Windows then activates and draws the window again, whoever asks), brought
    # to the front, and sent an empty message and a mouse move. Returns how many windows it
    # found; none where there is no desktop.
    param([int]$ProcessId)
    try {
        if (-not ('WinMaint.WindowWake' -as [type])) {
            Add-Type -Namespace WinMaint -Name WindowWake -MemberDefinition @'
public delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);
[DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc callback, IntPtr lParam);
[DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint processId);
[DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);
[DllImport("user32.dll")] public static extern bool PostMessage(IntPtr hWnd, uint message, IntPtr wParam, IntPtr lParam);
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
[DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr hWnd);
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
public static int Wake(int processId) {
    int count = 0;
    EnumWindows(delegate(IntPtr hWnd, IntPtr lParam) {
        uint owner;
        GetWindowThreadProcessId(hWnd, out owner);
        if (owner == (uint)processId && IsWindowVisible(hWnd)) {
            ShowWindow(hWnd, 6);
            ShowWindow(hWnd, 9);
            BringWindowToTop(hWnd);
            SetForegroundWindow(hWnd);
            PostMessage(hWnd, 0x0000, IntPtr.Zero, IntPtr.Zero);
            PostMessage(hWnd, 0x0200, IntPtr.Zero, IntPtr.Zero);
            count++;
        }
        return true;
    }, IntPtr.Zero);
    return count;
}
'@
        }
        return [WinMaint.WindowWake]::Wake($ProcessId)
    }
    catch {
        Write-Verbose ('The windows of process {0} were not woken: {1}' -f $ProcessId, $_.Exception.Message)
        return 0
    }
}

function Wait-CleanMgr {
    # Waits for Disk Cleanup to end, and watches it meanwhile. cleanmgr shows a window of its
    # own for every drive, and that window has been seen to stop until it was clicked (David,
    # 2026-12-05). So this does not just wait: every five seconds it looks at what Disk Cleanup
    # and Windows' servicing have done since the last look. Each time that was nothing for
    # $WakeSeconds, the window is given the focus; when nothing has happened for $IdleMinutes,
    # or after $Minutes in all, it is stopped. Returns State (Ended, Idle or TooLong) and Wakes,
    # how often the window was given the focus.
    param(
        [System.Diagnostics.Process]$Process,
        [double]$Minutes = $CleanMgrMinutes,
        [double]$WakeSeconds = $CleanMgrWakeSeconds,
        [double]$IdleMinutes = $CleanMgrIdleMinutes
    )
    $deadline = (Get-Date).AddMinutes($Minutes)
    $look = Get-CleanMgrActivity
    $lookAt = Get-Date
    $quietSince = $lookAt
    $wokenAt = $lookAt
    $wakes = 0
    $woken = $false
    while (-not $Process.WaitForExit(5000)) {
        $next = Get-CleanMgrActivity
        $nextAt = Get-Date
        # The look after a wake shows what the wake made the window do (it is drawn again),
        # so it is not counted. A window that really went on shows that in the look after.
        $busy = (-not $woken) -and (Test-CleanMgrBusy -Before $look -After $next -Seconds ($nextAt - $lookAt).TotalSeconds)
        $look = $next
        $lookAt = $nextAt
        $woken = $false
        if ($busy) { $quietSince = $nextAt; $wokenAt = $nextAt }
        $state = ''
        if ($nextAt -gt $deadline) { $state = 'TooLong' }
        elseif (($nextAt - $quietSince).TotalMinutes -ge $IdleMinutes) { $state = 'Idle' }
        if ($state) {
            Stop-Process -Id $Process.Id -Force -ErrorAction SilentlyContinue
            return [pscustomobject]@{ State = $state; Wakes = $wakes }
        }
        if (($nextAt - $wokenAt).TotalSeconds -ge $WakeSeconds) {
            $wokenAt = $nextAt
            $wakes++
            $woken = $true
            $windows = Send-WindowWake -ProcessId $Process.Id
            if ($wakes -eq 1) { Write-Info ('Disk Cleanup has done nothing for {0} seconds; its window gets the focus ({1} found).' -f $WakeSeconds, $windows) Yellow }
        }
    }
    return [pscustomobject]@{ State = 'Ended'; Wakes = $wakes }
}

function Invoke-CleanMgr {
    $exe = Join-Path $env:windir 'System32\cleanmgr.exe'
    if (-not (Test-Path -LiteralPath $exe)) {
        Set-StepOutcome -Status Skipped -Note 'cleanmgr.exe not installed (Server Core or no Desktop Experience)'
        return
    }
    if (-not (Confirm-Action $exe ('Run Disk Cleanup with {0} handlers' -f $CleanMgrHandlers.Count))) { return }

    $root = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\VolumeCaches'
    $flag = 'StateFlags{0:D4}' -f $CleanMgrSlot
    foreach ($handler in $CleanMgrHandlers) {
        $key = Join-Path $root $handler
        if (Test-Path -LiteralPath $key) {
            Set-ItemProperty -LiteralPath $key -Name $flag -Value 2 -Type DWord -WhatIf:$false
        }
    }
    Set-UiProgress -Activity 'Disk Cleanup' -Status 'cleanmgr is running; it may show its own window'
    $process = Start-Process -FilePath $exe -ArgumentList ('/sagerun:{0}' -f $CleanMgrSlot) -PassThru
    $watch = @(Wait-CleanMgr -Process $process) | Select-Object -Last 1
    if ($watch.State -eq 'TooLong') {
        Set-StepOutcome -Status Warning -Note ('cleanmgr still running after {0} minutes; stopped' -f $CleanMgrMinutes)
        return
    }
    if ($watch.State -eq 'Idle') {
        Set-StepOutcome -Status Warning -Note ('cleanmgr did nothing for {0} minutes; stopped' -f $CleanMgrIdleMinutes)
        return
    }
    if ($watch.Wakes -gt 0) { Write-Info ('Disk Cleanup went on after its window was given the focus {0} time(s).' -f $watch.Wakes) Yellow }
    $script:StepNote = ('exit code {0}' -f $process.ExitCode)
}
#endregion

#region Summary
function Get-DiskUsage {
    Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' | ForEach-Object {
        [pscustomobject]@{
            Drive  = $_.DeviceID
            SizeGB = [Math]::Round($_.Size / 1GB, 1)
            FreeGB = [Math]::Round($_.FreeSpace / 1GB, 1)
            Free   = '{0:P1}' -f ([double]$_.FreeSpace / [Math]::Max([double]1, [double]$_.Size))
        }
    }
}

function Write-Summary {
    param($Platform, $DiskBefore, $DiskAfter, [datetime]$StartTime)

    Write-Host ''
    Write-BoxedText -Title 'JOB SUMMARY' -Messages @(
        ('Machine: {0}' -f $Platform.ComputerName),
        ('System:  {0} {1}, build {2}.{3}, {4}' -f $Platform.Family, $Platform.Release, $Platform.Build, $Platform.UBR, $Platform.Architecture),
        ('Run:     {0:yyyy-MM-dd HH:mm} to {1:HH:mm} ({2:N0} min)' -f $StartTime, (Get-Date), ((Get-Date) - $StartTime).TotalMinutes),
        ('Logs:    {0}' -f $RunLogFolder)
    ) -ForegroundColor White

    $colors = @{ OK = 'Green'; Warning = 'Yellow'; Failed = 'Red'; Skipped = 'DarkGray' }
    foreach ($result in $StepResults) {
        $line = '  {0,-26} {1,-8} {2,5} min  {3}' -f $result.Step, $result.Status, $result.Minutes, $result.Note
        Send-UiEvent color @($colors[$result.Status])
        Write-Host $line -ForegroundColor $colors[$result.Status]
    }

    Write-Host ''
    Send-UiEvent color @('White')
    Write-Host '  Disk usage' -ForegroundColor White
    $invariant = [Globalization.CultureInfo]::InvariantCulture
    foreach ($after in $DiskAfter) {
        $before = $DiskBefore | Where-Object { $_.Drive -eq $after.Drive } | Select-Object -First 1
        $gain = if ($before) { $after.FreeGB - $before.FreeGB } else { 0 }
        Send-UiEvent disk @($after.Drive, ([double]$gain).ToString('0.0', $invariant), ([double]$after.FreeGB).ToString('0.0', $invariant), ([double]$after.SizeGB).ToString('0.0', $invariant))
        Send-UiEvent color @('Green')
        Write-Host ('  {0}  {1,8:N1} GB  free {2,8:N1} GB ({3})  change {4:+0.0;-0.0;0.0} GB' -f $after.Drive, $after.SizeGB, $after.FreeGB, $after.Free, $gain) -ForegroundColor Green
    }

    $otherIsos = @(Get-ChildItem -LiteralPath $WorkFolder -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.iso', '.esd' })
    if ($otherIsos.Count -gt 1) {
        $size = ($otherIsos | Measure-Object Length -Sum).Sum
        Write-Info ('Repair images kept in {0}: {1} ({2}). Delete the ones this machine no longer needs.' -f $WorkFolder, (($otherIsos | ForEach-Object { $_.Name }) -join ', '), (Format-Size $size)) Yellow
    }
}

function Invoke-RestartCountdown {
    Write-BoxedText -Title 'SYSTEM RESTART' -Messages @(
        'RESTARTING IN 10 SECONDS. PRESS CTRL-C TO CANCEL.',
        'IF A DISK REPAIR WAS SCHEDULED, THE RESTART TAKES',
        'LONGER. DO NOT RESET THE MACHINE.'
    ) -ForegroundColor Red
    for ($i = 10; $i -gt 0; $i--) {
        Write-Progress -Activity 'Restarting' -Status ('{0} seconds' -f $i) -PercentComplete ((10 - $i) * 10)
        Invoke-Beep 1000 300
        Start-Sleep -Milliseconds 700
    }
    Write-Progress -Activity 'Restarting' -Completed
    Invoke-Beep 100 1500
    Restart-Computer -Force
}
#endregion

#region Report
# The run's report: one HTML file in the run's log folder that takes the place of the text log.
# It holds the run (steps, problems, the cleaned-up log), what the Report step collected about
# the machine (hardware, configuration, disk use by folder, the history in the event logs), and
# for every problem what it means and what to do, with commands in copy boxes.
#   - The step "Report" collects (Invoke-ReportCollection); the file is written at the very end
#     of the run, after the transcript is closed (Write-RunReport).
#   - Everything that turns data into HTML is pure (no registry, WMI or files), so it is tested
#     on any system: tests/Test-Report.ps1.
#   - Every label and column heading comes from $ReportCatalogText with a plain-English
#     description, shown as a tooltip. A new field needs a line there.
$ReportFileName = 'Win-Maint-Report.html'
$ReportScanSeconds = 120       # most time spent measuring the folders of one volume
$ReportScanTotal = 300         # and of all volumes together
$ReportEventSeconds = 90       # most time spent reading event logs
$ReportEventsPerFile = 3000    # newest events read from one log or archive
$ReportEventGroups = 400       # most kinds of event listed
$ReportRunOnceName = 'WinMaintReport'

# Labels and descriptions. "[Name] title | description" starts a group of fields, "[#Name] ..."
# a table; then one line per field or column: key | label | description.
$ReportCatalogText = @'
[Page] This page | The controls at the top of the report.
Theme | Light and dark | Switches the whole report between light and dark colours. The browser remembers the choice for the next report. A printed report is always light.

[Tiles] At a glance | The headline numbers of this run.
Result | Result | How the run went overall: all good, finished with warnings, or needs attention.
Duration | Duration | How long the whole run took, from start to the end of the last step.
Steps | Steps | How many of the steps that ran finished without a warning or an error.
Problems | Problems | How many things in this report need a look: failed steps, warnings and findings about the machine.
Space | Disk space | How much free disk space the run gained (plus) or used (minus) across all fixed drives.
Restart | Restart | Whether the machine restarts after this run. Some repairs and updates only finish at a restart.

[Run] This run | Who ran Win-Maint, how, and where its files are.
Computer | Computer | The name of the machine this report is about.
Started | Started | When the run began, in this machine's local time.
Ended | Ended | When the run finished, in this machine's local time.
Mode | Mode | A real run changes the machine. A preview only lists what a real run would do and changes nothing.
Interface | Started from | Whether the run was started in the Win-Maint window or in a console (for example a remote session or a scheduled task).
User | Run as | The Windows account the run used. Win-Maint needs an administrator.
Options | Options | The switches the run was started with. No switches means every step with its default settings.
Version | Win-Maint version | The version of the Win-Maint script that made this report.
WorkFolder | Work folder | Where Win-Maint keeps its repair image, its logs and this report.
LogFolder | Log folder | The folder of this run: this report, the archived event logs and copies of the DISM and CBS logs.
Restart | Restart | Whether the machine restarts after the run, and why not if it does not.
System | Windows | The Windows version, build and processor type the run found.

[#Steps] Steps | What each step did and how it ended.
Step | Step | The part of the maintenance run.
Status | Status | OK: done. Warning: done, but something needs a look. Failed: it ended with an error. Skipped: it did not run.
Minutes | Minutes | How long the step took.
Note | What happened | The step's own short summary of what it did or why it did not run.

[#DiskChange] Free space before and after | Free space on each fixed drive when the run started and when it ended.
Drive | Drive | The drive letter.
Size | Size | The total size of the drive.
Before | Free before | Free space when the run started.
After | Free after | Free space when the run ended.
Change | Change | Space gained (plus) or used (minus) by the run. A downloaded repair image or new updates can make it negative.
FreePercent | Free % | Free space as a share of the drive's size.

[#Folders] Folders | The folders at the top of the drive, biggest first.
Name | Folder | A folder at the top of the drive. Its size includes everything inside it.
Size | Size | The sizes of all files in the folder added up. Files stored only in the cloud are not counted, and a file that exists under two names is counted twice.
Share | Share of used space | How much of the drive's used space this folder takes.
Files | Files | How many files the folder holds, subfolders included.

[#Subfolders] Biggest folders one level down | The largest folders inside the top folders, to show where the space really goes.
Path | Folder | The folder's full path.
Size | Size | The sizes of all files in the folder added up.
Share | Share of used space | How much of the drive's used space this folder takes.
Files | Files | How many files the folder holds, subfolders included.

[System] Computer | The machine itself: who built it and how its firmware is set up.
Name | Name | The computer's network name.
Membership | Domain or workgroup | The domain the computer belongs to, or its workgroup if it is not in a domain.
Role | Role | What the computer is on the network: a stand-alone or domain workstation, a member server or a domain controller.
Manufacturer | Manufacturer | The company that built the computer.
Model | Model | The manufacturer's model name.
Family | Product line | The manufacturer's product family, where the firmware gives one.
Sku | Product number | The manufacturer's exact product number (SKU), useful for parts and warranty.
Serial | Serial number | The serial number or service tag in the firmware. Support and warranty lookups ask for it.
Uuid | Hardware ID | A unique number in the firmware that identifies this machine (the SMBIOS UUID).
AssetTag | Asset tag | An inventory label stored in the firmware, if the owner set one.
Chassis | Case type | The kind of case: desktop, laptop, tower, rack server and so on.
Virtual | Virtual machine | Whether Windows runs inside a virtual machine, and on which kind of host.
BiosVendor | Firmware maker | The company that wrote the BIOS or UEFI firmware.
BiosVersion | Firmware version | The version of the BIOS or UEFI firmware. Manufacturers fix hardware problems in newer versions.
BiosDate | Firmware date | The release date of the installed firmware. A very old date can mean updates are available.
Smbios | SMBIOS version | The version of the standard the firmware uses to describe the hardware to Windows.
Firmware | Firmware type | UEFI is the modern start-up system. Legacy BIOS is the old one and cannot use Secure Boot.
SecureBoot | Secure Boot | When on, the firmware only starts boot software that is signed and trusted, which blocks boot-level malware.
Tpm | TPM | The security chip that keeps encryption keys (BitLocker, Windows Hello). Windows 11 needs version 2.0.
Board | Mainboard | The maker and model of the main circuit board.
BoardSerial | Mainboard serial | The serial number of the main circuit board.

[Windows] Windows | The installed Windows and how it is set up.
Caption | Product | The full name of the installed Windows.
Edition | Edition | The edition (for example Professional or ServerStandard) and whether it is a client, a server or Server Core.
Release | Release | The feature release, such as 24H2.
Build | Build | The exact build number. The part after the dot rises with every monthly update.
Architecture | Processor type | Whether Windows is the 64-bit (x64), 32-bit (x86) or ARM64 version.
Variants | Variant | Special kinds of Windows the script recognised: LTSC, N, Evaluation, multi-session, domain controller.
Servicing | Servicing range | The range of builds that share this machine's component store. A repair image must come from this range.
Language | Install language | The language Windows was installed in. A repair image should match it.
Locale | Region format | The format used for dates, times and numbers.
Installed | Installed on | When this Windows was installed, or last upgraded to a new release.
LastBoot | Last start | When Windows was last started.
Uptime | Running for | How long Windows has been running since the last start. Many fixes only apply at a restart.
TimeZone | Time zone | The time zone the machine's clock is set to.
TimeSource | Clock source | Where the machine gets the correct time from. A domain member should name a domain controller, not the local clock.
SystemDrive | Windows drive | The drive Windows is installed on.
Activation | Activation | Whether this copy of Windows is activated, and with which kind of licence.
PendingRestart | Restart pending | Whether Windows is waiting for a restart to finish updates, repairs or file changes.
PowerShell | PowerShell | The version of Windows PowerShell on this machine.
DotNet | .NET Framework | The newest .NET Framework 4 version installed.

[#Processors] Processors | The processors (CPUs) in this machine.
Name | Processor | The processor's model name.
Maker | Maker | The company that made the processor.
Cores | Cores | The number of physical processing cores.
Threads | Threads | The number of things the processor can run at once (logical processors). More than the cores means hyper-threading is on.
Speed | Speed | The processor's rated clock speed.
Socket | Socket | The mainboard socket the processor sits in.
Cache | Cache | The processor's fast built-in memory (levels 2 and 3). More helps with heavy work.
Virtualization | Virtualization | Whether the firmware lets Windows run virtual machines on this processor.
Load | Load now | How busy the processor was when the report was made.

[Memory] Memory | The machine's working memory (RAM) and how it is used.
Installed | Installed | The total size of the memory modules in the machine.
Usable | Usable by Windows | How much of the installed memory Windows can use. The rest is reserved by hardware.
Free | Free now | Memory not in use when the report was made.
InUse | In use | The share of usable memory in use when the report was made. Constantly above 90% means the machine needs more memory.
Slots | Slots | How many memory slots are filled, out of how many the mainboard has.
Maximum | Most the board takes | The largest amount of memory the mainboard supports, as the firmware reports it.
PageFile | Page file | The file Windows uses as overflow when memory fills up: its size and how much is in use.
Commit | Committed | Memory that programs have reserved, against the limit of memory plus page file. Close to the limit means programs start to fail.

[#MemoryModules] Memory modules | The memory modules (DIMMs) installed.
Slot | Slot | The mainboard slot the module is in.
Size | Size | The module's capacity.
Type | Type | The memory generation, such as DDR4 or DDR5.
Speed | Speed | The speed the module runs at.
Form | Form | The module's shape: DIMM for desktops and servers, SODIMM for laptops.
Maker | Maker | The module's manufacturer.
Part | Part number | The manufacturer's part number: what to order to match this module.
Serial | Serial number | The module's serial number.

[#Disks] Physical disks | The drives in the machine and what they report about their own health.
Number | No. | The disk's number in Windows.
Model | Model | The drive's model name.
Media | Kind | SSD (no moving parts), HDD (spinning disk) or unknown.
Bus | Connection | How the drive is attached: NVMe, SATA, SAS, USB, RAID and so on.
Size | Size | The drive's total capacity.
Health | Health | What Windows makes of the drive: Healthy, Warning or Unhealthy. Anything but Healthy means back up now.
Status | Status | The drive's working state, such as OK, Degraded or Lost communication.
Layout | Partition style | GPT is the modern layout and is needed to start in UEFI mode. MBR is the old one.
Firmware | Firmware | The version of the software inside the drive.
Serial | Serial number | The drive's serial number.
Temperature | Temperature | The drive's temperature in degrees Celsius, if it reports one. Above 60 is too hot.
Wear | Wear | How much of an SSD's rated life is used up. Close to 100% means replace it.
Hours | Powered on | How long the drive has been switched on over its whole life.
Errors | Read / write errors | Errors the drive could not correct. Anything above zero is a warning sign.
Predicted | Failure predicted | Yes when the drive's own self-check (SMART) expects it to fail soon.

[#Volumes] Volumes | The formatted volumes on the fixed disks, hidden system volumes included.
Drive | Drive | The drive letter, or the volume's label if it has no letter.
Label | Label | The volume's name.
FileSystem | File system | How the volume is formatted: NTFS, ReFS, FAT32 or exFAT.
Size | Size | The volume's total size.
Used | Used | Space taken by files.
Free | Free | Space still available.
FreePercent | Free % | Free space as a share of the size. Below 10% Windows slows down and updates can fail.
BitLocker | BitLocker | Whether the volume is encrypted with BitLocker and protection is on.
Dirty | Needs check | Yes when Windows has marked the volume as possibly damaged and wants to check it at the next start.
Cluster | Cluster size | The smallest unit of space a file can take on this volume.

[#Graphics] Graphics | The display adapters and their drivers.
Name | Adapter | The graphics adapter's name.
Driver | Driver version | The version of the adapter's driver.
DriverDate | Driver date | When the driver was released.
Memory | Video memory | The adapter's own memory. Windows reports at most 4 GB here even when the card has more.
Mode | Screen mode | The resolution and refresh rate in use.
Status | Status | Whether Windows considers the adapter to be working.

[#Monitors] Monitors | The screens attached, as they identify themselves.
Maker | Maker | The monitor manufacturer's three-letter code.
Name | Model | The monitor's model name.
Serial | Serial number | The monitor's serial number.
Year | Made in | The year the monitor was made.

[Network] Network | How the machine is known on the network.
HostName | Host name | The computer's name on the network.
DnsDomain | DNS domain | The DNS domain the computer registers its name in.
Profiles | Network type | The networks Windows is connected to and whether it treats each as Domain, Private or Public. Public is the most locked down.
Proxy | System proxy | The proxy server Windows services such as Windows Update use. Direct access means none.

[#Adapters] Network adapters | The network connections and their addresses.
Name | Connection | The connection's name in Windows.
Device | Adapter | The network adapter hardware.
Status | Status | Whether the connection is up, the cable is unplugged, or the adapter is disabled.
Speed | Speed | The link speed.
Mac | MAC address | The adapter's hardware address.
IPv4 | IPv4 address | The IPv4 address and subnet mask.
IPv6 | IPv6 address | The IPv6 addresses.
Gateway | Gateway | The router traffic leaves the local network through.
Dns | DNS servers | The servers that turn names into addresses, in the order they are asked.
Dhcp | Address from | Whether the address comes automatically from a DHCP server (and which one) or was typed in by hand.

[Security] Security | The settings that protect this machine.
Defender | Microsoft Defender | Whether Defender Antivirus is running and its real-time protection is on.
Signatures | Defender definitions | The version and age of Defender's malware definitions. They should be no more than a few days old.
QuickScan | Last quick scan | When Defender last finished a quick scan.
FullScan | Last full scan | When Defender last finished a full scan, if ever.
Tamper | Tamper protection | When on, programs cannot switch Defender's protection off.
Antivirus | Antivirus products | The antivirus programs registered with Windows Security.
Firewall | Windows Firewall | Whether the firewall is on for each kind of network (Domain, Private, Public).
Uac | User Account Control | When on, programs need approval before they get administrator rights.
RemoteDesktop | Remote Desktop | Whether Remote Desktop connections are allowed, and whether sign-in is required before the session opens (NLA).
BitLocker | Windows drive encryption | Whether the Windows drive is encrypted with BitLocker.
Smb1 | SMB 1 file sharing | The old, unsafe file sharing protocol. It should be off unless a very old device needs it.
Vbs | Virtualization-based security | Whether Windows uses the processor's virtualization to shield its core (Credential Guard, memory integrity).
AutoLogon | Automatic sign-in | Whether Windows signs a user in by itself at start-up. Then anyone who can switch the machine on is signed in.
Admins | Administrators | The accounts and groups with full control of this machine.

[Updates] Windows Update | Where updates come from and how up to date the machine is.
Source | Update source | Whether updates come straight from Microsoft or from the organisation's own update server (WSUS).
Policy | Automatic updates | How updates are set to download and install.
LastInstall | Last update installed | The date of the newest installed update.
LastCheck | Last check | When Windows last looked for updates successfully.
Hotfixes | Updates installed | How many updates Windows lists as installed.
Repaired | Reset during this run | Whether this run reset Windows Update because it was asked to or found it broken.

[#Hotfixes] Installed updates | The newest updates Windows lists as installed.
Id | Update | The update's knowledge base number.
Kind | Kind | Security update, update or hotfix.
Installed | Installed on | When the update was installed.
By | Installed by | The account that installed it.

[#UpdateHistory] Update history | The newest entries of Windows Update's own history.
Date | Date | When the entry was written.
Title | Update | The update's name.
Result | Result | Succeeded, failed, or stopped part-way.
Code | Error code | The error code of a failed entry. The Problems section explains the common ones.

[Power] Power | Power settings and the battery.
Plan | Power plan | The active power plan, which trades performance against energy use.
Hibernate | Hibernation | Whether the machine can hibernate. It keeps a file as large as much of the memory on the Windows drive.
FastStartup | Fast startup | When on, a shutdown is really a partial hibernate, so some fixes only apply after a Restart.
Battery | Battery | The charge level and whether the machine runs on mains power or the battery.
BatteryHealth | Battery health | What the battery can still hold compared with when it was new. Below 60% it is worn out.
BatteryCycles | Charge cycles | How many full charges the battery has been through.

[Performance] Performance right now | A snapshot taken when the report was made.
Cpu | Processor load | How busy the processors were.
Memory | Memory in use | The share of memory in use.
Processes | Processes | How many programs and services were running.
Threads | Threads | How many threads all processes together had.
Handles | Handles | How many files, registry keys and other objects processes had open. A number that keeps growing points to a leak.
Stability | Stability index | Windows' own reliability score from 1 (poor) to 10 (excellent), based on crashes and failures in recent weeks.

[#Processes] Biggest processes | The programs using the most memory when the report was made.
Name | Process | The program's name.
Id | ID | The process number, to find it in Task Manager.
Memory | Memory | The memory the process uses right now.
Cpu | Processor time | The total processor time the process has used since it started.
Started | Started | When the process started.
Company | Publisher | The company named in the program file.

[#Users] Local accounts | The user accounts stored on this machine.
Name | Account | The account name.
Enabled | Enabled | Whether the account can be used to sign in.
LastLogon | Last sign-in | When the account last signed in to this machine.
PasswordSet | Password set | When the password was last changed.
PasswordExpires | Password expires | When the password must be changed, or never.
Description | Description | The account's description.

[#Profiles] User profiles | The folders that hold each user's files and settings on this machine.
Account | Account | The account the profile belongs to.
Path | Folder | Where the profile is stored.
LastUsed | Last used | When the profile was last loaded. Win-Maint removes profiles unused for longer than its limit.
Loaded | In use now | Whether the user was signed in when the report was made.

[#Software] Installed programs | The programs listed under Apps and features (desktop programs, not Store apps).
Name | Program | The program's name.
Version | Version | The installed version.
Publisher | Publisher | The company that made it.
Installed | Installed on | The date the installer recorded.
Size | Size | The size the installer estimated.

[Services] Services | The background programs Windows runs.
Running | Running | How many services are running.
Stopped | Stopped | How many services are installed but not running. Most of them start only when needed.
AutoStopped | Automatic but stopped | Services set to start with Windows that are not running and are not started on demand. These deserve a look.

[#ServicesStopped] Automatic services that are not running | Services set to start with Windows that were not running when the report was made.
Name | Service | The service's short name, as used in commands.
Title | Display name | The service's name as shown in the Services console.
State | State | Stopped, or in between states such as Start pending.
ExitCode | Exit code | The code the service ended with. 0 is a normal stop; 1077 means it has not run since the last start.
Account | Runs as | The account the service runs under.
OnDemand | Starts on demand | Yes when Windows starts the service only when something needs it. Being stopped is then normal.

[#ServicesOther] Services that are not part of Windows | Services installed by other software.
Name | Service | The service's short name, as used in commands.
Title | Display name | The service's name as shown in the Services console.
State | State | Whether it is running.
Start | Start type | Automatic (with Windows), Manual (when needed) or Disabled.
Account | Runs as | The account the service runs under.
Path | Program | The program file the service runs.

[#Startup] Programs that start with Windows | Programs started automatically at start-up or sign-in.
Name | Name | The entry's name.
Command | Command | The program it starts.
Location | Where it is set | The registry key or Startup folder that holds the entry.
User | For | The user the entry applies to.

[#Tasks] Scheduled tasks | Tasks that are not part of Windows itself.
Name | Task | The task's name.
Path | Folder | The task's folder in Task Scheduler.
State | State | Ready, Running or Disabled.
LastRun | Last run | When the task last ran.
Result | Last result | The result of the last run. 0x0 means success.
NextRun | Next run | When the task is due next.

[#Shares] Shared folders | The folders and printers this machine shares on the network.
Name | Share | The share's name. Names ending in a dollar sign are hidden administrative shares.
Path | Folder | The local folder behind the share.
Description | Description | The share's comment.
Kind | Kind | A folder, a printer, or an administrative share Windows makes itself.

[#Printers] Printers | The printers installed on this machine.
Name | Printer | The printer's name.
Driver | Driver | The printer driver in use.
Port | Port | The port or network address the printer is reached at.
Default | Default | Whether it is the default printer of the account that made the report.
Shared | Shared | Whether the printer is shared on the network.
Status | Status | The printer's state as Windows sees it.

[#Features] Windows features and roles | The optional Windows features and server roles that are switched on.
Name | Feature | The feature's internal name, as used in commands.
Title | Display name | The feature's readable name.
Kind | Kind | A server role, a role service or a feature.

[#ProblemDevices] Devices with a problem | Hardware that Device Manager marks with a warning.
Name | Device | The device's name.
Class | Class | The kind of device.
Maker | Maker | The device's manufacturer.
Code | Code | Device Manager's problem code.
Meaning | Meaning | What the code means in plain words.
Id | Hardware ID | The device's identifier, to search for the right driver.

[#Drivers] Drivers from other makers | Device drivers that did not come with Windows.
Device | Device | The device the driver runs.
Provider | From | The company that supplied the driver.
Version | Version | The driver's version.
Date | Date | The driver's release date. Very old drivers are a common cause of crashes.
Class | Class | The kind of device.
Inf | Package | The driver package file in Windows' driver store.

[History] Event history | What the event logs say about this machine over time.
Period | Period covered | The dates of the oldest and newest events found.
Critical | Critical | Events Windows marks as critical: a crash, a power loss, a failing disk.
Error | Errors | Events where something failed.
Warning | Warnings | Events that point to a possible problem.
Kinds | Kinds of event | How many different events were found. The same event repeated counts once here.
Sources | Logs read | How many live logs and archived log files were read.

[#Sources] Where the events came from | The logs and archives that were read.
Source | Source | The live event logs, a Win-Maint archive (each run saves the logs before it clears them) or an archive Windows made itself.
Files | Logs | How many logs or files were read from this source.
Events | Events | How many critical, error and warning events they held.
From | Oldest | The date of the oldest event from this source.
To | Newest | The date of the newest event from this source.

[Events] Events | The columns of the event list.
Level | Level | How serious Windows rates the event: Critical, Error or Warning.
Last | Last seen | When the event last happened.
Count | Times | How often the event happened in the period covered.
Source | Source | The part of Windows or the program that wrote the event.
Id | ID | The event's number. Source and ID together identify an event when searching for help.
What | What it is | What the event means, or the start of its message when no description is built in.
First | First seen | When the event first happened in the period covered.
Log | Log | The event log the event was written to.
Message | Newest message | The text of the newest event of this kind.

[Case] Problem | The parts of a problem card.
What | What happened | The message, code or measurement that raised this problem.
Means | What it means | The problem in plain English.
Todo | What to do | Steps to find the cause and fix it, safest first. Commands have a Copy button.
Ask | Ask AI | Opens an AI assistant with a question about this problem already typed in. Computer and user names are taken out first, and nothing is sent until you click.
Where | Where | The step of the run, or the part of the machine, the problem belongs to.
[Severity] How serious | How serious a problem is. The colour and the mark are the same everywhere in the report.
Critical | Critical | Needs attention now: something is failing, or data or the machine's safety is at risk.
Error | Errors | Something went wrong and should be put right, but nothing is about to be lost.
Warning | Warnings | Something to keep an eye on or tidy up; the machine works.
Note | Notes | Worth knowing; nothing has to be done.
[Charts] Charts | The charts of this report. Hold the mouse on a bar, a slice or a point for its figures.
Severity | Problems by severity | How many of the problems are critical, errors, warnings and notes. The Problems section lists them.
StepTime | Time per step | How long each step of the run took, in minutes. The mark in front of a step shows how it ended.
FreeSpace | Free space by drive | How full each fixed drive was when the run ended. The bar is the used part: it turns yellow below 10% free and red below 5%.
Drives | All drives | The fixed drives side by side on one scale, so that their sizes can be compared: the used part and the free part of each.
Load | Load right now | How busy the processor and the memory were when the report was made. A bar turns yellow from 80% and red from 95%.
Protection | Protection at a glance | The settings that protect this machine in one list: green is as it should be, yellow and red need a look, grey is switched off or not there.
Services | Services | How many of the services Windows knows were running, how many were stopped, and how many of the stopped ones are set to start with Windows.
Processes | Biggest processes | The programs that used the most memory when the report was made.
Publishers | Programs by publisher | Who made the installed programs: the publishers with the most programs.
UpdateMonths | Updates per month | How many updates were installed in each of the last twelve months, and how many failed. A month without a column had none.
Timeline | Events over time | How many critical, error and warning events were written over time. A sudden rise shows when a problem started.
TopSources | Sources with the most events | The programs and parts of Windows that wrote the most events, split by how serious the events are.
ByLog | Events by log | Which event logs the events are in, split by how serious the events are.
[#Timeline] The numbers behind the chart | The figures of the chart as a table: one row for each day, week or month that has events.
Start | Period | The day, or the first day of the week or month, that the row counts.
Critical | Critical | Critical events in the period.
Error | Errors | Errors in the period.
Warning | Warnings | Warnings in the period.
'@

# What problems mean and what to do about them. An entry starts with
#   @ key, key | flag | title
# then its explanation, then steps ("- text") with commands under them ("> PS", "> CMD" or
# "> ANY" for one that works in both). Keys: P:name for a problem of the run or a finding about
# the machine, E:provider:id/id for an event. Flags: promote = also listed under Problems when
# the event happened in the last 30 days; benign = usually harmless.
$ReportGuideText = @'
@ P:Step.Repair | | The component store repair did not finish
DISM and the System File Checker compare Windows' own files with a known good copy and replace damaged ones. The step ended with an error, so damaged files may still be there.
- Read the end of the DISM log and the repair lines of the CBS log for the first error. This run's log folder holds copies of both.
> PS Get-Content "$env:windir\Logs\DISM\dism.log" -Tail 60
> PS Select-String -Path "$env:windir\Logs\CBS\CBS.log" -Pattern 'error|failed|cannot repair' | Select-Object -Last 30
- Check the component store. This only reads.
> ANY DISM /Online /Cleanup-Image /ScanHealth
- Repair it from Windows Update, then run the System File Checker.
> ANY DISM /Online /Cleanup-Image /RestoreHealth
> ANY sfc /scannow
- If a restart is pending, restart first and run Win-Maint again. DISM cannot finish a repair while one is waiting.

@ P:Dism.SourceMissing | | DISM could not find the files it needs (0x800F081F)
DISM found damage but the repair image did not hold the right version of the damaged files. This happens when the image is older or newer than the machine's build, or is a different edition or language.
- See which build and edition this machine is, and compare with the image named in the log.
> PS Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' | Select-Object ProductName, DisplayVersion, CurrentBuild, UBR, EditionID
- Let DISM fetch the files from Windows Update instead of the image.
> ANY DISM /Online /Cleanup-Image /RestoreHealth
- Or give Win-Maint an ISO of exactly this release with -IsoPath, or put it in the work folder under the name the log shows.
- If nothing repairs it, an in-place upgrade (run setup.exe from an ISO of the same release and keep files and apps) rebuilds the component store.

@ P:Dism.SourceDownload | | DISM could not download the repair files (0x800F0906 or 0x800F0907)
DISM tried to get repair files from Windows Update and was blocked, by the network or by a policy that sends this machine to an internal update server.
- Check that the machine can reach Windows Update.
> PS Test-NetConnection download.windowsupdate.com -Port 443
- See whether a policy points the machine at an internal update server (WSUS).
> PS Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' -ErrorAction SilentlyContinue | Format-List WUServer, WUStatusServer
- Repair from an image instead: put the right ISO in the work folder and run Win-Maint again.

@ P:Dism.Wsus | | The update server does not offer repair files (0x800F0954)
This machine gets updates from an internal server (WSUS), and that server does not hold the files DISM needs. Win-Maint allows Windows Update for the repair, but a policy can still block it.
- See the policy that controls where repair content comes from.
> PS Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Servicing' -ErrorAction SilentlyContinue
- In Group Policy, under Computer Configuration, Administrative Templates, System, open "Specify settings for optional component installation and component repair" and tick "Download repair content and optional features directly from Windows Update".
> ANY gpupdate /force
- Or repair from an ISO in the work folder, which needs no update server.

@ P:Dism.StoreCorrupt | | The component store is damaged (0x80073712 and related codes)
The store that holds every Windows component has damaged or missing entries. Updates and repairs fail until it is fixed.
- Run the repair twice. The second run often fixes what the first uncovered.
> ANY DISM /Online /Cleanup-Image /RestoreHealth
> ANY sfc /scannow
- List the packages that are in a broken state.
> PS Select-String -Path "$env:windir\Logs\CBS\CBS.log" -Pattern 'CSI Payload Corrupt|Mark store corruption|missing' | Select-Object -Last 30
- If the same error stays, an in-place upgrade from an ISO of the same release rebuilds the store and keeps files and programs.

@ P:Sfc.Unrepaired | | The System File Checker could not repair every file
SFC found damaged Windows files and could not replace all of them. It takes its good copies from the component store, so the store is repaired first.
- Repair the component store, then run SFC again.
> ANY DISM /Online /Cleanup-Image /RestoreHealth
> ANY sfc /scannow
- List the files SFC could not repair.
> CMD findstr /c:"[SR]" %windir%\Logs\CBS\CBS.log | findstr /i "cannot repair"
- If the files are still damaged after a restart and a second run, plan an in-place upgrade from an ISO of the same release.

@ P:Image.Download | | The repair image could not be downloaded or failed its check
The download from Microsoft or the ISO share did not complete, or the finished file did not match its published hash. A partial download is kept and the next run resumes it.
- Check that the machine reaches the download servers.
> PS Test-NetConnection dl.delivery.mp.microsoft.com -Port 443
- Run the repair step again; it resumes the download.
> ANY powershell -NoProfile -ExecutionPolicy Bypass -File C:\Win-Maint\Win-Maint.ps1 -NoGui -SkipVolumeRepair -SkipCleanup -SkipWindowsUpdate -SkipCleanMgr -NoRestart
- Or copy an ISO of this Windows release into the work folder by hand.

@ P:Image.Space | | Not enough free space for the repair image
The repair image is several gigabytes and the work folder's drive does not have room for it.
- See what is using the space: the Disk use section of this report shows the biggest folders.
- Free space the standard way, then run again.
> ANY DISM /Online /Cleanup-Image /StartComponentCleanup
> ANY cleanmgr /d C:
- Or point Win-Maint at a work folder on a drive with more room, with -WorkFolder.

@ P:Image.Misfit | | A repair image does not fit this machine
An image in the work folder or the share has the right name but is for another build, processor type or kind of Windows, so it was not used.
- Compare the image with the machine. The log names the image and what did not match.
> ANY DISM /Get-ImageInfo /ImageFile:C:\Win-Maint\install.esd
- Replace it with an ISO of this machine's release and processor type under the same name.

@ P:Repair.Pending | | A restart was already pending when the repair started
Windows was waiting for a restart to finish earlier updates or repairs. DISM often cannot repair until that restart has happened.
- Restart, then run Win-Maint again.
> ANY shutdown /r /t 60 /c "Restart to finish pending updates"
- To cancel that restart within the 60 seconds:
> ANY shutdown /a

@ P:Step.Volume, P:Volume.NotChecked | | A volume could not be checked
The disk check could not run on a volume. The file system may be one chkdsk does not handle, the volume may be locked by another program, or the disk may not answer.
- See what Windows knows about the volumes.
> PS Get-Volume | Format-Table DriveLetter, FileSystemLabel, FileSystem, HealthStatus, OperationalStatus, SizeRemaining, Size -AutoSize
- Ask whether a volume is marked as needing a check (replace C: with the drive).
> ANY fsutil dirty query C:
- Scan it while Windows runs. This repairs nothing and is safe.
> ANY chkdsk C: /scan
- Schedule a full check for the next restart.
> ANY chkdsk C: /f

@ P:Volume.Errors | | The disk check found errors
chkdsk found damage in the file system. Small errors after a power cut are common; errors that come back point to a failing disk.
- Read the check's report in the event log.
> PS Get-WinEvent -FilterHashtable @{ LogName = 'Application'; Id = 1001, 26226, 26228 } -MaxEvents 5 -ErrorAction SilentlyContinue | Format-List TimeCreated, ProviderName, Message
- Check the disk's health. Anything but Healthy means back up now.
> PS Get-PhysicalDisk | Format-Table FriendlyName, MediaType, HealthStatus, OperationalStatus, Size -AutoSize
- Run the full check again after the restart to see whether the errors come back.

@ P:Step.Cleanup | | The cleanup step ended with an error
Part of the cleanup could not finish. What it had already deleted stays deleted; nothing is left half done.
- Read the Cleanup part of the log at the end of this report for the line that failed.
- Run only the cleanup again as a preview to see what it would do.
> ANY powershell -NoProfile -ExecutionPolicy Bypass -File C:\Win-Maint\Win-Maint.ps1 -NoGui -WhatIf -SkipRepair -SkipVolumeRepair -SkipWindowsUpdate -SkipCleanMgr

@ P:Step.Update, P:Update.Other | | Windows Update ended with an error
Looking for or installing updates failed with a code this report has no specific advice for.
- Find the update that failed and its code in the update history.
> PS Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WindowsUpdateClient'; Id = 20, 25, 31 } -MaxEvents 10 -ErrorAction SilentlyContinue | Format-List TimeCreated, Id, Message
- Write Windows Update's own log to the desktop and read its last lines.
> PS Get-WindowsUpdateLog -LogPath "$env:USERPROFILE\Desktop\WindowsUpdate.log"
- If updates keep failing, run Win-Maint with the Windows Update repair switched on.
> ANY powershell -NoProfile -ExecutionPolicy Bypass -File C:\Win-Maint\Win-Maint.ps1 -NoGui -RepairWindowsUpdate -SkipRepair -SkipVolumeRepair -SkipCleanup -SkipCleanMgr -NoRestart

@ P:Update.Network | | Windows Update could not reach the update servers
The machine could not connect to Microsoft or to its update server: no internet, a DNS problem, a proxy or firewall in the way, or a wrong clock (secure connections fail when the date is off).
- Test the connection to Windows Update.
> PS Test-NetConnection download.windowsupdate.com -Port 443
- See the proxy that Windows services use.
> ANY netsh winhttp show proxy
- Check the clock.
> ANY w32tm /query /status
- If the machine uses an internal update server, check that it answers.
> PS Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' -ErrorAction SilentlyContinue | Format-List WUServer

@ P:Update.Waiting | | Windows Update is waiting for a restart or another installation
An earlier update has to finish with a restart, or another installer was running. Nothing is wrong with Windows Update itself.
- Restart, then look for updates again.
> ANY shutdown /r /t 60 /c "Restart to finish pending updates"
- To see whether an installer is still running:
> PS Get-Process msiexec, TiWorker, TrustedInstaller -ErrorAction SilentlyContinue | Format-Table Name, Id, StartTime

@ P:Update.Servicing | | An update failed because Windows' component store is damaged
The update could not be applied because the store that holds Windows' components has errors. Resetting Windows Update does not help; the store has to be repaired.
- Run the component store repair and the System File Checker.
> ANY DISM /Online /Cleanup-Image /RestoreHealth
> ANY sfc /scannow
- Restart, then install updates again.

@ P:Update.DiskSpace, P:Find.DiskSpace | | A drive is running out of free space
Windows needs free space on its drive for updates, the page file and temporary files. Below about 10% the machine slows down, and updates and backups start to fail.
- The Disk use section of this report shows which folders take the space.
- Remove old Windows components and temporary files.
> ANY DISM /Online /Cleanup-Image /StartComponentCleanup
> ANY cleanmgr /d C:
- See how much space shadow copies (restore points, previous versions) may use.
> ANY vssadmin list shadowstorage
- On a machine that never hibernates, switching hibernation off frees a file as large as much of the memory.
> ANY powercfg /h off

@ P:Update.Policy | | A policy blocks Windows Update
A Group Policy or registry setting turns Windows Update off or hides it from this account. That is a decision someone made, so check before changing it.
- Show the update policies.
> PS Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate', 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU' -ErrorAction SilentlyContinue
- Write a report of every policy that applies to this machine.
> ANY gpresult /h "%USERPROFILE%\Desktop\policy-report.html" /f

@ P:Update.Access | | Windows Update was denied access
Something stopped Windows Update from writing its files: security software, changed permissions on the update folders, or the script not running as administrator.
- Check that the session is elevated.
> PS ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
- See which security software is installed, and try once with its real-time scanning paused.
> PS Get-CimInstance -Namespace root\SecurityCenter2 -ClassName AntiVirusProduct -ErrorAction SilentlyContinue | Format-Table displayName, pathToSignedProductExe
- Reset Windows Update's folders with Win-Maint.
> ANY powershell -NoProfile -ExecutionPolicy Bypass -File C:\Win-Maint\Win-Maint.ps1 -NoGui -RepairWindowsUpdate -SkipRepair -SkipVolumeRepair -SkipCleanup -SkipCleanMgr -NoRestart

@ P:Update.Installer | | An update's own installer failed (0x80070643)
Windows Update worked, but the installer inside one update ended with an error. It is most often a .NET update, a Defender platform update, or an update of the recovery partition when that partition is too small.
- Find which update failed.
> PS Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WindowsUpdateClient'; Id = 20 } -MaxEvents 5 -ErrorAction SilentlyContinue | Format-List TimeCreated, Message
- If it is a recovery (WinRE) update, look at the recovery partition.
> ANY reagentc /info
- If it is a .NET update, repair the component store and try again.
> ANY DISM /Online /Cleanup-Image /RestoreHealth

@ P:Update.Agent | | Windows Update itself is not working properly
The error comes from Windows Update's own parts: its services, its download folder or its database. Win-Maint resets these by itself when it sees this, once per run.
- Check the services Windows Update needs.
> PS Get-Service wuauserv, bits, cryptsvc, UsoSvc, DoSvc -ErrorAction SilentlyContinue | Format-Table Name, Status, StartType
- Reset Windows Update with Win-Maint: it stops the services, sets the SoftwareDistribution and catroot2 folders aside, registers the update libraries again and starts the services.
> ANY powershell -NoProfile -ExecutionPolicy Bypass -File C:\Win-Maint\Win-Maint.ps1 -NoGui -RepairWindowsUpdate -SkipRepair -SkipVolumeRepair -SkipCleanup -SkipCleanMgr -NoRestart
- If it still fails after the reset, repair the component store.
> ANY DISM /Online /Cleanup-Image /RestoreHealth

@ P:Update.Broken | | A service Windows Update needs is missing
One of Windows Update's services is not installed on this machine. A reset cannot bring a missing service back; Windows itself has to be repaired.
- See which update services exist.
> ANY sc query wuauserv
> ANY sc query bits
- Repair Windows' files.
> ANY DISM /Online /Cleanup-Image /RestoreHealth
> ANY sfc /scannow
- If the service is still missing, an in-place upgrade from an ISO of the same release puts it back.

@ P:Step.CleanMgr | | Disk Cleanup did not finish
cleanmgr ran longer than Win-Maint waits for it, did nothing at all for minutes, or ended with an error. It sometimes hangs on the Windows Update Cleanup stage, and its own window can stop until it is clicked.
- See whether it is still running.
> PS Get-Process cleanmgr -ErrorAction SilentlyContinue | Format-Table Id, StartTime, CPU
- Clean the component store directly instead.
> ANY DISM /Online /Cleanup-Image /StartComponentCleanup

@ P:Step.Report | | Part of this report could not be collected
The step that reads the machine's details ended with an error, so some sections are missing. The maintenance itself is not affected.
- The notes at the end of this report list what could not be read and why.
- Check that WMI answers, since most of the details come from it.
> PS Get-CimInstance Win32_OperatingSystem | Select-Object Caption, Version, LastBootUpTime
- If WMI itself is broken, check its repository.
> ANY winmgmt /verifyrepository

@ P:Step.Other, P:Generic | | Something in the run needs a look
The run reported this without a more specific explanation in the report.
- Read the step's part of the log at the end of this report: the lines just before the message usually say what led to it.
- Use the Ask AI buttons below, or search for the exact message.

@ P:Find.DiskHealth | | A disk reports that it is failing
Windows or the drive's own self-check (SMART) says the drive is unhealthy, worn out, too hot or making errors it cannot correct. Drives in this state can stop working without further warning.
- Back up everything on the drive now, before anything else.
- See what each drive reports.
> PS Get-PhysicalDisk | Format-Table FriendlyName, MediaType, HealthStatus, OperationalStatus, Size -AutoSize
> PS Get-PhysicalDisk | Get-StorageReliabilityCounter | Format-List DeviceId, Temperature, Wear, PowerOnHours, ReadErrorsTotal, WriteErrorsTotal
- Look for disk errors in the System log.
> PS Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'disk', 'Ntfs', 'stornvme', 'storahci' ; Level = 1, 2, 3 } -MaxEvents 20 -ErrorAction SilentlyContinue | Format-Table TimeCreated, ProviderName, Id, Message -Wrap
- Replace the drive. For a hot drive, check the fans and airflow first.

@ P:Find.Dirty | | A volume is marked as needing a check
Windows set the "dirty" mark on the volume, usually after a crash or power loss while files were being written. It wants to check the volume at the next start.
- Confirm the mark (replace C: with the drive).
> ANY fsutil dirty query C:
- Scan the volume now, without changing anything.
> ANY chkdsk C: /scan
- Let Windows repair it at the next restart.
> ANY chkdsk C: /f

@ P:Find.Restart | | Windows is waiting for a restart
Updates, repairs or file replacements are waiting for a restart. Until then they are not finished, and new updates and repairs can fail.
- Restart the machine when it suits.
> ANY shutdown /r /t 60 /c "Restart to finish pending updates"
- To cancel that restart within the 60 seconds:
> ANY shutdown /a

@ P:Find.Device | | A device is not working
Device Manager marks this hardware with a warning: its driver is missing, failed to start, or the device reported a fault.
- List the devices with a problem.
> PS Get-PnpDevice -PresentOnly | Where-Object { $_.Status -ne 'OK' } | Format-Table Class, FriendlyName, Status, Problem, InstanceId -AutoSize
- Let Windows look for the hardware and its drivers again.
> ANY pnputil /scan-devices
- Install the newest driver from the computer or device maker's support page. The hardware ID in the Machine section identifies the device.
- If the device is not needed, disabling it in Device Manager (devmgmt.msc) clears the warning.

@ P:Find.Defender | | No antivirus protection is active
Microsoft Defender's real-time protection is off and no other antivirus product is registered. Files are not checked as they are opened or downloaded.
- See Defender's state.
> PS Get-MpComputerStatus | Format-List AMServiceEnabled, AntivirusEnabled, RealTimeProtectionEnabled, IsTamperProtected, AntivirusSignatureLastUpdated
- Switch real-time protection back on.
> PS Set-MpPreference -DisableRealtimeMonitoring $false
- If the setting does not stay on, a policy or another security product controls it.
> PS Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender' -ErrorAction SilentlyContinue

@ P:Find.Signatures | | Defender's malware definitions are out of date
Defender recognises new malware through definitions that are updated several times a day. Old definitions miss new threats.
- Update them now.
> PS Update-MpSignature
> CMD "%ProgramFiles%\Windows Defender\MpCmdRun.exe" -SignatureUpdate
- If the update fails, check that the machine can reach Microsoft and that Windows Update works.

@ P:Find.Firewall | | Windows Firewall is switched off
The firewall is off for at least one kind of network, so the machine accepts incoming connections it would otherwise block. Some networks do this on purpose with another firewall product; check before changing it.
- See the state for each kind of network.
> PS Get-NetFirewallProfile | Format-Table Name, Enabled, DefaultInboundAction -AutoSize
- Switch it on for all of them.
> PS Set-NetFirewallProfile -Profile Domain, Private, Public -Enabled True
> CMD netsh advfirewall set allprofiles state on

@ P:Find.Activation | | Windows is not activated
This copy of Windows has no valid activation. It keeps working, but shows reminders, limits personalisation and may not be licensed.
- Show the licence details.
> CMD cscript //nologo %windir%\System32\slmgr.vbs /dlv
- Try to activate online.
> CMD cscript //nologo %windir%\System32\slmgr.vbs /ato
- In an organisation, check that the machine reaches the KMS server or has its multiple activation key.

@ P:Find.Uptime | | The machine has not been restarted for a long time
Updates and many fixes only take effect at a restart, and memory leaks add up over weeks. A restart every few weeks avoids a class of slow, odd problems.
- See when it was last started.
> PS (Get-CimInstance Win32_OperatingSystem).LastBootUpTime
- Restart when it suits.
> ANY shutdown /r /t 60 /c "Planned restart"

@ P:Find.Memory | | Memory is almost full
Nearly all memory was in use when the report was made. Windows then moves data to the page file on disk, which makes everything slow.
- See which programs use the most.
> PS Get-Process | Sort-Object WorkingSet64 -Descending | Select-Object -First 15 Name, Id, @{ n = 'MemoryMB'; e = { [math]::Round($_.WorkingSet64 / 1MB) } }
- If it is always like this, the machine needs more memory. The Memory section shows the free slots and the part numbers installed.

@ P:Find.Battery | | The battery is worn out
The battery holds much less than when it was new, so the machine runs for a shorter time away from mains power.
- Write Windows' battery report and open it.
> ANY powercfg /batteryreport /output "%USERPROFILE%\Desktop\battery-report.html"
- Replace the battery if the short running time is a problem.

@ P:Find.UpdatesOld | | No update has been installed for a long time
The newest installed update is more than two months old. Either updates are held back on purpose, or Windows Update is not working.
- Open Windows Update and check.
> ANY start ms-settings:windowsupdate
- See the last update events.
> PS Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WindowsUpdateClient' } -MaxEvents 15 -ErrorAction SilentlyContinue | Format-Table TimeCreated, Id, Message -Wrap
- If updates fail, run Win-Maint with the Windows Update repair switched on.
> ANY powershell -NoProfile -ExecutionPolicy Bypass -File C:\Win-Maint\Win-Maint.ps1 -NoGui -RepairWindowsUpdate -SkipRepair -SkipVolumeRepair -SkipCleanup -SkipCleanMgr -NoRestart

@ P:Find.Uac | | User Account Control is off
With UAC off every program an administrator starts has full rights without asking. Some server products want it off, so this may be deliberate.
- See the setting.
> PS Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' | Select-Object EnableLUA, ConsentPromptBehaviorAdmin
- To switch it on (takes effect after a restart):
> PS Set-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -Name EnableLUA -Value 1

@ P:Find.Smb1 | | The old SMB 1 file sharing protocol is on
SMB 1 is an outdated protocol with well-known security holes (the WannaCry attack used one). Only very old devices, such as old copiers and NAS boxes, still need it.
- See whether anything connected to this machine still uses it.
> PS Get-SmbSession | Select-Object ClientComputerName, ClientUserName, Dialect
- Switch it off.
> PS Set-SmbServerConfiguration -EnableSMB1Protocol $false -Force

@ P:Find.AutoLogon | | Windows signs in automatically
The machine signs an account in by itself at start-up. Anyone who can switch it on gets that account's access, and the password is stored on the machine.
- See which account is used.
> PS Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon' | Select-Object AutoAdminLogon, DefaultUserName, DefaultDomainName
- If this is not wanted, switch it off in netplwiz, or set AutoAdminLogon to 0.
> PS Set-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon' -Name AutoAdminLogon -Value 0

@ P:Find.SecureBoot | | Secure Boot is off
The firmware supports Secure Boot but it is switched off, so boot-level malware is not blocked. Windows 11 expects it to be on.
- Confirm the state.
> PS Confirm-SecureBootUEFI
- Switch it on in the firmware setup (usually F2, F10 or Del at start-up, under Security or Boot). Suspend BitLocker first if the drive is encrypted.
> PS Suspend-BitLocker -MountPoint C: -RebootCount 1

@ P:Find.Services | | Services that should be running are stopped
These services are set to start with Windows, are not started on demand, and ended with an error. Something that depends on them may not work.
- List them with their exit codes.
> PS Get-CimInstance Win32_Service -Filter "StartMode='Auto' AND State<>'Running'" | Format-Table Name, DisplayName, State, ExitCode -AutoSize
- Try to start one (replace the name) and read the error if it fails.
> PS Start-Service -Name 'ServiceName'
- See why it stopped.
> PS Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Service Control Manager'; Level = 1, 2, 3 } -MaxEvents 20 -ErrorAction SilentlyContinue | Format-Table TimeCreated, Id, Message -Wrap

@ P:Find.BitLocker | | The Windows drive of a portable computer is not encrypted
If this laptop is lost or stolen, its files can be read by taking the drive out. BitLocker prevents that.
- See the state of every drive.
> ANY manage-bde -status
- Switch BitLocker on in Settings, under Privacy and security, Device encryption or BitLocker. Save the recovery key somewhere other than this computer.

@ P:Find.TimeSource | | The clock is not synchronised with a time server
The machine uses its own hardware clock instead of a time server, so its time drifts. A wrong clock breaks sign-in to a domain, secure connections and Windows Update.
- See where the time comes from.
> ANY w32tm /query /status
- Synchronise now.
> ANY w32tm /resync /force
- On a machine that is not in a domain, use Microsoft's time server.
> ANY w32tm /config /manualpeerlist:"time.windows.com,0x9" /syncfromflags:manual /update

@ E:Microsoft-Windows-Kernel-Power:41 | promote | The computer restarted without shutting down properly
Windows found at start-up that it had not been shut down cleanly: it lost power, was reset or switched off by hand, or froze. The event itself does not say why.
- See whether Windows crashed (a blue screen) just before.
> PS Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = 1001, 6008 } -MaxEvents 10 -ErrorAction SilentlyContinue | Format-Table TimeCreated, ProviderName, Id, Message -Wrap
- Look for crash dump files.
> PS Get-ChildItem "$env:windir\Minidump", "$env:windir\MEMORY.DMP" -ErrorAction SilentlyContinue | Format-Table LastWriteTime, Length, FullName
- With no crash recorded, suspect power: the power supply, the battery, a loose cable, a UPS, overheating, or someone holding the power button.
- On a laptop that does this when it sleeps, update the firmware (BIOS) and the chipset drivers.

@ E:EventLog:6008 | promote | The previous shutdown was unexpected
Windows notes at start-up that the last session did not end with a normal shutdown. It goes with a power loss, a crash, a freeze or a hard reset.
- See what happened around that time.
> PS Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = 41, 1001, 6008 } -MaxEvents 10 -ErrorAction SilentlyContinue | Format-Table TimeCreated, ProviderName, Id, Message -Wrap
- If there is no crash event near it, check the power supply and whether someone switched the machine off.

@ E:Microsoft-Windows-WER-SystemErrorReporting:1001, E:BugCheck:1001 | promote | Windows crashed with a blue screen
Windows stopped with a stop error (bugcheck) and restarted. The message holds the stop code and where the memory dump was saved.
- List the crash dumps.
> PS Get-ChildItem "$env:windir\Minidump" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Format-Table LastWriteTime, Length, Name
- Search for the stop code in the message (the first number after "bugcheck was:"). It names the kind of fault.
- Most crashes come from a driver. Update the graphics, storage, network and chipset drivers and the firmware from the manufacturer.
- Test the memory if the stop codes differ each time.
> ANY mdsched.exe
- Check Windows' own files.
> ANY sfc /scannow

@ E:disk:7 | promote | A disk has a bad block
The drive could not read or write one of its blocks. Single events can happen; repeated ones mean the drive is failing.
- Back up the drive now.
- See the health of every drive.
> PS Get-PhysicalDisk | Format-Table FriendlyName, MediaType, HealthStatus, OperationalStatus, Size -AutoSize
- Let Windows map out the bad blocks at the next restart (replace C: with the drive; this takes long on big disks).
> ANY chkdsk C: /r
- Replace the drive if the event comes back.

@ E:disk:11, E:disk:51, E:disk:153, E:disk:157, E:stornvme:11, E:storahci:129, E:stornvme:129, E:iaStorA:129, E:iaStorAC:129, E:storvsc:129 | promote | A disk or its controller stopped answering
Windows had to repeat or reset a read or write because the drive or its controller did not answer in time. Causes: a failing drive, a bad cable or connector, old storage drivers or firmware, or power saving on the link.
- Back up first if this repeats.
- See the health and error counters of every drive.
> PS Get-PhysicalDisk | Get-StorageReliabilityCounter | Format-List DeviceId, Temperature, Wear, ReadErrorsTotal, WriteErrorsTotal, ReadLatencyMax, WriteLatencyMax
- Update the storage controller driver and the drive's firmware from the manufacturer.
- On a desktop or server, reseat or replace the drive's data cable.
- For event 129 on a laptop SSD, switch off link power management.
> ANY powercfg /setacvalueindex scheme_current sub_disk 0b2d69d7-a2a1-449c-9680-f91c70521c60 0

@ E:Ntfs:55, E:Microsoft-Windows-Ntfs:55, E:Ntfs:137, E:Microsoft-Windows-Ntfs:98, E:Ntfs:140, E:Microsoft-Windows-Ntfs:140 | promote | The file system on a volume is damaged
NTFS found damage in its own structures or could not write data to the disk. It follows crashes and power cuts, and a failing disk.
- Scan the volume named in the message (replace C:). This repairs nothing and is safe.
> ANY chkdsk C: /scan
- Repair it at the next restart.
> ANY chkdsk C: /f
- If the errors come back, check the disk's health and back up.
> PS Get-PhysicalDisk | Format-Table FriendlyName, HealthStatus, OperationalStatus -AutoSize

@ E:Microsoft-Windows-WHEA-Logger:1, E:Microsoft-Windows-WHEA-Logger:18, E:Microsoft-Windows-WHEA-Logger:20, E:Microsoft-Windows-WHEA-Logger:46 | promote | The hardware reported a fatal error
The processor, memory or mainboard reported an error it could not correct. This is a hardware fault, not a Windows one.
- Read the full event for the component named (processor core, memory, PCI Express device).
> PS Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WHEA-Logger' } -MaxEvents 5 -ErrorAction SilentlyContinue | Format-List TimeCreated, Id, Message
- Update the firmware (BIOS) and chipset drivers.
- Remove any overclocking or memory profile (XMP), and check cooling.
- Test the memory.
> ANY mdsched.exe

@ E:Microsoft-Windows-WHEA-Logger:17, E:Microsoft-Windows-WHEA-Logger:19, E:Microsoft-Windows-WHEA-Logger:47 | | The hardware corrected an error
A component made an error and corrected it by itself, so nothing was lost. A few are normal for some devices; a steady stream points to a part that is going bad or a power saving feature that misbehaves.
- See which component reports it.
> PS Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WHEA-Logger' } -MaxEvents 5 -ErrorAction SilentlyContinue | Format-List TimeCreated, Id, Message
- For a PCI Express device (often an NVMe drive or network card), update its driver and firmware, and try switching off link state power management.
> ANY powercfg /setacvalueindex scheme_current sub_pciexpress aspm 0

@ E:volmgr:46, E:volmgr:161 | | Windows could not set up or write a crash dump
Windows could not prepare the file it writes memory to when it crashes, usually because the page file on the Windows drive is missing or too small. A later crash then leaves nothing to analyse.
- See the page file and crash dump settings.
> PS Get-CimInstance Win32_PageFileUsage | Format-Table Name, AllocatedBaseSize, CurrentUsage
> PS Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\CrashControl' | Select-Object CrashDumpEnabled, DumpFile, MinidumpDir
- Let Windows manage the page file (System Properties, Advanced, Performance, Advanced, Virtual memory).
> ANY SystemPropertiesAdvanced.exe

@ E:Service Control Manager:7000, E:Service Control Manager:7001, E:Service Control Manager:7009, E:Service Control Manager:7011, E:Service Control Manager:7022, E:Service Control Manager:7038 | | A service did not start
A service failed to start: its program is missing, its account's password changed, a service it depends on did not start, or it took too long.
- The message names the service. See its state and settings (replace the name).
> ANY sc qc "ServiceName"
> ANY sc query "ServiceName"
- Try to start it and read the error.
> PS Start-Service -Name 'ServiceName'
- For "logon failure" (7038), enter the account's current password in the service's Log On tab.
> ANY services.msc
- For a timeout at start-up only (7009, 7011), the machine was busy; set the service to Automatic (Delayed Start).

@ E:Service Control Manager:7023, E:Service Control Manager:7024, E:Service Control Manager:7031, E:Service Control Manager:7032, E:Service Control Manager:7034 | | A service stopped unexpectedly
A service ended with an error or crashed while it was running. Windows may have restarted it by itself.
- The message names the service. See whether it runs now (replace the name).
> PS Get-Service -Name 'ServiceName' | Format-List Name, Status, StartType
- Look for the crash in the Application log.
> PS Get-WinEvent -FilterHashtable @{ LogName = 'Application'; Id = 1000, 1026 } -MaxEvents 10 -ErrorAction SilentlyContinue | Format-Table TimeCreated, Id, Message -Wrap
- Update or repair the program the service belongs to. For a Windows service, check Windows' files.
> ANY sfc /scannow

@ E:Service Control Manager:7026 | | A driver did not load at start-up
One or more boot or system drivers failed to load. Often it is a leftover from removed software or hardware and harmless.
- The message names the drivers. See whether a device has a problem.
> PS Get-PnpDevice -PresentOnly | Where-Object { $_.Status -ne 'OK' } | Format-Table Class, FriendlyName, Status, Problem -AutoSize
- If the driver belongs to software that was removed, remove its leftover driver service (replace the name; only when you are sure).
> ANY sc qc "DriverName"

@ E:Microsoft-Windows-DistributedCOM:10016 | benign | A program lacked a COM permission
A Windows component tried to use another one without the permission to do so. Microsoft documents this event as expected on many systems, and it does no harm.
- No action is needed. If it fills the log, it can be filtered out of views; changing the permissions is not recommended.

@ E:Microsoft-Windows-DistributedCOM:10010, E:Microsoft-Windows-DistributedCOM:10005, E:Microsoft-Windows-DistributedCOM:10001 | | A background component did not start in time
Windows asked a component to start and it did not register in time. Occasional events at start-up or shutdown are harmless; frequent ones mean the named component or its service is broken.
- The message holds a class ID in braces. Find what it belongs to (replace the ID).
> PS Get-ItemProperty 'Registry::HKEY_CLASSES_ROOT\CLSID\{00000000-0000-0000-0000-000000000000}' -ErrorAction SilentlyContinue
- Check Windows' files if a Windows component is named.
> ANY sfc /scannow

@ E:Microsoft-Windows-Time-Service:129, E:Microsoft-Windows-Time-Service:134, E:Microsoft-Windows-Time-Service:36, E:Microsoft-Windows-Time-Service:50 | | The clock could not be synchronised
Windows could not reach its time server or the time differed too much. A drifting clock breaks domain sign-in and secure connections.
- See the time source and when it last synchronised.
> ANY w32tm /query /status
- Synchronise now.
> ANY w32tm /resync /force
- In a domain, let Windows find the time source again.
> ANY w32tm /config /syncfromflags:domhier /update

@ E:Microsoft-Windows-DNS-Client:1014 | | A name could not be looked up
No DNS server answered when Windows looked up the name in the message. Occasional events happen while the network changes; many mean the DNS servers are wrong or unreachable.
- See which DNS servers are set.
> PS Get-DnsClientServerAddress -AddressFamily IPv4 | Format-Table InterfaceAlias, ServerAddresses -AutoSize
- Test a lookup.
> PS Resolve-DnsName www.microsoft.com
- Clear the DNS cache.
> ANY ipconfig /flushdns

@ E:NETLOGON:5719, E:NETLOGON:5722, E:NETLOGON:3210, E:NETLOGON:5805 | | The machine could not talk to its domain
The computer could not reach a domain controller, or its secure connection to the domain is broken. At start-up before the network is ready this is harmless; otherwise sign-ins and policies fail.
- Test the connection to the domain.
> PS Test-ComputerSecureChannel -Verbose
> ANY nltest /dsgetdc:%USERDNSDOMAIN%
- Repair the secure channel (asks for a domain account that may do this).
> PS Test-ComputerSecureChannel -Repair -Credential (Get-Credential)
- If it only happens at start-up, switch on the policy "Always wait for the network at computer startup and logon".

@ E:Tcpip:4199 | promote | Another device uses this computer's IP address
Windows found a second device on the network with the same address. One of the two loses its connection.
- See this machine's addresses and whether they come from DHCP.
> ANY ipconfig /all
- Find the other device's hardware address.
> ANY arp -a
- Give one of them another address, or let both use DHCP. On a DHCP address, renew it.
> ANY ipconfig /release
> ANY ipconfig /renew

@ E:Tcpip:4227, E:Tcpip:4231 | | The machine ran out of network ports
A program opened and closed so many connections that Windows ran out of free port numbers for a while. New connections fail until ports are free again.
- See which process holds the most connections.
> PS Get-NetTCPConnection | Group-Object OwningProcess | Sort-Object Count -Descending | Select-Object -First 10 Count, @{ n = 'Process'; e = { (Get-Process -Id $_.Name -ErrorAction SilentlyContinue).Name } }
- See the range of ports available.
> ANY netsh int ipv4 show dynamicport tcp

@ E:Schannel:36871, E:Schannel:36874, E:Schannel:36887, E:Schannel:36888, E:Schannel:36882 | benign | A secure connection could not be set up
A TLS connection failed because the two sides shared no protocol version or cipher, or a certificate was not trusted. Scanners and old devices on the network cause most of these, and they are usually harmless.
- If a program you use fails at the same time, see which TLS versions it and the server allow. Old software may need TLS 1.2 switched on for .NET.
> PS Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\.NETFramework\v4.0.30319' -ErrorAction SilentlyContinue | Select-Object SchUseStrongCrypto, SystemDefaultTlsVersions

@ E:Microsoft-Windows-GroupPolicy:1058, E:Microsoft-Windows-GroupPolicy:1030, E:Microsoft-Windows-GroupPolicy:1129, E:Microsoft-Windows-GroupPolicy:1006, E:Microsoft-Windows-GroupPolicy:1055 | | Group Policy could not be applied
The machine could not read its policies from the domain: the network or DNS was not ready, a domain controller was unreachable, or the policy files on the server are damaged.
- Apply policy again and read the result.
> ANY gpupdate /force
- Write a report of what applied and what failed.
> ANY gpresult /h "%USERPROFILE%\Desktop\policy-report.html" /f
- Check that the domain's policy share answers.
> CMD dir \\%USERDNSDOMAIN%\SYSVOL

@ E:Microsoft-Windows-WindowsUpdateClient:20, E:Microsoft-Windows-WindowsUpdateClient:25, E:Microsoft-Windows-WindowsUpdateClient:31, E:Microsoft-Windows-WindowsUpdateClient:16 | | An update failed
Windows Update could not download or install an update. The message names the update and the error code.
- See the newest failures with their codes.
> PS Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WindowsUpdateClient'; Id = 20, 25, 31 } -MaxEvents 10 -ErrorAction SilentlyContinue | Format-List TimeCreated, Id, Message
- Repair Windows' files, then try again.
> ANY DISM /Online /Cleanup-Image /RestoreHealth
- If many different updates fail, reset Windows Update with Win-Maint.
> ANY powershell -NoProfile -ExecutionPolicy Bypass -File C:\Win-Maint\Win-Maint.ps1 -NoGui -RepairWindowsUpdate -SkipRepair -SkipVolumeRepair -SkipCleanup -SkipCleanMgr -NoRestart

@ E:volsnap:25, E:volsnap:36, E:volsnap:27, E:volsnap:35 | | Shadow copies were deleted or could not grow
Windows deleted restore points or previous versions, or could not make room for them, because their storage area filled up or the disk was too busy. Backups that rely on shadow copies can fail.
- See how much space shadow copies have and use.
> ANY vssadmin list shadowstorage
- Give them more room on the drive (replace C: and the size).
> ANY vssadmin resize shadowstorage /for=C: /on=C: /maxsize=15%

@ E:Application Popup:26, E:Application Popup:56 | | Windows showed an error box nobody may have seen
A program or Windows itself put up an error message. On a server nobody is there to read it, so the text is kept in the log.
- The message holds the text of the box. Search for its exact wording, or use the Ask AI buttons.

@ E:Microsoft-Windows-Resource-Exhaustion-Detector:2004 | promote | Windows ran low on memory
Memory and page file together were nearly full, and Windows named the programs using the most. Programs fail or the machine freezes when this happens.
- See the biggest users of memory now.
> PS Get-Process | Sort-Object PrivateMemorySize64 -Descending | Select-Object -First 10 Name, Id, @{ n = 'PrivateMB'; e = { [math]::Round($_.PrivateMemorySize64 / 1MB) } }
- Let Windows manage the page file size, and make sure its drive has free space.
> ANY SystemPropertiesAdvanced.exe
- If one program keeps growing, it has a memory leak: update it or restart it on a schedule.

@ E:srv:2013 | promote | A shared disk is almost full
The file server service warns that a disk it shares has little space left.
- See free space on every drive.
> PS Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' | Format-Table DeviceID, @{ n = 'SizeGB'; e = { [math]::Round($_.Size / 1GB, 1) } }, @{ n = 'FreeGB'; e = { [math]::Round($_.FreeSpace / 1GB, 1) } }
- The Disk use section of this report shows the biggest folders.

@ E:srv:2017, E:srv:2019, E:srv:2020, E:srv:2021, E:srv:2022 | | The file server ran short of memory or was too slow
The file server service could not get the memory it needed or could not keep up with requests. A leaking driver or a very busy disk is the usual cause.
- See how kernel memory is used.
> PS Get-Counter '\Memory\Pool Nonpaged Bytes', '\Memory\Pool Paged Bytes' | Select-Object -ExpandProperty CounterSamples | Format-Table Path, CookedValue
- Update storage, network and antivirus drivers, the usual sources of such leaks.

@ E:Display:4101 | | The graphics driver stopped answering and recovered
The display driver hung and Windows restarted it. The screen goes black for a moment. Repeated events mean an unstable graphics driver or an overheating graphics card.
- See the driver's version and date.
> PS Get-CimInstance Win32_VideoController | Format-List Name, DriverVersion, DriverDate
- Install the newest driver from the graphics or computer maker (not through Windows Update).
- Check the card's cooling, and remove any overclocking.

@ E:Microsoft-Windows-User Profiles Service:1530, E:Microsoft-Windows-User Profiles Service:1534 | benign | A program kept a user's registry open at sign-out
At sign-out Windows found a program still holding the user's registry and released it itself. Nothing is lost, and the event needs no action.
- No action is needed.

@ E:Microsoft-Windows-User Profiles Service:1511, E:Microsoft-Windows-User Profiles Service:1515, E:Microsoft-Windows-User Profiles Service:1500, E:Microsoft-Windows-User Profiles Service:1502, E:Microsoft-Windows-User Profiles Service:1508 | promote | A user was signed in with a temporary profile
Windows could not load a user's own profile, so the user got an empty temporary one. Files saved to the desktop in that session are lost at sign-out.
- See the profiles Windows knows and look for entries ending in .bak.
> PS Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList' | ForEach-Object { '{0}  {1}' -f $_.PSChildName, (Get-ItemProperty $_.PSPath).ProfileImagePath }
- Check the disk for errors, a common cause.
> ANY chkdsk C: /scan
- Restart and have the user sign in again. If the temporary profile comes back, the user's registry file (NTUSER.DAT) is damaged and the profile must be rebuilt.

@ E:Microsoft-Windows-Winlogon:6005, E:Microsoft-Windows-Winlogon:6006 | | Sign-in was slow
A part of the sign-in (often Group Policy, a logon script or a mapped drive) took more than a minute.
- The message names the slow part. For Group Policy, see what took the time.
> ANY gpresult /h "%USERPROFILE%\Desktop\policy-report.html" /f

@ E:Microsoft-Windows-Kernel-PnP:219, E:Microsoft-Windows-Kernel-PnP:411, E:Microsoft-Windows-Kernel-PnP:442 | | A device's driver did not load
Windows could not load the driver for the device named in the message. The device does not work, or works only partly.
- List the devices with a problem.
> PS Get-PnpDevice -PresentOnly | Where-Object { $_.Status -ne 'OK' } | Format-Table Class, FriendlyName, Status, Problem, InstanceId -AutoSize
- Install the newest driver from the manufacturer, then let Windows look again.
> ANY pnputil /scan-devices

@ E:Microsoft-Windows-DriverFrameworks-UserMode:10110, E:Microsoft-Windows-DriverFrameworks-UserMode:10111 | | A device driver crashed and was restarted
A user-mode driver (USB devices, sensors, smart card readers and the like) crashed. Windows restarted it, and the device may have dropped out for a moment.
- The message names the device. Update its driver, or try another USB port or cable.

@ E:ACPI:13, E:ACPI:15, E:ACPI:5 | | The firmware's power management misbehaved
The mainboard's embedded controller did not answer Windows correctly. It is a firmware matter and usually harmless, though it can go with sleep and battery oddities.
- Update the firmware (BIOS) and chipset drivers from the computer maker.

@ E:Microsoft-Windows-Security-SPP:8198, E:Microsoft-Windows-Security-SPP:8200, E:Microsoft-Windows-Security-SPP:1058, E:Microsoft-Windows-Security-SPP:8193 | | Windows or Office activation failed
The licensing service could not activate or renew a licence, usually because it could not reach the activation server.
- Show the licence state.
> CMD cscript //nologo %windir%\System32\slmgr.vbs /dlv
- Try to activate.
> CMD cscript //nologo %windir%\System32\slmgr.vbs /ato

@ E:Microsoft-Windows-CAPI2:513 | benign | A backup component could not read a system service's settings
While a shadow copy was made, the cryptographic service was denied access to one service's description. Backups still work, and Microsoft describes the event as harmless.
- No action is needed.

@ E:Microsoft-Windows-CAPI2:4107, E:Microsoft-Windows-CAPI2:11, E:Microsoft-Windows-CAPI2:4101 | | A certificate list could not be updated
Windows could not fetch or check its list of trusted root certificates. The cause is usually a blocked connection to Microsoft or a wrong clock.
- Check the clock.
> ANY w32tm /query /status
- Test that the certificate servers are reachable.
> PS Test-NetConnection ctldl.windowsupdate.com -Port 80

@ E:Application Error:1000 | | A program crashed
A program stopped because of an error in itself or in a module it loaded. The message names the program and the faulting module.
- See the newest crashes.
> PS Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = 'Application Error' } -MaxEvents 10 -ErrorAction SilentlyContinue | Format-Table TimeCreated, Message -Wrap
- Update or repair the program named. If the faulting module is a Windows file (ntdll.dll, KERNELBASE.dll), the program is still the usual cause.
- If many different programs crash, test Windows' files and the memory.
> ANY sfc /scannow
> ANY mdsched.exe

@ E:Application Hang:1002 | | A program stopped responding
A program's window did not react for several seconds and was closed, by the user or by Windows.
- Occasional hangs are normal. If one program hangs often, update it, and check whether the disk or network it uses is slow.
> PS Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = 'Application Hang' } -MaxEvents 10 -ErrorAction SilentlyContinue | Format-Table TimeCreated, Message -Wrap

@ E:.NET Runtime:1026, E:.NET Runtime:1023, E:.NET Runtime:1025 | | A .NET program crashed
A program written for .NET ended with an error it did not handle. The message holds the error and the place in the program.
- The first lines of the message name the program and the exception. Update or repair that program.
- If several .NET programs fail, repair .NET through the component store.
> ANY DISM /Online /Cleanup-Image /RestoreHealth

@ E:Windows Error Reporting:1001 | benign | Windows recorded a problem report
Windows Error Reporting wrote down the details of a crash or failure, to send to Microsoft if allowed. The event is a record, not a new problem; the event just before it is the cause.
- No action for this event. Look at the crash or hang it belongs to.

@ E:MsiInstaller:11708, E:MsiInstaller:1024, E:MsiInstaller:11714, E:MsiInstaller:10005, E:MsiInstaller:1013, E:MsiInstaller:11722 | | An installation failed
A Windows Installer package could not be installed, repaired or removed. The message names the product and usually the reason.
- Run the installer again with a log and read the lines around "Return value 3".
> CMD msiexec /i "C:\path\to\package.msi" /L*v "%TEMP%\msi-install.log"
- Check that the Windows Installer service works.
> ANY sc query msiserver

@ E:ESENT:455, E:ESENT:467, E:ESENT:474, E:ESENT:490, E:ESENT:489, E:ESENT:454 | | A Windows database could not be opened or is damaged
A component that keeps its data in a small built-in database (Windows Update, Search, and others) could not read or write it. The message names the program and the file.
- If the file is under SoftwareDistribution or catroot2, reset Windows Update with Win-Maint.
> ANY powershell -NoProfile -ExecutionPolicy Bypass -File C:\Win-Maint\Win-Maint.ps1 -NoGui -RepairWindowsUpdate -SkipRepair -SkipVolumeRepair -SkipCleanup -SkipCleanMgr -NoRestart
- Check the disk the file is on.
> ANY chkdsk C: /scan
- See whether antivirus software scans that folder, and exclude it if the maker says so.

@ E:VSS:8193, E:VSS:8194, E:VSS:12289, E:VSS:22, E:VSS:12293, E:VSS:13 | | The shadow copy service had an error
The Volume Shadow Copy Service, which backups and restore points use, could not do its work. Event 8194 with "Access is denied" is harmless.
- See whether all the service's writers are healthy.
> ANY vssadmin list writers
- See the installed providers; a leftover provider from old backup software is a common cause.
> ANY vssadmin list providers
- Restart the services, then try the backup again.
> PS Restart-Service -Name VSS, swprv -Force -ErrorAction SilentlyContinue

@ E:SideBySide:33, E:SideBySide:35, E:SideBySide:59, E:SideBySide:63, E:SideBySide:78, E:SideBySide:80 | | A program's component set-up is wrong
A program asked for a version of a shared component (often a Visual C++ runtime) that is not installed, or its description file has an error. That program may not start.
- The message names the program and the component. Install the matching Visual C++ Redistributable from Microsoft, or reinstall the program.
> PS Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like '*Visual C++*' } | Sort-Object DisplayName | Format-Table DisplayName, DisplayVersion -AutoSize

@ E:Microsoft-Windows-Perflib:1008, E:Microsoft-Windows-Perflib:1023, E:Microsoft-Windows-Perflib:1021, E:Microsoft-Windows-Perflib:2004, E:Perflib:1008, E:Perflib:1023 | | A performance counter could not be loaded
A component's performance counters are damaged or its counter library is missing. Monitoring tools show gaps; nothing else is affected.
- Rebuild the performance counters.
> ANY lodctr /R
- Then let WMI pick them up again.
> ANY winmgmt /resyncperf

@ E:Microsoft-Windows-WMI:10, E:Microsoft-Windows-WMI:24, E:Microsoft-Windows-WMI:43 | | A WMI event subscription has an error
Something registered a watch in WMI that no longer works, often a leftover from removed software. It is noise more than harm.
- Check that WMI's database is consistent.
> ANY winmgmt /verifyrepository
- If it reports inconsistency, repair it.
> ANY winmgmt /salvagerepository

@ E:Microsoft-Windows-Search:3028, E:Microsoft-Windows-Search:3036, E:Microsoft-Windows-Search:7010, E:Microsoft-Windows-Search:7042, E:Microsoft-Windows-Search:3104 | | The search index has a problem
Windows Search could not read some content or its index is damaged. Searching in Explorer, the Start menu or Outlook returns less than it should.
- Restart the search service.
> PS Restart-Service -Name WSearch -Force
- Rebuild the index: Control Panel, Indexing Options, Advanced, Rebuild.
> ANY control.exe srchadmin.dll

@ E:Microsoft-Windows-Wininit:1015 | promote | A critical Windows process failed
A process Windows cannot run without ended, and the machine had to restart.
- See what happened just before.
> PS Get-WinEvent -FilterHashtable @{ LogName = 'System'; Level = 1, 2 } -MaxEvents 30 -ErrorAction SilentlyContinue | Format-Table TimeCreated, ProviderName, Id, Message -Wrap
- Check Windows' files.
> ANY DISM /Online /Cleanup-Image /RestoreHealth
> ANY sfc /scannow

@ E:Microsoft-Windows-RestartManager:10010, E:Microsoft-Windows-RestartManager:10006 | benign | A program could not be restarted after an update
An installer asked Windows to close and reopen a program and that did not work. The program keeps using its old files until it, or the machine, is restarted.
- Restart the machine when it suits.

@ E:Microsoft-Windows-Windows Defender:1006, E:Microsoft-Windows-Windows Defender:1116, E:Microsoft-Windows-Windows Defender:1015 | promote | Defender found malware or suspicious behaviour
Microsoft Defender detected a threat. The message names it and the file or process it was found in.
- See what was found and what Defender did with it.
> PS Get-MpThreatDetection | Sort-Object InitialDetectionTime -Descending | Select-Object -First 10 InitialDetectionTime, ProcessName, Resources, ActionSuccess
> PS Get-MpThreat | Format-Table ThreatName, SeverityID, IsActive -AutoSize
- Run a full scan.
> PS Start-MpScan -ScanType FullScan
- If the same threat returns, scan with Microsoft Defender Offline, which runs before Windows starts.
> PS Start-MpWDOScan

@ E:Microsoft-Windows-Windows Defender:1008, E:Microsoft-Windows-Windows Defender:1118, E:Microsoft-Windows-Windows Defender:1119 | promote | Defender could not remove a threat
Defender found a threat and its attempt to clean, quarantine or remove it failed. The threat may still be active.
- See the threats that are still active.
> PS Get-MpThreat | Where-Object { $_.IsActive } | Format-Table ThreatName, SeverityID -AutoSize
- Scan with Microsoft Defender Offline. This restarts the machine and scans before Windows starts.
> PS Start-MpWDOScan

@ E:Microsoft-Windows-Windows Defender:2001, E:Microsoft-Windows-Windows Defender:2003, E:Microsoft-Windows-Windows Defender:2004, E:Microsoft-Windows-Windows Defender:2012 | | Defender could not update its definitions
Defender could not download or apply new malware definitions.
- Try the update by hand and read the error.
> PS Update-MpSignature
- Check the connection to Microsoft.
> PS Test-NetConnection definitionupdates.microsoft.com -Port 443
- Reset the definitions and update again.
> CMD "%ProgramFiles%\Windows Defender\MpCmdRun.exe" -RemoveDefinitions -All
> CMD "%ProgramFiles%\Windows Defender\MpCmdRun.exe" -SignatureUpdate

@ E:Microsoft-Windows-Windows Defender:3002, E:Microsoft-Windows-Windows Defender:5001, E:Microsoft-Windows-Windows Defender:5008, E:Microsoft-Windows-Windows Defender:5010, E:Microsoft-Windows-Windows Defender:5012 | promote | Defender's protection was switched off or failed
Real-time protection or scanning was turned off, or the protection engine failed. Unless another antivirus product took over, files are not being checked.
- See Defender's state.
> PS Get-MpComputerStatus | Format-List AMServiceEnabled, AntivirusEnabled, RealTimeProtectionEnabled, IsTamperProtected
- Switch real-time protection on.
> PS Set-MpPreference -DisableRealtimeMonitoring $false

@ E:Microsoft-Windows-Windows Defender:1002, E:Microsoft-Windows-Windows Defender:1005 | | A Defender scan stopped before it finished
A scan was stopped or failed. One event is nothing; if scans never finish, the next scheduled one is overdue.
- See when the last scans finished.
> PS Get-MpComputerStatus | Format-List QuickScanEndTime, FullScanEndTime
- Start a quick scan.
> PS Start-MpScan -ScanType QuickScan

@ E:Microsoft-Windows-Security-Auditing:4625 | | Sign-ins failed
Someone, or some program, tried to sign in with a wrong password or account. A handful are normal. Hundreds from one address mean a guessing attack, or a service or mapped drive that still uses an old password.
- Count the failures by account and by where they came from.
> PS Get-WinEvent -FilterHashtable @{ LogName = 'Security'; Id = 4625 } -MaxEvents 500 -ErrorAction SilentlyContinue | ForEach-Object { '{0} from {1}' -f $_.Properties[5].Value, $_.Properties[19].Value } | Group-Object | Sort-Object Count -Descending | Select-Object -First 15 Count, Name
- If the address is on the internet, close Remote Desktop to the internet or put it behind a VPN.
- If the account is your own, look for a service, task or saved connection with an old password.

@ E:Microsoft-Windows-Security-Auditing:4740 | promote | An account was locked out
An account was locked after too many wrong passwords. The message names the account and the computer the attempts came from.
- See the lockouts.
> PS Get-WinEvent -FilterHashtable @{ LogName = 'Security'; Id = 4740 } -MaxEvents 20 -ErrorAction SilentlyContinue | Format-List TimeCreated, Message
- On the computer named, look for a saved password, a mapped drive, a phone's mail app or a service that still uses the old password.

@ E:Microsoft-Windows-Servicing:3, E:Microsoft-Windows-Servicing:4375, E:Microsoft-Windows-Servicing:4385, E:Microsoft-Windows-WUSA:3 | | A Windows component or update could not be installed
The servicing system could not apply a package. The message names the package and the error code.
- Repair the component store and try again.
> ANY DISM /Online /Cleanup-Image /RestoreHealth
- Read the servicing log around the failure.
> PS Select-String -Path "$env:windir\Logs\CBS\CBS.log" -Pattern ', Error ' | Select-Object -Last 20

@ E:Microsoft-Windows-Backup:5, E:Microsoft-Windows-Backup:9, E:Microsoft-Windows-Backup:517, E:Microsoft-Windows-Backup:521, E:Microsoft-Windows-Backup:546 | promote | A Windows backup failed
Windows Server Backup or File History could not finish a backup.
- See the result of the last backups.
> ANY wbadmin get versions
- Check that the backup target is connected and has free space, and that shadow copies work.
> ANY vssadmin list writers

@ E:Microsoft-Windows-Kernel-Processor-Power:37 | benign | The firmware limits the processor's speed
The firmware is holding the processor below its full speed, usually to limit heat or because of a power setting. If it has always been so, it is by design.
- If the machine feels slow, check cooling (dust, fans) and the power plan.
> ANY powercfg /getactivescheme

@ E:Microsoft-Windows-Kernel-EventTracing:2, E:Microsoft-Windows-Kernel-EventTracing:3, E:Microsoft-Windows-Kernel-EventTracing:28 | benign | A diagnostic recording could not start
One of Windows' built-in diagnostic traces could not start or reached its size limit. It affects only that diagnostic data.
- No action is needed.

@ E:Microsoft-Windows-PowerShell:4104, E:Microsoft-Windows-PowerShell:4100, E:PowerShell:403 | benign | PowerShell recorded a script
Windows logs a script as a warning when it contains commands that could be misused. Win-Maint itself is logged this way, because it works with services, the registry and downloads.
- If the script in the message is one you ran, no action is needed. If you do not recognise it, find out what started it.

@ E:Microsoft-Windows-DeviceSetupManager:131, E:Microsoft-Windows-DeviceSetupManager:200, E:Microsoft-Windows-DeviceSetupManager:201, E:Microsoft-Windows-DeviceSetupManager:202 | benign | Device information could not be downloaded
Windows could not fetch the pictures and descriptions it shows for devices from Microsoft. Devices work without them.
- No action is needed. It stops once the machine can reach Microsoft's servers.

@ E:Microsoft-Windows-TPM-WMI:1796, E:Microsoft-Windows-TPM-WMI:1801, E:Microsoft-Windows-TPM-WMI:1795, E:Microsoft-Windows-TPM-WMI:1032 | | Secure Boot's certificates need updating
Microsoft is replacing the Secure Boot certificates that expire in 2026. This event says the update could not be applied yet, often because the firmware needs an update first.
- Install the newest firmware (BIOS) from the computer maker, then install Windows updates again.
- See whether Secure Boot is on.
> PS Confirm-SecureBootUEFI

@ E:LsaSrv:6038, E:Microsoft-Windows-LSA:6038 | benign | The old NTLM sign-in method is still in use
Windows notes that something still signs in with NTLM, an old method Microsoft is phasing out. Nothing fails today.
- No action is needed now. To find what uses NTLM, switch on NTLM auditing in the security policy.

@ E:Microsoft-Windows-Security-Kerberos:4, E:Microsoft-Windows-Security-Kerberos:3, E:Kerberos:4 | | A Kerberos sign-in to a server failed
The ticket this machine presented did not fit the server it reached. The usual causes are two computers with the same name, a stale DNS record, or a service running under the wrong account.
- The message names the server. Check that its name leads to the right address.
> PS Resolve-DnsName 'ServerName'
- Clear this machine's tickets and DNS cache.
> ANY klist purge
> ANY ipconfig /flushdns

@ E:Microsoft-Windows-Dhcp-Client:1001, E:Microsoft-Windows-Dhcp-Client:1002, E:Microsoft-Windows-Dhcp-Client:1003, E:Dhcp:1002 | | The machine got no network address
No DHCP server answered, or the address offered was refused or already in use. The machine has no working address on that network.
- See the adapters and their addresses. An address starting 169.254 means no server answered.
> ANY ipconfig /all
- Ask again.
> ANY ipconfig /renew
- Check the cable or Wi-Fi, and that the DHCP server (usually the router) has addresses left.

@ E:Microsoft-Windows-Immersive-Shell:5973, E:Microsoft-Windows-AppModel-Runtime:37, E:Microsoft-Windows-AppModel-Runtime:69 | benign | A Store app did not start
A built-in or Store app could not be started in the background. It mostly happens during sign-in or updates and corrects itself.
- If an app you use will not open, register the built-in apps again for your account.
> PS Get-AppxPackage | ForEach-Object { Add-AppxPackage -DisableDevelopmentMode -Register "$($_.InstallLocation)\AppXManifest.xml" -ErrorAction SilentlyContinue }

@ E:Microsoft-Windows-Diagnostics-Performance:100, E:Microsoft-Windows-Diagnostics-Performance:200 | | Windows was slow to start or shut down
Windows measured a start-up or shutdown that took much longer than usual, and names what held it up.
- See what Windows blamed.
> PS Get-WinEvent -LogName 'Microsoft-Windows-Diagnostics-Performance/Operational' -MaxEvents 20 -ErrorAction SilentlyContinue | Where-Object { $_.Id -in 101, 102, 103, 106, 109, 201, 202, 203 } | Format-Table TimeCreated, Id, Message -Wrap
- Trim the programs that start with Windows (Task Manager, Startup). The Machine section of this report lists them.

@ E:Microsoft-Windows-TaskScheduler:101, E:Microsoft-Windows-TaskScheduler:103, E:Microsoft-Windows-TaskScheduler:202, E:Microsoft-Windows-TaskScheduler:203 | | A scheduled task failed
Task Scheduler could not start a task, or the task ended with an error. The message names the task.
- See the task's last result (replace the name).
> PS Get-ScheduledTask -TaskName 'TaskName' | Get-ScheduledTaskInfo | Format-List LastRunTime, LastTaskResult, NextRunTime
- A result of 0x1 usually means the task's program reported an error; 0x41301 means it is still running; 0x8007052E means the saved password is wrong.

@ E:Generic | | No description is built in for this event
This report has no specific advice for the event. Its source and ID identify it everywhere, so help is easy to find.
- Read the full message above: it often names the file, service or device involved.
- Search for the source and the ID together, or use the Ask AI buttons.
- See when it happens and what else happens around it (replace the source and ID).
> PS Get-WinEvent -FilterHashtable @{ LogName = 'System', 'Application'; Id = 0 } -MaxEvents 20 -ErrorAction SilentlyContinue | Format-Table TimeCreated, ProviderName, Id, LevelDisplayName -AutoSize
'@

# The Machine section: its groups (one tab each) and, in each, the parts in the order they are
# shown. A part is a group of fields or a table of the catalog.
$ReportGroups = @(
    @{ Id = 'hardware'; Title = 'Hardware'; Tip = 'The machine itself: its maker and firmware, processors, memory, disks, screens and power, and the devices and drivers that did not come with Windows.'
        Sections = @('System', 'Processors', 'Memory', 'MemoryModules', 'Disks', 'Volumes', 'Graphics', 'Monitors', 'Power', 'ProblemDevices', 'Drivers')
    }
    @{ Id = 'windows'; Title = 'Windows'; Tip = 'The installed Windows: its version and settings, where its updates come from, which updates are installed, and the features that are switched on.'
        Sections = @('Windows', 'Updates', 'Hotfixes', 'UpdateHistory', 'Features')
    }
    @{ Id = 'security'; Title = 'Security and users'; Tip = 'The settings that protect this machine, the accounts stored on it and the profiles of the people who have signed in.'
        Sections = @('Security', 'Users', 'Profiles')
    }
    @{ Id = 'network'; Title = 'Network'; Tip = 'How the machine is known on the network, its connections and addresses, and what it shares.'
        Sections = @('Network', 'Adapters', 'Shares', 'Printers')
    }
    @{ Id = 'activity'; Title = 'Activity'; Tip = 'What the machine was doing when the report was made: its load, the biggest processes and the services.'
        Sections = @('Performance', 'Processes', 'Services', 'ServicesStopped', 'ServicesOther')
    }
    @{ Id = 'software'; Title = 'Software'; Tip = 'The installed programs, what starts with Windows and the scheduled tasks that are not part of Windows.'
        Sections = @('Software', 'Startup', 'Tasks')
    }
)

# Which values are shown in colour. One line: the fields or columns it is for ('Group.Key', more
# than one with commas), then rules 'tone=pattern' with ' | ' between them. The first rule whose
# pattern (a regular expression) fits the value gives its tone: good (green), warn (yellow), bad
# (red), info (blue) or mute (grey). The tones free and used draw a percentage as a small bar
# that turns yellow and red as free space runs out, or as something fills up. A value that no
# rule fits stays plain text.
$ReportToneText = @'
Steps.Status | good=^OK$ | warn=^Warning$ | bad=^Failed$ | mute=^Skipped$
System.SecureBoot | good=^On$ | warn=^Off$
System.Tpm | good=, ready$ | mute=^None | warn=.
System.Virtual | info=^Yes | mute=^No$
Windows.Activation | good=^Activated | bad=^Not activated | warn=.
Windows.PendingRestart | good=^No$ | warn=^Yes
Disks.Health | good=^Healthy$ | bad=^Unhealthy$ | warn=.
Disks.Status, Graphics.Status | good=^OK$ | bad=Error|Lost|Fail|No Contact | warn=.
Disks.Predicted, Volumes.Dirty | good=^No$ | bad=^Yes$
Volumes.BitLocker | good=^On$ | warn=^Locked$ | mute=^Off$
Adapters.Status | good=^Up$ | mute=.
Security.Defender | good=^On(, real-time protection on)?$ | warn=^On, but | info=^Passive | bad=.
Security.Tamper | good=^On$ | warn=^Off$
Security.Firewall | bad=\boff\b | good=\bon\b
Security.Uac | good=^On$ | bad=^Off$
Security.RemoteDesktop | warn=without NLA | info=^Allowed | mute=.
Security.BitLocker | good=^On$ | mute=^Off$
Security.Smb1 | good=^Off$ | bad=^On$
Security.Vbs | good=^Running | mute=.
Security.AutoLogon | good=^Off$ | warn=.
Updates.Repaired | info=^Yes$ | mute=^No$
UpdateHistory.Result | good=^Succeeded$ | bad=^Failed | warn=.
Power.Hibernate, Power.FastStartup | info=^On$ | mute=^Off$
Users.Enabled, Profiles.Loaded, Printers.Default, Printers.Shared, ServicesStopped.OnDemand | info=^Yes$ | mute=^No$
ServicesStopped.State | good=^Running$ | mute=.
ServicesOther.State | good=^Running$ | mute=^Stopped$ | warn=.
ServicesOther.Start | info=^Auto | mute=.
Tasks.State | good=^(Ready|Running)$ | mute=^Disabled$ | warn=.
Tasks.Result | good=^0x0$ | info=^0x4130 | warn=.
Printers.Status | good=^(Ready|Printing|Warming up)$ | warn=.
Volumes.FreePercent, DiskChange.FreePercent | free=.
Disks.Wear, Processors.Load, Memory.InUse, Performance.Cpu, Performance.Memory | used=.
'@

# The AI assistants a problem can be put to. The question is added to the address when the
# reader clicks, never before.
$ReportAssistants = @(
    @{ Name = 'Claude'; Url = 'https://claude.ai/new?q='; Home = 'https://claude.ai/new' }
    @{ Name = 'ChatGPT'; Url = 'https://chatgpt.com/?q='; Home = 'https://chatgpt.com/' }
    @{ Name = 'Copilot'; Url = 'https://copilot.microsoft.com/?q='; Home = 'https://copilot.microsoft.com/' }
    @{ Name = 'Perplexity'; Url = 'https://www.perplexity.ai/search?q='; Home = 'https://www.perplexity.ai/' }
    @{ Name = 'Google AI'; Url = 'https://www.google.com/search?udm=50&q='; Home = 'https://www.google.com/' }
)

$ReportShells = @{
    PS  = @('PowerShell', 'Paste into a PowerShell window opened with "Run as administrator". In an SSH session to this computer, type powershell first.')
    CMD = @('CMD', 'Paste into a Command Prompt opened with "Run as administrator", or into an SSH session to this computer (its default shell is CMD).')
    ANY = @('PowerShell or CMD', 'Works in PowerShell, in a Command Prompt and in an SSH session to this computer. Open the window with "Run as administrator".')
}

# The icons, drawn once and used by name: the six of a status, one for each part of the page,
# and the moon and the sun of the light and dark button
$ReportIcons = @'
<svg xmlns="http://www.w3.org/2000/svg" style="position:absolute;width:0;height:0;overflow:hidden" aria-hidden="true">
<symbol id="i-ok" viewBox="0 0 16 16"><circle cx="8" cy="8" r="7"/><path d="M4.6 8.3l2.3 2.3 4.5-4.9" fill="none" stroke="#fff" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/></symbol>
<symbol id="i-warn" viewBox="0 0 16 16"><path d="M8 1.3l7.2 12.9H.8z"/><path d="M8 6.2v3.9" fill="none" stroke="#191919" stroke-width="1.7" stroke-linecap="round"/><circle cx="8" cy="12" r="1" fill="#191919"/></symbol>
<symbol id="i-bad" viewBox="0 0 16 16"><circle cx="8" cy="8" r="7"/><path d="M5.3 5.3l5.4 5.4M10.7 5.3l-5.4 5.4" fill="none" stroke="#fff" stroke-width="1.8" stroke-linecap="round"/></symbol>
<symbol id="i-crit" viewBox="0 0 16 16"><path d="M5.1 1h5.8L15 5.1v5.8L10.9 15H5.1L1 10.9V5.1z"/><path d="M8 4.4v4.4" fill="none" stroke="#fff" stroke-width="1.8" stroke-linecap="round"/><circle cx="8" cy="11.4" r="1.05" fill="#fff"/></symbol>
<symbol id="i-info" viewBox="0 0 16 16"><circle cx="8" cy="8" r="7"/><path d="M8 7.3v4.2" fill="none" stroke="#fff" stroke-width="1.8" stroke-linecap="round"/><circle cx="8" cy="4.7" r="1.05" fill="#fff"/></symbol>
<symbol id="i-skip" viewBox="0 0 16 16"><circle cx="8" cy="8" r="7"/><path d="M4.9 8h6.2" fill="none" stroke="#fff" stroke-width="1.8" stroke-linecap="round"/></symbol>
<symbol id="g-sum" viewBox="0 0 16 16"><path d="M2 13.5V8.5h3v5zM6.5 13.5v-11h3v11zM11 13.5V6h3v7.5z" stroke="none"/></symbol>
<symbol id="g-prob" viewBox="0 0 16 16"><path d="M8 1.9l6.6 11.7H1.4z" fill="none" stroke-width="1.6" stroke-linejoin="round"/><path d="M8 6.4v3.4" fill="none" stroke-width="1.6" stroke-linecap="round"/><circle cx="8" cy="11.7" r=".9" stroke="none"/></symbol>
<symbol id="g-disk" viewBox="0 0 16 16"><circle cx="8" cy="8" r="6.2" fill="none" stroke-width="1.6"/><path d="M8 8V1.8A6.2 6.2 0 0 1 14.2 8z" stroke="none"/></symbol>
<symbol id="g-mach" viewBox="0 0 16 16"><rect x="1.8" y="2.5" width="12.4" height="8.4" rx="1.2" fill="none" stroke-width="1.6"/><path d="M5.3 13.7h5.4M8 11v2.6" fill="none" stroke-width="1.6" stroke-linecap="round"/></symbol>
<symbol id="g-hist" viewBox="0 0 16 16"><path d="M1.5 9.2h2.8l1.9-5.4 3 8.6 1.9-5.2 1 2h2.4" fill="none" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/></symbol>
<symbol id="g-log" viewBox="0 0 16 16"><path d="M3 4h10M3 8h10M3 12h6.5" fill="none" stroke-width="1.6" stroke-linecap="round"/></symbol>
<symbol id="g-moon" viewBox="0 0 16 16"><path d="M14 8.5A6 6 0 1 1 7.5 2a4.7 4.7 0 0 0 6.5 6.5z" fill="none" stroke-width="1.6" stroke-linejoin="round"/></symbol>
<symbol id="g-sun" viewBox="0 0 16 16"><circle cx="8" cy="8" r="3" fill="none" stroke-width="1.6"/><path d="M8 1.2v1.6M8 13.2v1.6M1.2 8h1.6M13.2 8h1.6M3.2 3.2l1.1 1.1M11.7 11.7l1.1 1.1M3.2 12.8l1.1-1.1M11.7 4.3l1.1-1.1" fill="none" stroke-width="1.6" stroke-linecap="round"/></symbol>
</svg>
'@

# No CSS variables and no grid, so that Internet Explorer 11 (still the browser of older servers)
# shows the page. The page is 90% of the window wide at every window size (.wrap), with no
# fixed or maximum width; the timeline grows with it, so its text and lines are drawn
# smaller in a wide window (the min-width rules) to stay the size of the page's text.
# Colours: each part of the page has its own (blue Summary, red
# Problems, aqua Disk use, violet Machine, orange Event history, grey Log), the charts use the
# six series colours f1 to f6 in that order, and green, yellow, orange and red are kept for
# good, warning, error and critical. These are the light colours; the dark ones are
# $ReportStyleDark.
$ReportStyle = @'
*{box-sizing:border-box}
html{-webkit-text-size-adjust:100%}
body{margin:0;background:#eef1f6;color:#191919;font:14px/1.5 "Segoe UI",system-ui,-apple-system,"Helvetica Neue",Arial,sans-serif}
a{color:#1b62b3}
h1,h2,h3,h4{margin:0;font-weight:600}
p{margin:0 0 10px}
.wrap{width:90%;margin:0 auto}
.top{background:#17478c;background:linear-gradient(115deg,#0f2038 0%,#17478c 58%,#257de0 100%);color:#fff;padding:24px 0 22px}
.top h1{font-size:25px}
.top .sub{color:#d5e3f7;margin-top:4px}
.top .row{display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between}
.badge{display:inline-block;border-radius:999px;padding:8px 18px 8px 13px;font-weight:600;font-size:15px;background:#fff;color:#191919;margin-top:6px;box-shadow:0 2px 8px rgba(0,0,0,.25)}
.badge .ico{width:18px;height:18px;margin-right:7px}
.b-crit{background:#fdeaea;color:#8f1d1e}.b-warn{background:#fff3d1;color:#6b4700}.b-ok{background:#e2f6e5;color:#006c10}
.top .rt{display:flex;flex-wrap:wrap;align-items:center}
.top .thm{display:none;margin:6px 0 0 12px;padding:8px 13px;border-radius:10px;border:1px solid #7d9bc7;border-color:rgba(255,255,255,.35);background:#2b5596;background:rgba(255,255,255,.12);color:#fff;font-size:14px;font-weight:600;white-space:nowrap}
.top .thm:hover{border-color:#fff;background:#3766ab;background:rgba(255,255,255,.22)}
.thm .ico{width:15px;height:15px;margin-right:7px;fill:none;stroke:#fff}
.thm .sun,.dark .thm .moon{display:none}
.dark .thm .sun{display:inline}
.bar{position:sticky;top:0;z-index:5;background:#fff;border-bottom:1px solid #dfe3ea;box-shadow:0 1px 4px rgba(20,30,50,.07)}
.bar .wrap{display:flex;flex-wrap:wrap;align-items:center}
.bar a{display:block;padding:11px 14px 7px;color:#191919;text-decoration:none;font-weight:600;border-bottom:4px solid #9aa3b2}
.bar a:hover{background:#f1f4f9}
.bar .n-sum{border-bottom-color:#257de0}.bar .n-prob{border-bottom-color:#dc3c3d}.bar .n-disk{border-bottom-color:#00b894}.bar .n-mach{border-bottom-color:#6a4ce2}.bar .n-hist{border-bottom-color:#f47230}.bar .n-log{border-bottom-color:#7a8494}
.bar .n{display:inline-block;min-width:20px;padding:0 6px;margin-left:6px;border-radius:10px;background:#e6e9ee;font-size:12px;text-align:center}
.bar .n.hot{background:#dc3c3d;color:#fff}
.bar .sp{flex:1 1 auto}
button{font:inherit;font-size:13px;cursor:pointer;border:1px solid #c5cbd6;background:#fff;color:#191919;border-radius:6px;padding:4px 10px;margin-left:6px}
button:hover{border-color:#257de0;background:#f1f6fd}
.card{background:#fff;border:1px solid #dfe3ea;border-top:4px solid #9aa3b2;border-radius:10px;padding:18px 22px 20px;margin:18px 0;scroll-margin-top:54px;box-shadow:0 1px 3px rgba(20,30,50,.05)}
.k-sum{border-top-color:#257de0}.k-prob{border-top-color:#dc3c3d}.k-prob.none{border-top-color:#0aac23}.k-disk{border-top-color:#00b894}.k-mach{border-top-color:#6a4ce2}.k-hist{border-top-color:#f47230}.k-log{border-top-color:#7a8494}
.card>h2{font-size:20px;margin-bottom:4px;display:flex;flex-wrap:wrap;align-items:center}
.card>h2 .tools{margin-left:auto}
.chip{display:inline-block;flex:0 0 auto;width:30px;height:30px;border-radius:8px;margin-right:10px;background:#7a8494;text-align:center}
.chip svg{width:18px;height:18px;margin-top:6px;fill:#fff;stroke:#fff}
.k-sum .chip{background:#257de0}.k-prob .chip{background:#dc3c3d}.k-prob.none .chip{background:#0aac23}.k-disk .chip{background:#00a082}.k-mach .chip{background:#6a4ce2}.k-hist .chip{background:#e8611f}
.lead{color:#5f6672;margin:0 0 14px}
h3{font-size:15px;margin:22px 0 8px;padding-left:10px;border-left:4px solid #9aa3b2}
.k-sum h3{border-left-color:#257de0}.k-disk h3{border-left-color:#00b894}.k-mach h3{border-left-color:#6a4ce2}.k-hist h3{border-left-color:#f47230}
h3[title],h4[title],h3[data-tip],h4[data-tip]{cursor:help}
.tiles{display:flex;flex-wrap:wrap;margin:0 -6px}
.tile{flex:1 1 118px;margin:6px;padding:12px 14px 12px 15px;border:1px solid #dfe3ea;border-left:5px solid #9aa3b2;border-radius:8px;min-width:150px;cursor:help;background:#f8f9fb}
.tile.wide{flex:1.6 1 176px;min-width:210px}
.tile .k{color:#5f6672;font-size:12px;text-transform:uppercase;letter-spacing:.04em}
.tile .v{font-size:22px;font-weight:600;margin-top:2px}
.tile .s{color:#5f6672;font-size:12.5px}
.tile.sm .v{font-size:15.5px;line-height:1.35;margin-top:4px}
.o-ok{border-left-color:#0aac23;background:#f1faf2}.o-warn{border-left-color:#fbb315;background:#fffaeb}.o-bad{border-left-color:#f18a59;background:#fef4ee}.o-crit{border-left-color:#dc3c3d;background:#fdf1f1}
.o-info{border-left-color:#257de0;background:#f1f6fd}.o-aqua{border-left-color:#00b894;background:#effaf7}.o-violet{border-left-color:#6a4ce2;background:#f4f2fd}.o-orange{border-left-color:#f47230;background:#fef4ee}
.ico{width:16px;height:16px;vertical-align:-3px;fill:currentColor;margin-right:5px}
.tile .v .ico{width:19px;height:19px}
.c-ok{color:#0aac23}.c-warn{color:#fbb315}.c-bad{color:#f18a59}.c-crit{color:#dc3c3d}.c-info{color:#257de0}.c-skip{color:#9aa3b2}
.st{color:#191919;white-space:nowrap}
.grid{display:flex;flex-wrap:wrap;margin:10px -8px 4px}
.pan{flex:1 1 330px;min-width:270px;margin:8px;padding:14px 16px 12px;border:1px solid #dfe3ea;border-radius:10px;background:#fff}
.pan.w2{flex:2.2 1 560px}
.pan.w3{flex:1 1 100%}
.pan>h4{font-size:14px;margin:0 0 2px;display:block}
.pan .cap{color:#5f6672;font-size:12.5px;margin:0 0 10px}
.bl{margin:0}
.br{display:flex;flex-wrap:wrap;align-items:baseline;margin:0 -6px;padding:4px 6px 5px;border-radius:5px}
.br:hover{background:#f1f4f9}
.bn{flex:1 1 50%;min-width:0;padding-right:10px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.bt{order:3;flex:0 0 100%;height:10px;display:flex;margin-top:3px}
.bt.m{border-radius:5px;overflow:hidden;background:#d9e7fa}
.bt.m.low{background:#fdebbd}.bt.m.full{background:#f8d3d3}
.bf{display:block;flex:0 0 auto;height:100%;min-width:2px;background:#257de0}
.bf+.bf{margin-left:2px}
.bf:last-child{border-radius:0 4px 4px 0}
.bt.m .bf{border-radius:0}
.bt.m.low .bf{background:#e89f00}.bt.m.full .bf{background:#dc3c3d}
.bv{flex:0 0 auto;margin-left:auto;white-space:nowrap;font-weight:600;font-variant-numeric:tabular-nums}
.f1,.s1{background:#257de0;fill:#257de0}.f2,.s2{background:#f47230;fill:#f47230}.f3,.s3{background:#00b894;fill:#00b894}.f4,.s4{background:#f2a600;fill:#f2a600}.f5,.s5{background:#ee7fac;fill:#ee7fac}.f6,.s6{background:#008a17;fill:#008a17}
.fo,.so{background:#8f96a3;fill:#8f96a3}.fn,.sn{background:#d3d8e0;fill:#d3d8e0}
.fe1,.e1{background:#dc3c3d;fill:#dc3c3d}.fe2,.e2{background:#f18a59;fill:#f18a59}.fe3,.e3{background:#fbb315;fill:#fbb315}.fe4,.e4{background:#257de0;fill:#257de0}
.sq{display:inline-block;width:10px;height:10px;border-radius:2px;margin-right:6px;vertical-align:-1px}
.key{color:#5f6672;font-size:12.5px;margin:8px 0 2px}
.key span{margin-right:16px;white-space:nowrap}
.ck{display:flex;align-items:center;padding:4px 0;border-bottom:1px solid #edf0f4;cursor:help}
.ck:last-child{border-bottom:0}
.cks{display:flex;flex-wrap:wrap;margin:0 -12px}
.cks .ck{flex:0 0 auto;width:calc(33.333% - 24px);margin:0 12px}
.cks .ck:last-child{border-bottom:1px solid #edf0f4}
.ck .cn{flex:0 0 46%;color:#5f6672;padding-right:10px}
.pill{display:inline-block;padding:1px 10px 1px 8px;border-radius:10px;font-size:12.5px;font-weight:600;background:#e9ecf1;color:#454c59}
.pill:before{content:"";display:inline-block;width:7px;height:7px;border-radius:50%;margin-right:6px;background:#8f96a3;vertical-align:1px}
.p-good{background:#e2f6e5;color:#006c10}.p-good:before{background:#0aac23}
.p-warn{background:#fff3d1;color:#6b4700}.p-warn:before{background:#e89f00}
.p-bad{background:#fde6e6;color:#a01c1d}.p-bad:before{background:#dc3c3d}
.p-ser{background:#fdeadf;color:#96390f}.p-ser:before{background:#f18a59}
.p-info{background:#e3effd;color:#0f4a96}.p-info:before{background:#257de0}
.p-mute{background:#e9ecf1;color:#5f6672}
.scroll{overflow-x:auto}
table.t{border-collapse:collapse;width:100%;font-size:13.5px}
.t th{text-align:left;font-weight:600;color:#3d4450;background:#eef1f6;border-bottom:2px solid #d3d8e0;padding:7px 12px 7px 10px;white-space:nowrap;cursor:help}
.t td{border-bottom:1px solid #e9edf2;padding:6px 12px 6px 10px;vertical-align:top;word-break:break-word}
.t tr.alt td{background:#f7f9fb}
.t tbody tr:hover td{background:#eaf2fd}
.t .num{text-align:right;white-space:nowrap;font-variant-numeric:tabular-nums}
.k-sum .t th{background:#e6f0fc;border-bottom-color:#b5d0f3}.k-disk .t th{background:#e0f5f0;border-bottom-color:#a3ddcf}.k-mach .t th{background:#eeebfc;border-bottom-color:#cbc1f4}.k-hist .t th{background:#fdeee6;border-bottom-color:#f5c7ad}
.t th.srt{cursor:pointer}
.t th.srt:after{content:"\2195";color:#a0a8b5;margin-left:5px;font-weight:400}
.t th.up:after{content:"\25B2";color:#257de0;font-size:10px}
.t th.dn:after{content:"\25BC";color:#257de0;font-size:10px}
.t tr.grp td{background:#eef1f6;font-weight:600;cursor:pointer;border-bottom:1px solid #d3d8e0}
.t tr.grp:hover td{background:#e4e9f1}
.grp .tw{display:inline-block;width:16px;color:#7a8494}
.grp .n{display:inline-block;min-width:22px;padding:0 7px;margin-left:8px;border-radius:10px;background:#fff;border:1px solid #d3d8e0;font-size:12px;text-align:center}
.grp .gb{display:inline-block;width:120px;height:8px;border-radius:4px;background:#d9e7fa;vertical-align:middle;margin-left:10px;text-align:left}
.grp .gb span{display:block;height:8px;border-radius:4px;background:#257de0;min-width:2px}
.grp .gs{font-weight:400;color:#5f6672;margin-left:12px}
.tb{display:flex;flex-wrap:wrap;align-items:center;margin:8px 0 6px}
.tb label{color:#5f6672;font-size:13px;margin:0 6px 0 14px}
.tb .cnt{color:#5f6672;font-size:12.5px;margin-left:12px}
.flt,.sel{font:inherit;font-size:13px;padding:5px 9px;border:1px solid #c5cbd6;border-radius:6px;background:#fff;color:#191919;max-width:100%}
.flt{width:250px}
dl.f{display:flex;flex-wrap:wrap;margin:0 -8px}
dl.f>div{flex:0 0 auto;width:33.333%;box-sizing:border-box;padding:6px 8px;border-bottom:1px solid #edf0f4;display:flex;cursor:help}
dl.f dt{flex:0 0 40%;color:#5f6672;padding-right:10px}
dl.f dd{margin:0;flex:1 1 60%;min-width:0;word-break:break-word;font-weight:500}
.nd details,.nd summary{display:block}
.nd details:not([open])>:not(summary){display:none}
.nd summary:before{content:"\25B8";display:inline-block;width:15px;color:#9aa3b2}
.nd details[open]>summary:before{content:"\25BE"}
details.d{border-top:1px solid #e3e7ee;padding:8px 0}
details.d>summary{cursor:pointer;font-weight:600;padding:4px 0}
details.d>summary .n{color:#5f6672;font-weight:400;margin-left:6px}
.tabs{display:flex;flex-wrap:wrap;margin:8px 0 6px;border-bottom:2px solid #dcd6f7}
.tabs a{padding:8px 15px;margin:0 3px -2px 0;border:1px solid transparent;border-bottom:2px solid transparent;border-radius:8px 8px 0 0;text-decoration:none;color:#3d4450;font-weight:600;cursor:pointer}
.tabs a:hover{background:#f4f2fd}
.tabs a.on{background:#eeebfc;border-color:#cbc1f4;border-bottom-color:#6a4ce2;color:#191919}
.tabp>.gh{font-size:17px;border:0;padding:0;margin:18px 0 2px;color:#4a2fb8}
.none{color:#5f6672}
.allgood{font-size:15px;font-weight:600}
.allgood .ico{width:20px;height:20px;vertical-align:-4px}
.pc{border:1px solid #dfe3ea;border-left:6px solid #9aa3b2;border-radius:8px;padding:13px 16px;margin:12px 0;background:#f8f9fb}
.pc.v-crit{border-left-color:#dc3c3d;background:#fdf3f3}.pc.v-bad{border-left-color:#f18a59;background:#fef6f1}.pc.v-warn{border-left-color:#fbb315;background:#fffaec}.pc.v-info{border-left-color:#257de0;background:#f3f8fe}
.pc>summary{cursor:pointer;font-size:16px;font-weight:600}
.pc>summary .where{display:block;font-weight:400;margin:3px 0 0 17px}
.pc[open]>summary{margin-bottom:6px}
.where{color:#5f6672;font-size:12.5px}
.where .pill{margin-right:8px}
.pc h4,.body h4{font-size:12px;text-transform:uppercase;letter-spacing:.04em;color:#5f6672;margin:12px 0 4px;display:inline-block}
.pc h4:after,.body h4:after{content:"";display:block}
.msg{display:block;white-space:pre-wrap;word-break:break-word;background:#fff;border:1px solid #e3e7ee;border-radius:6px;padding:8px 10px;font:12.5px/1.45 Consolas,"Cascadia Mono",Menlo,monospace;margin:0;max-height:260px;overflow:auto}
.means{margin:0}
.todo{margin:0;padding-left:20px}
.todo li{margin:6px 0}
.cmd{display:flex;align-items:stretch;margin:6px 0;border:1px solid #d3d8e0;border-radius:6px;overflow:hidden;background:#fff}
.cmd .sh{flex:0 0 auto;padding:6px 9px;font-size:11.5px;font-weight:600;background:#e3effd;color:#0f4a96;cursor:help;white-space:nowrap}
.cmd code{flex:1 1 auto;min-width:0;padding:6px 10px;font:12.5px/1.45 Consolas,"Cascadia Mono",Menlo,monospace;white-space:pre-wrap;word-break:break-word;overflow-wrap:anywhere}
.cmd .copy{flex:0 0 auto;border:0;border-left:1px solid #d3d8e0;border-radius:0;margin:0;background:#f7f9fb}
.ai{margin-top:12px;padding-top:10px;border-top:1px dashed #d3d8e0}
.ail{font-weight:600;margin-right:8px;cursor:help}
.ai a{display:inline-block;margin:3px 6px 3px 0;padding:3px 11px;border:1px solid #c5cbd6;border-radius:999px;text-decoration:none;color:#191919;font-size:13px;background:#fff}
.ai a:hover{border-color:#257de0;background:#f1f6fd}
.ai a.web{border-style:dashed}
.prompt{display:none;white-space:pre-wrap;word-break:break-word;background:#fff;border:1px solid #e3e7ee;border-radius:6px;padding:8px 10px;margin:8px 0 0;font:12.5px/1.45 Consolas,"Cascadia Mono",Menlo,monospace}
.hint{color:#5f6672;font-size:12.5px;margin:10px 0 0}
.vol{border-top:1px solid #e3e7ee;padding:16px 0 6px}
.vol.first{border-top:0;padding-top:4px}
.vol>h3{margin:0 0 8px;font-size:16px}
.meter{height:12px;border-radius:6px;background:#d9e7fa;overflow:hidden;max-width:560px}
.meter span{display:block;height:100%;background:#257de0}
.meter.low{background:#fdebbd}.meter.low span{background:#e89f00}
.meter.full{background:#f8d3d3}.meter.full span{background:#dc3c3d}
.mt{color:#5f6672;margin:6px 0 0}
.mt b{color:#191919}
.big{font-size:26px;font-weight:600;line-height:1.2}
.big small{font-size:13px;font-weight:400;color:#5f6672;margin-left:6px}
.pie{display:flex;flex-wrap:wrap;align-items:flex-start;margin-top:14px}
.ring{flex:0 0 230px;margin:0 28px 10px 0}
.ring.sm{flex:0 0 150px;margin:0 18px 6px 0}
.leg{flex:1 1 200px;min-width:0}
.sl{stroke:#fff;stroke-width:2}
.sw{width:11px;height:11px;margin-right:7px;vertical-align:-1px}
.ct{font-size:12.5px;fill:#5f6672}.cv{font-size:19px;font-weight:600;fill:#191919}
.barc{display:inline-block;width:110px;height:8px;border-radius:4px;background:#d9e7fa;vertical-align:middle;margin-left:10px;text-align:left}
.barc span{display:block;height:8px;border-radius:4px;background:#257de0;min-width:2px}
.k-disk .barc{background:#cdeee6}.k-disk .barc span{background:#00a082}
.barc.low{background:#fdebbd}.barc.low span{background:#e89f00}.barc.full{background:#f8d3d3}.barc.full span{background:#dc3c3d}
.a1{fill:#dc3c3d;fill-opacity:.32}.a2{fill:#f18a59;fill-opacity:.32}.a3{fill:#fbb315;fill-opacity:.32}
.ln{fill:none;stroke-width:2;stroke-linejoin:round;stroke-linecap:round}
.n1{stroke:#dc3c3d}.n2{stroke:#f18a59}.n3{stroke:#fbb315}
.gr{stroke:#e7e9ee;stroke-width:1}.bs{stroke:#c2c7d0;stroke-width:1}.ax{font-size:11px;fill:#5f6672}
.hit{fill:#17478c;fill-opacity:0}.hit:hover{fill-opacity:.08}
.svgw{position:relative;height:0;overflow:hidden}
.svgw>svg{position:absolute;left:0;top:0;width:100%;height:100%}
.tl,.col{display:block}
.colw{max-width:560px}
.chips{margin:12px 0 6px;display:flex;flex-wrap:wrap;align-items:center}
.chips label{margin-right:14px;white-space:nowrap}
.chips .gap{margin-left:14px;color:#5f6672;font-size:13px}
.evh,.ev>summary{display:flex;align-items:baseline}
.evh{font-weight:600;color:#3d4450;font-size:13px;background:#fdeee6;border-bottom:2px solid #f5c7ad;padding:7px 0 7px 4px}
.evh span{cursor:help}
.ev{border-bottom:1px solid #e9edf2;border-left:4px solid #9aa3b2}
.ev.l1{border-left-color:#dc3c3d}.ev.l2{border-left-color:#f18a59}.ev.l3{border-left-color:#fbb315}
.ev>summary{cursor:pointer;padding:7px 0;list-style:none}
.ev>summary::-webkit-details-marker{display:none}
.ev>summary:hover{background:#fef6f1}
.ev>summary .x1:before{content:"\25B8";display:inline-block;width:15px;color:#9aa3b2}
.ev[open]>summary .x1:before{content:"\25BE"}
.nd .ev>summary:before{content:none}
.evh .x1{padding-left:15px}
.ev[open]>summary{font-weight:600;background:#fef6f1}
.x1{flex:0 0 116px}.x2{flex:0 0 132px}.x3{flex:0 0 62px;text-align:right;padding-right:16px}.x4{flex:0 0 250px;word-wrap:break-word;word-break:break-word;padding-right:12px}.x5{flex:0 0 60px}.x6{flex:1 1 0%;min-width:0;word-wrap:break-word;word-break:break-word}
.ev .body{padding:2px 8px 16px 116px}
pre.log{margin:6px 0 0;padding:10px 12px;background:#14181f;color:#c8ccd4;border-radius:8px;font:12.5px/1.5 Consolas,"Cascadia Mono",Menlo,monospace;white-space:pre-wrap;word-break:break-word;max-height:520px;overflow:auto}
.l-warn{color:#f2c94c}.l-bad{color:#ff6b68}.l-good{color:#6ccb5f}.l-head{color:#4fc1ff}.l-dim{color:#8b93a1}.l-strong{color:#fff;font-weight:600}.l-what{color:#4fc1ff}
.l-box{display:block;border-left:3px solid #8b93a1;padding-left:10px;margin:5px 0}
.l-box.l-warn{border-left-color:#f2c94c}.l-box.l-bad{border-left-color:#ff6b68}.l-box.l-good{border-left-color:#6ccb5f}
.notes{color:#5f6672;font-size:13px}
.foot{color:#5f6672;font-size:12.5px;padding:6px 0 50px}
#tip{position:fixed;z-index:50;display:none;max-width:340px;background:#14181f;color:#fff;padding:8px 10px;border-radius:6px;font-size:12.5px;line-height:1.4;box-shadow:0 4px 14px rgba(0,0,0,.3);pointer-events:none;white-space:pre-line}
@media (max-width:1100px){.evh,.ev>summary{flex-wrap:wrap}.x6{flex:1 0 90%;padding:3px 8px 0 15px}.ev .body{padding-left:15px}}
@media (max-width:1040px){dl.f>div{width:50%}.cks .ck{width:calc(50% - 24px)}}
@media (max-width:760px){.x4{flex:1 1 130px}.x2{flex-basis:96px}dl.f>div{width:100%}dl.f dt{flex-basis:46%}.cks .ck{width:calc(100% - 24px)}}
@media (max-width:620px){.x4{flex:1 0 60%;padding-left:15px}}
@media (min-width:1500px){.tl .ax{font-size:9px}.tl .ln{stroke-width:1.6}}
@media (min-width:1900px){.tl .ax{font-size:7.5px}.tl .ln{stroke-width:1.3}.tl .gr,.tl .bs{stroke-width:.7}dl.f>div{width:25%}.cks .ck{width:calc(25% - 24px)}}
@media (min-width:2400px){.tl .ax{font-size:6px}.tl .ln{stroke-width:1}.tl .gr,.tl .bs{stroke-width:.5}}
@media (min-width:3100px){.tl .ax{font-size:4.6px}.tl .ln{stroke-width:.8}.tl .gr,.tl .bs{stroke-width:.4}}
@media print{
*{-webkit-print-color-adjust:exact;color-adjust:exact;print-color-adjust:exact}
.bar,button,.flt,.sel,.tb,.ai,.chips,.tabs,#tip{display:none!important}
.wrap{width:auto}
body{background:#fff}
.top{padding:18px 16px 16px}
.card{border:0;border-top:3px solid #9aa3b2;border-radius:0;box-shadow:none;padding:10px 0 0;margin:0 0 22px}
.tabp{display:block!important}
.pan{break-inside:avoid}
pre.log,.msg{max-height:none;overflow:visible}
}
'@

# The dark colours: a second style sheet. It is in the page with the media "not all" and the
# Dark mode button at the top right sets that to "screen", so a report opens light and always
# prints light. A rule here weighs what the light rule it replaces weighs, and comes after it.
$ReportStyleDark = @'
html{color-scheme:dark}
body{background:#0e1014;color:#efefef}
a{color:#6fb1f5}
.bar,.card,.pan,button,.flt,.sel,.cmd,.cmd .copy,.msg,.prompt,.ai a{background:#191919;color:#efefef}
.bar,.card,.pan,.tile,.pc,details.d,.vol,.ai,.ck,.cks .ck:last-child,.msg,.prompt,.cmd{border-color:#2e323a}
.card{border-top-color:#7a8494}
.k-sum{border-top-color:#338ced}.k-prob{border-top-color:#dc3c3d}.k-prob.none{border-top-color:#0aac23}.k-disk{border-top-color:#00a888}.k-mach{border-top-color:#9887ef}.k-hist{border-top-color:#e76624}.k-log{border-top-color:#7a8494}
.bar a,.st,.mt b,.tabs a.on{color:#efefef}
.bar a:hover,.br:hover,button:hover,.ai a:hover{background:#22262d}
.bar .n{background:#333842}
button,.flt,.sel,.ai a{border-color:#4a505c}
.lead,.tile .k,.tile .s,dl.f dt,.where,.pc h4,.body h4,.mt,details.d>summary .n,.foot,.notes,.hint,.none,.key,.pan .cap,.ck .cn,.tb label,.tb .cnt,.grp .gs,.big small,.chips .gap{color:#9ca3af}
.tile{background:#1d2026}
.o-ok{background:#132418}.o-warn{background:#2b230c}.o-bad{background:#2e1d12}.o-crit{background:#2e1516}.o-info{background:#131f30}.o-aqua{background:#0f2622}.o-violet{background:#1c1830}.o-orange{background:#2e1d12}
.t th{color:#c8ced8;background:#22262d;border-bottom-color:#3a404b}
.t td,dl.f>div,.ev{border-bottom-color:#272b32}
.t tr.alt td{background:#1d2026}
.t tbody tr:hover td{background:#1c2a3e}
.k-sum .t th{background:#15263d;border-bottom-color:#274a7a}.k-disk .t th{background:#10302a;border-bottom-color:#1d5a4d}.k-mach .t th{background:#221d3d;border-bottom-color:#3d3470}.k-hist .t th{background:#3a2416;border-bottom-color:#6b3d1e}
.t tr.grp td{background:#22262d;border-bottom-color:#3a404b}
.t tr.grp:hover td{background:#2a2f38}
.grp .n{background:#191919;border-color:#3a404b}
.pill{background:#2a2e35;color:#b9c0cc}
.p-mute{background:#2a2e35;color:#9ca3af}
.p-good{background:#12351a;color:#7fdc8a}.p-warn{background:#3d2f08;color:#f6cf6a}.p-bad{background:#431a1b;color:#ff9d9d}.p-ser{background:#45230f;color:#ffb68f}.p-info{background:#132c4c;color:#8cc0f8}
.b-crit{background:#fdeaea;color:#8f1d1e}.b-warn{background:#fff3d1;color:#6b4700}.b-ok{background:#e2f6e5;color:#006c10}
.pc{background:#1d2026}
.pc.v-crit{background:#2a1617}.pc.v-bad{background:#2b1d14}.pc.v-warn{background:#2a230e}.pc.v-info{background:#141f2e}
.cmd .sh{background:#132c4c;color:#8cc0f8}
.cmd .copy{border-left-color:#2e323a;background:#22262d}
.tabs{border-bottom-color:#3d3470}
.tabs a{color:#c8ced8}
.tabs a:hover{background:#1c1830}
.tabs a.on{background:#221d3d;border-color:#3d3470;border-bottom-color:#9887ef}
.tabp>.gh{color:#b3a6f5}
.meter,.barc,.bt.m,.grp .gb{background:#1c3558}
.meter.low,.bt.m.low{background:#3d2f08}.meter.full,.bt.m.full{background:#431a1b}
.k-disk .barc{background:#10302a}.k-disk .barc span{background:#00a888}
.barc.low{background:#3d2f08}.barc.low span{background:#fbb315}.barc.full{background:#431a1b}.barc.full span{background:#dc3c3d}
.sl{stroke:#191919}
.bf,.barc span,.meter span,.grp .gb span{background:#338ced}
.f1,.s1,.fe4,.e4{background:#338ced;fill:#338ced}.f2,.s2{background:#e76624;fill:#e76624}.f3,.s3{background:#00a888;fill:#00a888}.f4,.s4{background:#d28e05;fill:#d28e05}.f5,.s5{background:#e24d8b;fill:#e24d8b}.f6,.s6{background:#0aac23;fill:#0aac23}
.fo,.so{background:#7d8492;fill:#7d8492}.fn,.sn{background:#3f444e;fill:#3f444e}
.fe1,.e1{background:#dc3c3d;fill:#dc3c3d}.fe2,.e2{background:#f18a59;fill:#f18a59}.fe3,.e3{background:#fbb315;fill:#fbb315}
.bt.m.low .bf,.meter.low span{background:#fbb315}.bt.m.full .bf,.meter.full span{background:#dc3c3d}
.cv{fill:#efefef}.ct,.ax{fill:#9ca3af}.gr{stroke:#2e323a}.bs{stroke:#474d58}
.c-info{color:#338ced}
.hit{fill:#fff}
.evh{color:#c8ced8;background:#3a2416;border-bottom-color:#6b3d1e}
.ev>summary:hover,.ev[open]>summary{background:#2b1d14}
.chip{background:#7a8494}
.k-sum .chip{background:#257de0}.k-mach .chip{background:#6a4ce2}
'@

# ES5 only. Without scripts the page still reads: the browser's own tooltips, the commands as
# text, every table and chart, and every section open or openable. Scripts add the tooltips,
# the Copy and Ask AI buttons, the tabs of the Machine section and, for every table, sorting
# by a column, grouping by a column and the filter box, and the Dark mode button.
$ReportScriptText = @'
(function () {
  var d = document;
  var cfg = window.WM || { sys: 'Windows', scrub: [], dec: '.' };
  function each(l, f) { for (var i = 0; i < l.length; i++) { f(l[i], i); } }
  function has(e, c) { return !!e && e.nodeType === 1 && (' ' + (e.getAttribute('class') || '') + ' ').indexOf(' ' + c + ' ') > -1; }
  function up(e, c) { while (e && e.nodeType === 1) { if (has(e, c)) { return e; } e = e.parentNode; } return null; }
  function tag(e, n) { while (e && e.nodeType === 1) { if (e.tagName === n) { return e; } e = e.parentNode; } return null; }
  function txt(e) { return e ? (e.textContent || '').replace(/^\s+|\s+$/g, '') : ''; }
  function mk(name, cls, text) { var e = d.createElement(name); if (cls) { e.className = cls; } if (text) { e.appendChild(d.createTextNode(text)); } return e; }
  // Internet Explorer has no <details>: there the class "nd" on the page and the "open"
  // attribute do its work, and a click on a heading opens and closes its part
  var nd = !('open' in d.createElement('details'));
  if (nd) { d.documentElement.className += ' nd'; }
  function setOpen(x, on) {
    if (!nd) { x.open = on; }
    else if (on) { x.setAttribute('open', 'open'); }
    else { x.removeAttribute('open'); }
  }

  // Light and dark. A report opens light. The button at the top right switches the second
  // style sheet (the dark colours) on and off, and the browser keeps the choice under the
  // name David's other reports use. The line in the page's head has already applied a kept
  // choice, so a dark page does not flash white first. Where a browser keeps nothing for a
  // file (Internet Explorer), the button still works until the page is closed.
  var thm = d.getElementById('theme'), sheet = d.getElementById('wm-dark');
  function theme(on) {
    var h = d.documentElement;
    h.className = (' ' + h.className + ' ').replace(' dark ', ' ').replace(/^\s+|\s+$/g, '') + (on ? ' dark' : '');
    sheet.media = on ? 'screen' : 'not all';
    thm.setAttribute('aria-pressed', on ? 'true' : 'false');
    thm.getElementsByTagName('span')[0].firstChild.nodeValue = on ? 'Light mode' : 'Dark mode';
  }
  if (thm && sheet) {
    theme(has(d.documentElement, 'dark'));
    thm.style.display = 'inline-block';
    thm.onclick = function () {
      var on = !has(d.documentElement, 'dark');
      theme(on);
      try { window.localStorage.setItem('hit-report-theme', on ? 'dark' : 'light'); } catch (x) { }
    };
  }

  each(d.querySelectorAll('[title]'), function (e) { e.setAttribute('data-tip', e.getAttribute('title')); e.removeAttribute('title'); });
  each(d.querySelectorAll('svg title'), function (t) { var p = t.parentNode; if (p && p.setAttribute) { p.setAttribute('data-tip', t.textContent); p.removeChild(t); } });

  var tip = d.createElement('div');
  tip.id = 'tip';
  d.body.appendChild(tip);
  function tipFor(e) {
    while (e && e.nodeType === 1) {
      var t = e.getAttribute('data-tip');
      if (t) { return t; }
      if (e.tagName === 'TD') {
        if (has(e.parentNode, 'grp')) { return 'A group of rows. Click to fold or unfold it.'; }
        var table = e.parentNode.parentNode.parentNode;
        if (has(table, 't')) {
          var h = table.querySelectorAll('thead th')[e.cellIndex];
          if (h && h.getAttribute('data-tip')) { return h.getAttribute('data-tip'); }
        }
      }
      e = e.parentNode;
    }
    return '';
  }
  function place(ev) {
    var x = ev.clientX + 14, y = ev.clientY + 18, w = tip.offsetWidth, h = tip.offsetHeight;
    var W = d.documentElement.clientWidth, H = d.documentElement.clientHeight;
    if (x + w > W - 8) { x = Math.max(8, W - w - 8); }
    if (y + h > H - 8) { y = Math.max(8, ev.clientY - h - 12); }
    tip.style.left = x + 'px';
    tip.style.top = y + 'px';
  }
  d.addEventListener('mouseover', function (ev) {
    var t = tipFor(ev.target);
    if (t) { tip.textContent = t; tip.style.display = 'block'; place(ev); } else { tip.style.display = 'none'; }
  });
  d.addEventListener('mousemove', function (ev) { if (tip.style.display === 'block') { place(ev); } });
  d.addEventListener('mouseout', function (ev) { if (!ev.relatedTarget) { tip.style.display = 'none'; } });
  d.addEventListener('scroll', function () { tip.style.display = 'none'; }, true);

  function esc(s) { return s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'); }
  function scrub(s) {
    // Whole names only: a user called "dan" must not change the word "standard"
    each(cfg.scrub, function (p) {
      if (p[0] && p[0].length > 2) { s = s.replace(new RegExp('(^|[^A-Za-z0-9])' + esc(p[0]) + '(?![A-Za-z0-9])', 'gi'), '$1' + p[1]); }
    });
    s = s.replace(/S-1-5-21-\d+-\d+-\d+(-\d+)?/g, 'S-1-5-21-x');
    s = s.replace(/\b\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}\b/g, 'x.x.x.x');
    s = s.replace(/([A-Za-z]:\\Users\\)[^\\\s"']+/g, '$1user');
    return s;
  }
  function question(c) {
    var parts = [];
    each(c.querySelectorAll('.msg'), function (m) { parts.push(m.textContent); });
    var det = parts.join('\n');
    if (det.length > 1800) { det = det.slice(0, 1800) + ' ...'; }
    var q = 'I look after a computer running ' + cfg.sys + '.\nThis problem was reported: ' + (c.getAttribute('data-title') || '') + '\n';
    if (det) { q += 'Details:\n' + det + '\n'; }
    q += 'Explain in plain English what it means, list the likely causes with the most likely first, and give the steps to fix it with the exact PowerShell or CMD commands. Say which steps are safe to try first and which could lose data.';
    return scrub(q);
  }
  function copyText(s, b) {
    function done() { var o = b.textContent; b.textContent = 'Copied'; setTimeout(function () { b.textContent = o; }, 1400); }
    function old() {
      var a = d.createElement('textarea');
      a.value = s;
      a.style.position = 'fixed';
      a.style.top = '-300px';
      d.body.appendChild(a);
      a.focus();
      a.select();
      try { if (d.execCommand('copy')) { done(); } } catch (e) { }
      d.body.removeChild(a);
    }
    if (navigator.clipboard && navigator.clipboard.writeText) { navigator.clipboard.writeText(s).then(done, old); } else { old(); }
  }

  // --- Tables: sort by a column, group by a column, show only the rows that hold a text
  var UNIT = { KB: 1024, MB: 1048576, GB: 1073741824, TB: 1099511627776 };
  function num(s) {
    // "1,234.5 GB" is a number of bytes, "12%" is 12, "0x1F" is 31; null for anything else
    if (!s) { return null; }
    if (/^0x[0-9a-f]+$/i.test(s)) { return parseInt(s, 16); }
    var m = /^([+-]?[\d.,\u00a0\u202f ']*\d)\s*([A-Za-z%]*)/.exec(s);
    if (!m) { return null; }
    var n = m[1].replace(/[\u00a0\u202f ']/g, '');
    if (cfg.dec === ',') { n = n.replace(/\./g, '').replace(',', '.'); } else { n = n.replace(/,/g, ''); }
    var v = parseFloat(n);
    if (isNaN(v)) { return null; }
    return UNIT[m[2]] ? v * UNIT[m[2]] : v;
  }
  function size(b) {
    var u = 'KB', v = b / 1024, f = 0;
    if (b >= UNIT.TB) { u = 'TB'; v = b / UNIT.TB; f = 2; }
    else if (b >= UNIT.GB) { u = 'GB'; v = b / UNIT.GB; f = 2; }
    else if (b >= UNIT.MB) { u = 'MB'; v = b / UNIT.MB; f = 1; }
    var s = v.toFixed(f);
    return (cfg.dec === ',' ? s.replace('.', ',') : s) + ' ' + u;
  }
  function natural(a, b) {
    // Text with numbers in it, the way a person sorts it: "Program 2" before "Program 10"
    var x = String(a).toLowerCase().match(/\d+|\D+/g) || [], y = String(b).toLowerCase().match(/\d+|\D+/g) || [];
    for (var i = 0; i < x.length && i < y.length; i++) {
      if (x[i] !== y[i]) {
        var p = parseInt(x[i], 10), q = parseInt(y[i], 10);
        if (!isNaN(p) && !isNaN(q)) { if (p !== q) { return p - q; } }
        else { return x[i] < y[i] ? -1 : 1; }
      }
    }
    return x.length - y.length;
  }
  var tables = {};
  function draw(st) {
    var rows = st.rows.slice(0), c = st.sort, g = st.group, q = st.q, body = st.body, shown = 0, hidden = [];
    function val(r, i) { return txt(r.cells[i]); }
    rows.sort(function (a, b) {
      var r = 0;
      if (c > -1) {
        if (st.numc[c]) {
          var p = num(val(a, c)), s = num(val(b, c));
          r = (p === null ? -1e300 : p) - (s === null ? -1e300 : s);
        }
        else { r = natural(val(a, c), val(b, c)); }
        r *= st.dir;
      }
      return r || a._i - b._i;
    });
    each(body.querySelectorAll('tr.grp'), function (x) { body.removeChild(x); });
    var frag = d.createDocumentFragment();
    function fits(r) { return !q || r.textContent.toLowerCase().indexOf(q) > -1; }
    if (g < 0) {
      each(rows, function (r) {
        var ok = fits(r);
        r.style.display = ok ? '' : 'none';
        if (ok) { r.className = (shown % 2) ? 'alt' : ''; shown++; }
        frag.appendChild(r);
      });
    }
    else {
      var keys = [], map = {};
      each(rows, function (r) {
        if (!fits(r)) { hidden.push(r); return; }
        var k = val(r, g) || '(empty)';
        if (!map['$' + k]) { map['$' + k] = []; keys.push(k); }
        map['$' + k].push(r);
        shown++;
      });
      keys.sort(function (a, b) { return map['$' + b].length - map['$' + a].length || natural(a, b); });
      var most = keys.length ? map['$' + keys[0]].length : 1;
      each(keys, function (k) {
        var list = map['$' + k], shut = !!st.shut['$' + k];
        var tr = mk('tr', 'grp'), td = mk('td');
        tr.setAttribute('data-g', k);
        td.colSpan = st.numc.length;
        td.appendChild(mk('span', 'tw', shut ? '\u25B8' : '\u25BE'));
        td.appendChild(d.createTextNode(k));
        td.appendChild(mk('span', 'n', String(list.length)));
        var gb = mk('span', 'gb'), fill = mk('span');
        fill.style.width = Math.max(2, Math.round(100 * list.length / most)) + '%';
        gb.appendChild(fill);
        td.appendChild(gb);
        var sums = [];
        each(st.bytes, function (yes, i) {
          if (!yes) { return; }
          var s = 0, any = false, v;
          each(list, function (r) { v = num(val(r, i)); if (v !== null && !isNaN(v)) { s += v; any = true; } });
          if (any) { sums.push(st.names[i] + ': ' + size(s)); }
        });
        if (sums.length) { td.appendChild(mk('span', 'gs', sums.join(', '))); }
        tr.appendChild(td);
        frag.appendChild(tr);
        each(list, function (r, n) { r.style.display = shut ? 'none' : ''; r.className = (n % 2) ? 'alt' : ''; frag.appendChild(r); });
      });
      each(hidden, function (r) { r.style.display = 'none'; frag.appendChild(r); });
    }
    body.appendChild(frag);
    each(st.heads, function (h, i) {
      var cls = (h.className || '').replace(/ ?\b(up|dn)\b/g, '');
      if (i === c) { cls += st.dir > 0 ? ' up' : ' dn'; }
      h.className = cls;
    });
    if (st.cnt) { st.cnt.textContent = (shown === st.rows.length ? shown + ' rows' : shown + ' of ' + st.rows.length + ' rows') + (g > -1 ? ' in ' + keys.length + ' groups' : ''); }
  }
  function setup(t) {
    if (!t.id || !t.tHead || !t.tHead.rows.length || !t.tBodies.length) { return; }
    var heads = t.tHead.rows[0].cells, body = t.tBodies[0];
    var st = { t: t, body: body, heads: heads, rows: [], sort: -1, dir: 1, group: -1, q: '', shut: {}, numc: [], bytes: [], names: [], cnt: null };
    each(body.rows, function (r, i) { r._i = i; st.rows.push(r); });
    if (st.rows.length < 2) { return; }
    each(heads, function (h, i) {
      st.numc[i] = has(h, 'num');
      st.names[i] = txt(h);
      st.bytes[i] = false;
      if (st.numc[i]) { each(st.rows, function (r) { if (/\d\s*(KB|MB|GB|TB)$/.test(txt(r.cells[i]))) { st.bytes[i] = true; } }); }
      h.className += ' srt';
      var old = h.getAttribute('data-tip');
      h.setAttribute('data-tip', (old ? old + '\n' : '') + 'Click to sort by this column; click again for the other direction.');
    });
    tables[t.id] = st;
    var bar = d.getElementById('bar-' + t.id);
    if (!bar) { return; }
    var choices = [];
    each(heads, function (h, i) {
      if (st.numc[i]) { return; }
      var seen = {}, n = 0;
      each(st.rows, function (r) { var v = '$' + txt(r.cells[i]); if (!seen[v]) { seen[v] = 1; n++; } });
      if (n > 1 && n <= Math.max(2, st.rows.length * 0.6)) { choices.push(i); }
    });
    if (choices.length && st.rows.length >= 4) {
      var label = mk('label', '', 'Group by'), sel = mk('select', 'sel');
      sel.id = 'gs-' + t.id;
      label.htmlFor = sel.id;
      sel.setAttribute('data-t', t.id);
      sel.setAttribute('data-tip', 'Puts the rows that share a value in this column together, with how many there are. Click a group to fold it.');
      var none = mk('option', '', '(nothing)');
      none.value = '-1';
      sel.appendChild(none);
      each(choices, function (i) { var o = mk('option', '', st.names[i]); o.value = String(i); sel.appendChild(o); });
      bar.appendChild(label);
      bar.appendChild(sel);
    }
    st.cnt = mk('span', 'cnt', st.rows.length + ' rows');
    bar.appendChild(st.cnt);
  }
  each(d.querySelectorAll('table.t'), setup);

  // --- The Machine section: one group at a time
  var mach = d.getElementById('machine');
  function tab(id) {
    if (!mach) { return; }
    each(mach.querySelectorAll('.tabp'), function (p) { p.style.display = (id === 'all' || p.id === id) ? '' : 'none'; });
    each(mach.querySelectorAll('.tabs a'), function (a) { a.className = a.getAttribute('data-tab') === id ? 'on' : ''; });
  }
  if (mach && mach.querySelector('.tabs a')) { tab(mach.querySelector('.tabs a').getAttribute('data-tab')); }

  // --- The event list: which levels, which text, in which order
  function filterEvents() {
    var box = d.getElementById('evq'), q = box ? box.value.toLowerCase() : '', on = {}, n = 0;
    each(d.querySelectorAll('.evl'), function (c) { on[c.value] = c.checked; });
    each(d.querySelectorAll('details.ev'), function (e) {
      var ok = on[e.getAttribute('data-l')] !== false && (!q || e.textContent.toLowerCase().indexOf(q) > -1);
      e.style.display = ok ? '' : 'none';
      if (ok) { n++; }
    });
    var count = d.getElementById('evn');
    if (count) { count.textContent = n; }
  }
  function sortEvents(how) {
    var box = d.getElementById('evlist'), list = [];
    if (!box) { return; }
    each(box.querySelectorAll('details.ev'), function (e, i) { if (e._i === undefined) { e._i = i; } list.push(e); });
    list.sort(function (a, b) {
      var r = 0;
      if (how === 'new') { r = natural(b.getAttribute('data-d') || '', a.getAttribute('data-d') || ''); }
      else if (how === 'cnt') { r = (+b.getAttribute('data-n')) - (+a.getAttribute('data-n')); }
      else if (how === 'src') { r = natural(a.getAttribute('data-s') || '', b.getAttribute('data-s') || ''); }
      else { r = (+a.getAttribute('data-l')) - (+b.getAttribute('data-l')) || natural(b.getAttribute('data-d') || '', a.getAttribute('data-d') || ''); }
      return r || a._i - b._i;
    });
    each(list, function (e) { box.appendChild(e); });
  }

  d.addEventListener('click', function (ev) {
    var b = ev.target, c;
    if (nd) {
      c = tag(b, 'SUMMARY');
      if (c) { setOpen(c.parentNode, !c.parentNode.hasAttribute('open')); }
    }
    var a = tag(b, 'A'), head = tag(b, 'TH'), row = tag(b, 'TR'), st;
    if (a && a.getAttribute('data-tab')) { ev.preventDefault(); tab(a.getAttribute('data-tab')); return; }
    if (head && has(head, 'srt')) {
      st = tables[(tag(head, 'TABLE') || {}).id];
      if (st) {
        if (st.sort === head.cellIndex) { st.dir = -st.dir; } else { st.sort = head.cellIndex; st.dir = 1; }
        draw(st);
      }
      return;
    }
    if (row && has(row, 'grp')) {
      st = tables[(tag(row, 'TABLE') || {}).id];
      if (st) { var k = '$' + row.getAttribute('data-g'); st.shut[k] = !st.shut[k]; draw(st); }
      return;
    }
    if (has(b, 'copy')) { copyText(up(b, 'cmd').querySelector('code').textContent, b); }
    else if (has(b, 'copyp')) { copyText(question(up(b, 'case')), b); }
    else if (has(b, 'showp')) {
      c = up(b, 'case');
      var p = up(b, 'ai').querySelector('.prompt');
      if (p.style.display === 'block') { p.style.display = 'none'; b.textContent = 'Show the question'; }
      else { p.textContent = question(c); p.style.display = 'block'; b.textContent = 'Hide the question'; }
    }
    else if (has(b, 'aib')) { b.href = b.getAttribute('data-u') + encodeURIComponent(question(up(b, 'case'))); }
    else if (has(b, 'xall')) {
      var on = b.getAttribute('data-open') === '1', card = up(b, 'card');
      if (on && !card) { tab('all'); }
      each((card || d).querySelectorAll('details'), function (x) { setOpen(x, on); });
    }
  });
  d.addEventListener('input', function (ev) {
    var b = ev.target;
    if (b.id === 'evq') { filterEvents(); }
    else if (has(b, 'flt')) {
      var st = tables[b.getAttribute('data-t')];
      if (st) { st.q = b.value.toLowerCase(); draw(st); }
    }
  });
  d.addEventListener('change', function (ev) {
    var b = ev.target;
    if (has(b, 'evl')) { filterEvents(); }
    else if (b.id === 'evs') { sortEvents(b.value); }
    else if (has(b, 'sel')) {
      var st = tables[b.getAttribute('data-t')];
      if (st) { st.group = parseInt(b.value, 10); st.shut = {}; draw(st); }
    }
  });
  window.addEventListener('beforeprint', function () { tab('all'); each(d.querySelectorAll('details'), function (x) { setOpen(x, true); }); });
})();
'@

function ConvertFrom-ReportCatalog {
    # Parses $ReportCatalogText: name -> Title, Tip, IsTable, Keys (in order) and Fields
    # (key -> Label, Tip). Pure.
    param([string]$Text)
    $catalog = @{}
    $current = $null
    foreach ($raw in ($Text -split "`r?`n")) {
        $line = $raw.Trim()
        if (-not $line) { continue }
        if ($line -match '^\[(#?)([A-Za-z]+)\]\s*(.*)$') {
            $isTable = [bool]$Matches[1]
            $name = $Matches[2]
            $parts = $Matches[3].Split('|')
            $tip = ''
            if ($parts.Count -gt 1) { $tip = ($parts[1..($parts.Count - 1)] -join '|').Trim() }
            $current = @{ Name = $name; IsTable = $isTable; Title = $parts[0].Trim(); Tip = $tip
                Keys = (New-Object System.Collections.Generic.List[string]); Fields = @{}
            }
            $catalog[$name] = $current
            continue
        }
        $parts = $line.Split('|')
        if ($current -and $parts.Count -ge 3) {
            $key = $parts[0].Trim()
            $current.Keys.Add($key)
            $current.Fields[$key] = @{ Label = $parts[1].Trim(); Tip = ($parts[2..($parts.Count - 1)] -join '|').Trim() }
        }
    }
    return $catalog
}

function ConvertFrom-ReportGuide {
    # Parses $ReportGuideText: key (lower case) -> Key, Flag, Title, Text and Steps, each step
    # with its Text and Commands (Shell, Text). Pure.
    param([string]$Text)
    $guides = @{}
    $entry = $null
    $step = $null
    foreach ($raw in ($Text -split "`r?`n")) {
        $line = $raw.Trim()
        if (-not $line) { continue }
        if ($line.StartsWith('@ ')) {
            $parts = $line.Substring(2).Split('|')
            if ($parts.Count -lt 3) { $entry = $null; continue }
            $keys = New-Object System.Collections.Generic.List[string]
            foreach ($name in $parts[0].Split(',')) {
                $key = $name.Trim().ToLower()
                if (-not $key) { continue }
                $cut = $key.LastIndexOf(':')
                if ($key.StartsWith('e:') -and $cut -gt 1 -and $key.Substring($cut + 1).Contains('/')) {
                    foreach ($id in $key.Substring($cut + 1).Split('/')) { $keys.Add($key.Substring(0, $cut + 1) + $id.Trim()) }
                }
                else { $keys.Add($key) }
            }
            if ($keys.Count -eq 0) { $entry = $null; continue }
            $entry = @{ Key = $keys[0]; Flag = $parts[1].Trim().ToLower(); Title = ($parts[2..($parts.Count - 1)] -join '|').Trim(); Text = ''
                Steps = (New-Object System.Collections.Generic.List[object])
            }
            $step = $null
            foreach ($key in $keys) { $guides[$key] = $entry }
            continue
        }
        if (-not $entry) { continue }
        if ($line.StartsWith('- ')) {
            $step = @{ Text = $line.Substring(2).Trim(); Commands = (New-Object System.Collections.Generic.List[object]) }
            $entry.Steps.Add($step)
            continue
        }
        if ($line -match '^> (PS|CMD|ANY) (.+)$') {
            if ($step) { $step.Commands.Add(@{ Shell = $Matches[1]; Text = $Matches[2] }) }
            continue
        }
        $entry.Text = ($entry.Text + ' ' + $line).Trim()
    }
    return $guides
}

function Get-EventGuide {
    # The guide for an event, by its source and ID. Sources are written with and without the
    # "Microsoft-Windows-" prefix, so both are tried. Pure.
    param($Guides, [string]$Provider, [int]$Id)
    $name = $Provider.ToLower()
    foreach ($try in @($name, ($name -replace '^microsoft-windows-', ''), ('microsoft-windows-' + $name))) {
        $key = 'e:{0}:{1}' -f $try, $Id
        if ($Guides.ContainsKey($key)) { return $Guides[$key] }
    }
    return $null
}

function ConvertTo-HtmlText {
    # Text made safe for HTML: the special characters as entities, no control characters and no
    # broken surrogate pairs. Pure.
    param($Text)
    if ($null -eq $Text) { return '' }
    $clean = ([string]$Text) -replace '[\x00-\x08\x0B\x0C\x0E-\x1F\uFFFE\uFFFF]', ''
    $clean = $clean -replace '(?<![\uD800-\uDBFF])[\uDC00-\uDFFF]|[\uD800-\uDBFF](?![\uDC00-\uDFFF])', ''
    return $clean.Replace('&', '&amp;').Replace('<', '&lt;').Replace('>', '&gt;').Replace('"', '&quot;')
}

function ConvertTo-JsString {
    # A JavaScript string literal in plain ASCII. Pure.
    param([string]$Text)
    $out = New-Object Text.StringBuilder
    [void]$out.Append('"')
    foreach ($c in ([string]$Text).ToCharArray()) {
        $n = [int]$c
        if ($n -eq 92) { [void]$out.Append('\\') }
        elseif ($n -eq 34) { [void]$out.Append('\"') }
        elseif ($n -lt 32 -or $n -gt 126 -or $n -eq 60 -or $n -eq 62 -or $n -eq 38) { [void]$out.Append(('\u{0:x4}' -f $n)) }
        else { [void]$out.Append($c) }
    }
    [void]$out.Append('"')
    return $out.ToString()
}

function Format-Invariant {
    # A number written the same way in every country (a point, no grouping): for SVG and CSS
    param([double]$Value, [string]$Format = '0.##')
    return $Value.ToString($Format, [Globalization.CultureInfo]::InvariantCulture)
}

function Format-ReportDate {
    # 2026-12-04 20:57, the same in every country; '' for no date
    param($Date, [switch]$DateOnly)
    if ($null -eq $Date -or ([string]$Date) -eq '') { return '' }
    try {
        $value = [datetime]$Date
        if ($value.Year -lt 1980) { return '' }
        $format = if ($DateOnly) { 'yyyy-MM-dd' } else { 'yyyy-MM-dd HH:mm' }
        return $value.ToString($format, [Globalization.CultureInfo]::InvariantCulture)
    }
    catch { return [string]$Date }
}

function Format-ReportSpan {
    param([timespan]$Span)
    if ($Span.TotalDays -ge 1) { return ('{0} d {1} h' -f [int][Math]::Floor($Span.TotalDays), $Span.Hours) }
    if ($Span.TotalHours -ge 1) { return ('{0} h {1} min' -f [int][Math]::Floor($Span.TotalHours), $Span.Minutes) }
    return ('{0} min' -f [int][Math]::Floor($Span.TotalMinutes))
}

function Get-ReportIcon {
    # ok, warn, bad, crit, info or skip; or a step status or a severity
    param([string]$Kind)
    $map = @{ OK = 'ok'; Warning = 'warn'; Failed = 'bad'; Skipped = 'skip'; Critical = 'crit'; Error = 'bad'; Note = 'info' }
    if ($map.ContainsKey($Kind)) { $Kind = $map[$Kind] }
    return ('<svg class="ico c-{0}" xmlns:xlink="http://www.w3.org/1999/xlink" aria-hidden="true"><use xlink:href="#i-{0}"/></svg>' -f $Kind)
}

function Get-ReportLabel {
    # Label and description of a field or column. A key the catalog does not know is shown
    # under its own name and noted, so that it gets a line in the catalog.
    param($Report, [string]$Section, [string]$Key)
    $catalog = $Report.Catalog
    if ($catalog.ContainsKey($Section) -and $catalog[$Section].Fields.ContainsKey($Key)) { return $catalog[$Section].Fields[$Key] }
    if ($null -ne $Report.Missing -and -not $Report.Missing.Contains($Section + '.' + $Key)) { $Report.Missing.Add($Section + '.' + $Key) }
    return @{ Label = $Key; Tip = 'No description has been written for this field yet.' }
}

function ConvertFrom-ReportTone {
    # Parses $ReportToneText: 'Group.Key' -> the rules for that field or column (Tone and
    # Pattern), in the order they were written. Pure.
    param([string]$Text)
    $tones = @{}
    foreach ($raw in ($Text -split "`r?`n")) {
        $line = $raw.Trim()
        if (-not $line -or $line.StartsWith('#')) { continue }
        $parts = @($line -split '\s+\|\s+')
        if ($parts.Count -lt 2) { continue }
        $rules = New-Object System.Collections.Generic.List[object]
        for ($i = 1; $i -lt $parts.Count; $i++) {
            $at = $parts[$i].IndexOf('=')
            if ($at -lt 1) { continue }
            $rule = @{ Tone = $parts[$i].Substring(0, $at).Trim(); Pattern = $parts[$i].Substring($at + 1).Trim() }
            $rules.Add($rule)
        }
        foreach ($name in ($parts[0] -split ',')) {
            if ($name.Trim()) { $tones[$name.Trim()] = $rules.ToArray() }
        }
    }
    return $tones
}

function Get-ReportTone {
    # The colour a value gets: good, warn, bad, info or mute, or free or used for a value that
    # is drawn as a small bar; '' for a value that stays plain text. Pure.
    param($Tones, [string]$Section, [string]$Key, $Value)
    if (-not $Tones) { return '' }
    $text = ([string]$Value).Trim()
    if (-not $text) { return '' }
    $rules = $Tones[$Section + '.' + $Key]
    if (-not $rules) { return '' }
    foreach ($rule in $rules) {
        if ($text -match $rule.Pattern) { return [string]$rule.Tone }
    }
    return ''
}

function ConvertFrom-ReportNumber {
    # The number in a value as the report shows it: '16.00 GB' is a number of bytes, '41%' is
    # 41, '3,104' is 3104; $null for text that does not start with a number. It is read the
    # way this system writes numbers, which is how the value was written. Pure.
    param($Text)
    $match = [regex]::Match(([string]$Text).Trim(), '^([+-]?[\d.,\u00A0\u202F'' ]*\d)\s*(KB|MB|GB|TB)?')
    if (-not $match.Success) { return $null }
    $value = 0.0
    $style = [Globalization.NumberStyles]::Float -bor [Globalization.NumberStyles]::AllowThousands
    if (-not [double]::TryParse($match.Groups[1].Value, $style, [Globalization.CultureInfo]::CurrentCulture, [ref]$value)) { return $null }
    switch ($match.Groups[2].Value) {
        'KB' { $value *= 1KB }
        'MB' { $value *= 1MB }
        'GB' { $value *= 1GB }
        'TB' { $value *= 1TB }
    }
    return $value
}

function ConvertTo-ReportValueHtml {
    # One value of a field or a table cell as HTML: plain text, or in the colour its meaning
    # gives it (see $ReportToneText): a coloured label, or a number with a small bar. Pure.
    param($Report, [string]$Section, [string]$Key, $Value)
    $tone = Get-ReportTone $Report.Tones $Section $Key $Value
    if (-not $tone) { return (ConvertTo-HtmlText $Value) }
    if ($tone -in 'free', 'used') {
        $number = ConvertFrom-ReportNumber $Value
        if ($null -eq $number) { return (ConvertTo-HtmlText $Value) }
        $share = [Math]::Max(0.0, [Math]::Min(100.0, [double]$number))
        $state = ''
        if ($tone -eq 'free') { if ($share -lt 5) { $state = ' full' } elseif ($share -lt 10) { $state = ' low' } }
        elseif ($share -ge 95) { $state = ' full' }
        elseif ($share -ge 80) { $state = ' low' }
        return ('{0}<span class="barc{1}"><span style="width:{2}%"></span></span>' -f (ConvertTo-HtmlText $Value), $state, (Format-Invariant $share '0.#'))
    }
    return ('<span class="pill p-{0}">{1}</span>' -f $tone, (ConvertTo-HtmlText $Value))
}

function ConvertTo-ReportFieldHtml {
    # A group of fields: label and value, each with its description as the tooltip
    param($Report, [string]$Section, $Values)
    if (-not $Values -or $Values.Count -eq 0) { return '' }
    $keys = New-Object System.Collections.Generic.List[string]
    if ($Report.Catalog.ContainsKey($Section)) {
        foreach ($key in $Report.Catalog[$Section].Keys) { if ($Values.Contains($key)) { $keys.Add($key) } }
    }
    foreach ($key in @($Values.Keys)) { if (-not $keys.Contains([string]$key)) { $keys.Add([string]$key) } }
    $html = New-Object Text.StringBuilder
    foreach ($key in $keys) {
        $value = $Values[$key]
        if ($null -eq $value -or ([string]$value).Trim() -eq '') { continue }
        $label = Get-ReportLabel $Report $Section $key
        [void]$html.Append(('<div title="{0}"><dt>{1}</dt><dd>{2}</dd></div>' -f (ConvertTo-HtmlText $label.Tip), (ConvertTo-HtmlText $label.Label), (ConvertTo-ReportValueHtml $Report $Section $key $value)))
    }
    if ($html.Length -eq 0) { return '' }
    return '<dl class="f">' + $html.ToString() + '</dl>'
}

function ConvertTo-ReportTableHtml {
    # A table: every column heading with its description as the tooltip, every other row
    # shaded, and the values that say how something is in their colour. Long tables start
    # closed. A table of four rows or more gets a bar above it: the page's script puts the
    # "Group by" list there, and a table of more than eight rows has its filter box in it.
    # Sorting by a column is the script's work too, for every table.
    param($Report, [string]$Table, [object[]]$Rows, [switch]$Plain, [string]$Id = '')
    $rows = @($Rows | Where-Object { $_ })
    if ($rows.Count -eq 0) { return '' }
    $catalog = $Report.Catalog
    $title = $Table
    $tip = ''
    $keys = New-Object System.Collections.Generic.List[string]
    if ($catalog.ContainsKey($Table)) {
        $title = $catalog[$Table].Title
        $tip = $catalog[$Table].Tip
        foreach ($key in $catalog[$Table].Keys) {
            foreach ($row in $rows) {
                if ($row.Contains($key) -and ([string]$row[$key]).Trim() -ne '') { $keys.Add($key); break }
            }
        }
    }
    foreach ($row in $rows) { foreach ($key in @($row.Keys)) { if (-not $keys.Contains([string]$key) -and -not ([string]$key).StartsWith('_')) {
                if (-not $catalog.ContainsKey($Table) -or -not $catalog[$Table].Fields.ContainsKey([string]$key)) { $keys.Add([string]$key) }
            } } }
    # A column of numbers and sizes is set to the right. A version or an address ('10.0.26100.1')
    # is made of digits and dots too, and is not a number: its groups are not all three digits.
    $numeric = @{}
    foreach ($key in $keys) {
        $values = @($rows | ForEach-Object { [string]$_[$key] } | Where-Object { $_.Trim() -ne '' })
        $other = @($values | Where-Object {
                $_ -notmatch '^[+-]?[\d.,]+(\s?(%|KB|MB|GB|TB|MHz|GHz|Mbps|Gbps|min|h|C))?$' -or
                ($_ -match '^\d+(\.\d+){2,}$' -and $_ -notmatch '^\d{1,3}(\.\d{3})+$')
            })
        $numeric[$key] = ($values.Count -gt 0 -and $other.Count -eq 0)
    }
    if (-not $Id) { $Id = 'tb-' + $Table }
    $html = New-Object Text.StringBuilder
    if (-not $Plain) {
        $open = if ($rows.Count -le 8) { ' open="open"' } else { '' }
        [void]$html.Append(('<details class="d"{0}><summary title="{1}">{2}<span class="n">({3})</span></summary>' -f $open, (ConvertTo-HtmlText $tip), (ConvertTo-HtmlText $title), $rows.Count))
        if ($rows.Count -ge 4) {
            [void]$html.Append(('<div class="tb" id="bar-{0}">' -f $Id))
            if ($rows.Count -gt 8) {
                [void]$html.Append(('<input class="flt" type="search" data-t="{0}" placeholder="Filter these {1} rows" title="Type to show only the rows that contain the text." />' -f $Id, $rows.Count))
            }
            [void]$html.Append('</div>')
        }
    }
    [void]$html.Append(('<div class="scroll"><table class="t" id="{0}"><thead><tr>' -f $Id))
    foreach ($key in $keys) {
        $label = Get-ReportLabel $Report $Table $key
        $class = if ($numeric[$key]) { ' class="num"' } else { '' }
        [void]$html.Append(('<th{0} title="{1}">{2}</th>' -f $class, (ConvertTo-HtmlText $label.Tip), (ConvertTo-HtmlText $label.Label)))
    }
    [void]$html.Append('</tr></thead><tbody>')
    $number = 0
    foreach ($row in $rows) {
        [void]$html.Append($(if ($number % 2) { '<tr class="alt">' } else { '<tr>' }))
        $number++
        foreach ($key in $keys) {
            $class = if ($numeric[$key]) { ' class="num"' } else { '' }
            $cell = if ($row.Contains('_html_' + $key)) { [string]$row['_html_' + $key] } else { ConvertTo-ReportValueHtml $Report $Table $key $row[$key] }
            [void]$html.Append(('<td{0}>{1}</td>' -f $class, $cell))
        }
        [void]$html.Append('</tr>')
    }
    [void]$html.Append('</tbody></table></div>')
    if (-not $Plain) { [void]$html.Append('</details>') }
    return $html.ToString()
}

function ConvertTo-BarListHtml {
    # Horizontal bars as plain HTML: one row per item with its name, its bar and its figure.
    # -Item: Name, Value (a number, or one number per part of a stacked bar), Text (the figure
    # as it is shown), and if wanted Tip, Mark (HTML in front of the name), Class (the colour
    # of this one bar) and Tone ('low' or 'full', for a meter). -Series names the parts of a
    # stacked bar, which gives the chart its legend, and -Class their colours. -Max is the
    # value of a full bar: the biggest item if it is not given. -Meter draws every bar on a
    # track, as a share of -Max. Pure.
    param([object[]]$Item, [string[]]$Series = @(), [string[]]$Class = @('f1'), [double]$Max = 0, [switch]$Meter)
    $items = @($Item | Where-Object { $_ })
    if ($items.Count -eq 0) { return '' }
    if ($Max -le 0) {
        foreach ($entry in $items) {
            $sum = 0.0
            foreach ($part in @($entry.Value)) { $sum += [Math]::Max(0.0, [double]$part) }
            if ($sum -gt $Max) { $Max = $sum }
        }
    }
    if ($Max -le 0) { $Max = 1 }
    # A bar that is not on a track leaves room for the gaps between its parts
    $room = if ($Meter) { 1.0 } else { 0.96 }
    $html = New-Object Text.StringBuilder
    [void]$html.Append('<div class="bl">')
    foreach ($entry in $items) {
        $parts = @($entry.Value)
        $name = [string]$entry.Name
        $text = [string]$entry.Text
        $tip = if ($entry.Tip) { [string]$entry.Tip } else { ('{0}: {1}' -f $name, $text) }
        $track = 'bt'
        if ($Meter) {
            $track = 'bt m'
            if ($entry.Tone) { $track += ' ' + [string]$entry.Tone }
        }
        [void]$html.Append(('<div class="br" title="{0}"><span class="bn">{1}{2}</span><span class="{3}">' -f (ConvertTo-HtmlText $tip), [string]$entry.Mark, (ConvertTo-HtmlText $name), $track))
        for ($i = 0; $i -lt $parts.Count; $i++) {
            $value = [Math]::Max(0.0, [double]$parts[$i])
            if ($value -le 0) { continue }
            $width = [Math]::Max(0.6, [Math]::Min(100.0, 100.0 * $value / $Max)) * $room
            $colour = ''
            if (-not $Meter) {
                $colour = if ($entry.Class) { ' ' + [string]$entry.Class } else { ' ' + $Class[[Math]::Min($i, $Class.Count - 1)] }
            }
            [void]$html.Append(('<span class="bf{0}" style="width:{1}%"></span>' -f $colour, (Format-Invariant $width '0.#')))
        }
        [void]$html.Append(('</span><span class="bv">{0}</span></div>' -f (ConvertTo-HtmlText $text)))
    }
    [void]$html.Append('</div>')
    if ($Series.Count -ge 2) {
        [void]$html.Append('<p class="key">')
        for ($i = 0; $i -lt $Series.Count; $i++) {
            [void]$html.Append(('<span><i class="sq {0}"></i>{1}</span>' -f $Class[[Math]::Min($i, $Class.Count - 1)], (ConvertTo-HtmlText $Series[$i])))
        }
        [void]$html.Append('</p>')
    }
    return $html.ToString()
}

function ConvertTo-ReportPanelHtml {
    # One chart of the page in its frame: a heading with its description as the tooltip, a
    # line that says what the chart shows, and the chart. -Size 'w2' is a wide frame and 'w3'
    # one that takes the whole width. '' when there is nothing to show. Pure.
    param([string]$Title, [string]$Tip, [string]$Caption = '', [string]$Body, [string]$Size = '')
    if (-not $Body) { return '' }
    $class = if ($Size) { 'pan ' + $Size } else { 'pan' }
    $html = '<div class="{0}"><h4 title="{1}">{2}</h4>' -f $class, (ConvertTo-HtmlText $Tip), (ConvertTo-HtmlText $Title)
    if ($Caption) { $html += '<p class="cap">{0}</p>' -f (ConvertTo-HtmlText $Caption) }
    return $html + $Body + '</div>'
}

function Get-PieSlice {
    # Turns sized items into the slices of a ring chart: the biggest ones by name (s1 to s6, in
    # order of size), the rest as one "other" slice, and what the items do not account for of
    # the whole as the last slice. Pure.
    param([object[]]$Item, [double]$Whole = 0, [int]$Max = 6, [string]$OtherName = 'Other folders', [string]$RestName = 'Not measured')
    $sorted = @($Item | Where-Object { $_ -and [double]$_.Bytes -gt 0 } | Sort-Object { [double]$_.Bytes } -Descending)
    $sum = 0.0
    foreach ($entry in $sorted) { $sum += [double]$entry.Bytes }
    if ($Whole -lt $sum) { $Whole = $sum }
    if ($Whole -le 0) { return @() }
    $slices = New-Object System.Collections.Generic.List[object]
    $other = 0.0
    $used = 0
    foreach ($entry in $sorted) {
        $share = [double]$entry.Bytes / $Whole
        if ($used -lt $Max -and $share -ge 0.01) {
            $used++
            $slices.Add([pscustomobject]@{ Name = [string]$entry.Name; Value = [double]$entry.Bytes; Class = 's' + $used; Share = $share })
        }
        else { $other += [double]$entry.Bytes }
    }
    if ($other -gt 0) { $slices.Add([pscustomobject]@{ Name = $OtherName; Value = $other; Class = 'so'; Share = $other / $Whole }) }
    $rest = $Whole - $sum
    if ($rest / $Whole -ge 0.01) { $slices.Add([pscustomobject]@{ Name = $RestName; Value = $rest; Class = 'sn'; Share = $rest / $Whole }) }
    return $slices.ToArray()
}

function ConvertTo-PieSvg {
    # A ring chart of slices (Name, Value, Class, Share), clockwise from 12 o'clock, with two
    # lines of text in the middle. Each slice says what it is when the mouse is on it: its
    # size, or with -Count how many it stands for. Pure.
    param([object[]]$Slice, [string]$Top = '', [string]$Bottom = '', [int]$Size = 220, [switch]$Count)
    $items = @($Slice | Where-Object { $_ -and [double]$_.Value -gt 0 })
    $total = 0.0
    foreach ($item in $items) { $total += [double]$item.Value }
    if ($total -le 0) { return '' }
    $c = $Size / 2.0
    $outer = $c - 3
    $inner = $outer * 0.6
    $svg = New-Object Text.StringBuilder
    [void]$svg.Append(('<svg viewBox="0 0 {0} {0}" width="{0}" height="{0}" role="img" aria-label="{1}">' -f $Size, (ConvertTo-HtmlText (($Top + ' ' + $Bottom).Trim()))))
    $angle = 0.0
    foreach ($item in $items) {
        $sweep = 360.0 * [double]$item.Value / $total
        $draw = [Math]::Min($sweep, 359.99)
        $a0 = ($angle - 90) * [Math]::PI / 180
        $a1 = ($angle + $draw - 90) * [Math]::PI / 180
        $large = if ($draw -gt 180) { 1 } else { 0 }
        $points = @(
            ($c + $outer * [Math]::Cos($a0)), ($c + $outer * [Math]::Sin($a0)),
            ($c + $outer * [Math]::Cos($a1)), ($c + $outer * [Math]::Sin($a1)),
            ($c + $inner * [Math]::Cos($a1)), ($c + $inner * [Math]::Sin($a1)),
            ($c + $inner * [Math]::Cos($a0)), ($c + $inner * [Math]::Sin($a0)),
            $outer, $inner
        ) | ForEach-Object { Format-Invariant $_ }
        $path = 'M{0} {1}A{8} {8} 0 {10} 1 {2} {3}L{4} {5}A{9} {9} 0 {10} 0 {6} {7}Z' -f (@($points) + @($large))
        $label = if ($Count) { '{0}: {1:N0} ({2:P0})' -f $item.Name, [double]$item.Value, [double]$item.Share }
        else { '{0}: {1} ({2:P1})' -f $item.Name, (Format-Size $item.Value), [double]$item.Share }
        [void]$svg.Append(('<path class="sl {0}" d="{1}"><title>{2}</title></path>' -f $item.Class, $path, (ConvertTo-HtmlText $label)))
        $angle += $sweep
    }
    $middle = Format-Invariant $c
    if ($Top) { [void]$svg.Append(('<text class="ct" x="{0}" y="{1}" text-anchor="middle">{2}</text>' -f $middle, (Format-Invariant ($c - 8)), (ConvertTo-HtmlText $Top))) }
    if ($Bottom) { [void]$svg.Append(('<text class="cv" x="{0}" y="{1}" text-anchor="middle">{2}</text>' -f $middle, (Format-Invariant ($c + 16)), (ConvertTo-HtmlText $Bottom))) }
    [void]$svg.Append('</svg>')
    return $svg.ToString()
}

function Get-ChartScale {
    # The top of a chart's value axis: a round number at or above the biggest value, and even,
    # so that the line half-way up is a whole number too. Pure.
    param([double]$Most)
    if ($Most -le 1) { return 1.0 }
    $magnitude = [Math]::Pow(10, [Math]::Floor([Math]::Log10($Most)))
    foreach ($step in 1, 2, 4, 6, 8, 10) {
        if ($Most -le $step * $magnitude) { return [double]($step * $magnitude) }
    }
    return [double](10 * $magnitude)
}

function Get-TimelineBucket {
    # Events per day put into the periods of a chart: one per day, per week or per month,
    # whichever keeps the chart readable, and no period left out. -Days: 'yyyy-MM-dd' -> three
    # counts (critical, error, warning). Gives Unit and Buckets (Start, Counts); $null when
    # there is nothing. Pure.
    param([hashtable]$Days)
    if (-not $Days -or $Days.Count -eq 0) { return $null }
    $invariant = [Globalization.CultureInfo]::InvariantCulture
    $dates = @($Days.Keys | ForEach-Object { [datetime]::ParseExact([string]$_, 'yyyy-MM-dd', $invariant) } | Sort-Object)
    $first = $dates[0]
    $last = $dates[$dates.Count - 1]
    $span = ($last - $first).Days + 1
    $unit = if ($span -le 62) { 'day' } elseif ($span -le 434) { 'week' } else { 'month' }
    $startOf = {
        param([datetime]$day)
        if ($unit -eq 'week') { return $day.AddDays( - (([int]$day.DayOfWeek + 6) % 7)) }
        if ($unit -eq 'month') { return (New-Object datetime($day.Year, $day.Month, 1)) }
        return $day
    }
    $buckets = New-Object System.Collections.Generic.List[object]
    $index = @{}
    $cursor = & $startOf $first
    while ($cursor -le $last) {
        $bucket = [pscustomobject]@{ Start = $cursor; Counts = @(0, 0, 0) }
        $index[$cursor.ToString('yyyy-MM-dd', $invariant)] = $bucket
        $buckets.Add($bucket)
        $cursor = if ($unit -eq 'week') { $cursor.AddDays(7) } elseif ($unit -eq 'month') { $cursor.AddMonths(1) } else { $cursor.AddDays(1) }
    }
    foreach ($day in $dates) {
        $bucket = $index[(& $startOf $day).ToString('yyyy-MM-dd', $invariant)]
        $counts = @($Days[$day.ToString('yyyy-MM-dd', $invariant)])
        for ($i = 0; $i -lt 3; $i++) { $bucket.Counts[$i] += [int]$counts[$i] }
    }
    return @{ Unit = $unit; Buckets = $buckets.ToArray() }
}

function ConvertTo-TimelineSvg {
    # Critical, error and warning events over time as a stacked area chart: the critical
    # events at the bottom, the errors on them and the warnings on top, so the outline is the
    # total. One point per day, per week or per month (Get-TimelineBucket). Each period says
    # its numbers when the mouse is on it. -Days: 'yyyy-MM-dd' -> three counts. Pure.
    param([hashtable]$Days)
    $timeline = Get-TimelineBucket -Days $Days
    if (-not $timeline) { return '' }
    $invariant = [Globalization.CultureInfo]::InvariantCulture
    $unit = [string]$timeline.Unit
    $buckets = @($timeline.Buckets)
    $count = $buckets.Count
    $most = 1
    foreach ($bucket in $buckets) { $sum = $bucket.Counts[0] + $bucket.Counts[1] + $bucket.Counts[2]; if ($sum -gt $most) { $most = $sum } }
    $scale = Get-ChartScale $most

    $width = 1000; $height = 200; $left = 46; $right = 10; $top = 10; $bottom = 24
    $plotW = $width - $left - $right
    $plotH = $height - $top - $bottom
    $band = $plotW / [double]$count
    $base = $top + $plotH
    $names = @('critical', 'error', 'warning')
    $what = @{ day = ''; week = 'Week of '; month = 'Month of ' }[$unit]
    $svg = New-Object Text.StringBuilder
    # The drawing sits in a box that keeps its shape (a height of nothing and a padding in
    # per cent of the width): Internet Explorer does not work out a drawing's height itself.
    [void]$svg.Append(('<div class="svgw" style="padding-bottom:{3}%"><svg class="tl" viewBox="0 0 {0} {1}" role="img" aria-label="Events per {2}">' -f $width, $height, $unit, (Format-Invariant (100.0 * $height / $width) '0.###')))
    foreach ($mark in @(0, 0.5, 1)) {
        if ($mark -eq 0.5 -and $scale -lt 2) { continue }
        $y = $top + $plotH * (1 - $mark)
        $line = if ($mark -eq 0) { 'bs' } else { 'gr' }
        [void]$svg.Append(('<line class="{3}" x1="{0}" x2="{1}" y1="{2}" y2="{2}"/>' -f $left, ($width - $right), (Format-Invariant $y), $line))
        [void]$svg.Append(('<text class="ax" x="{0}" y="{1}" text-anchor="end">{2:N0}</text>' -f ($left - 6), (Format-Invariant ($y + 4)), ($scale * $mark)))
    }

    # Where each period sits, and how high the three layers reach there. A single period has
    # no neighbour to draw a line to, so it is drawn as a short plateau.
    $xs = New-Object 'System.Collections.Generic.List[double]'
    $tops = New-Object System.Collections.Generic.List[object]
    for ($i = 0; $i -lt $count; $i++) {
        $running = 0.0
        $heights = @(0.0, 0.0, 0.0)
        for ($k = 0; $k -lt 3; $k++) { $running += [double]$buckets[$i].Counts[$k]; $heights[$k] = $base - $plotH * $running / $scale }
        if ($count -eq 1) {
            $xs.Add($left + $band * 0.35); $tops.Add($heights)
            $xs.Add($left + $band * 0.65); $tops.Add($heights)
        }
        else { $xs.Add($left + $band * ($i + 0.5)); $tops.Add($heights) }
    }
    $points = $xs.Count
    for ($k = 2; $k -ge 0; $k--) {
        # The layer: along its top from left to right, and back along the layer below it
        $path = New-Object Text.StringBuilder
        for ($i = 0; $i -lt $points; $i++) {
            [void]$path.Append(('{0}{1} {2}' -f $(if ($i -eq 0) { 'M' } else { 'L' }), (Format-Invariant $xs[$i]), (Format-Invariant $tops[$i][$k])))
        }
        for ($i = $points - 1; $i -ge 0; $i--) {
            $under = if ($k -eq 0) { $base } else { $tops[$i][$k - 1] }
            [void]$path.Append(('L{0} {1}' -f (Format-Invariant $xs[$i]), (Format-Invariant $under)))
        }
        [void]$svg.Append(('<path class="a{0}" d="{1}Z"/>' -f ($k + 1), $path.ToString()))
    }
    for ($k = 2; $k -ge 0; $k--) {
        # Its outline, only where the layer has any height: an empty layer draws no line
        $path = New-Object Text.StringBuilder
        $pen = $false
        for ($i = 0; $i -lt $points - 1; $i++) {
            $under0 = if ($k -eq 0) { $base } else { $tops[$i][$k - 1] }
            $under1 = if ($k -eq 0) { $base } else { $tops[$i + 1][$k - 1] }
            $thick = ($under0 - $tops[$i][$k]) -gt 0.01 -or ($under1 - $tops[$i + 1][$k]) -gt 0.01
            if (-not $thick) { $pen = $false; continue }
            if (-not $pen) { [void]$path.Append(('M{0} {1}' -f (Format-Invariant $xs[$i]), (Format-Invariant $tops[$i][$k]))) }
            [void]$path.Append(('L{0} {1}' -f (Format-Invariant $xs[$i + 1]), (Format-Invariant $tops[$i + 1][$k])))
            $pen = $true
        }
        if ($path.Length -gt 0) { [void]$svg.Append(('<path class="ln n{0}" d="{1}"/>' -f ($k + 1), $path.ToString())) }
    }

    $number = 0
    foreach ($bucket in $buckets) {
        $sum = $bucket.Counts[0] + $bucket.Counts[1] + $bucket.Counts[2]
        $text = '{0}{1}: ' -f $what, $bucket.Start.ToString('yyyy-MM-dd', $invariant)
        $text += if ($sum -eq 0) { 'no events' } else { (0..2 | ForEach-Object { '{0:N0} {1}' -f $bucket.Counts[$_], $names[$_] }) -join ', ' }
        [void]$svg.Append(('<g><title>{0}</title><rect class="hit" x="{1}" y="{2}" width="{3}" height="{4}"/></g>' -f (ConvertTo-HtmlText $text), (Format-Invariant ($left + $band * $number)), $top, (Format-Invariant $band), $plotH))
        $number++
    }
    $labels = @(0)
    if ($count -gt 2) { $labels += [int][Math]::Floor(($count - 1) / 2) }
    if ($count -gt 1) { $labels += $count - 1 }
    foreach ($i in $labels) {
        $anchor = if ($i -eq 0) { 'start' } elseif ($i -eq $count - 1) { 'end' } else { 'middle' }
        $x = if ($i -eq 0) { $left } elseif ($i -eq $count - 1) { $width - $right } else { $left + $band * ($i + 0.5) }
        [void]$svg.Append(('<text class="ax" x="{0}" y="{1}" text-anchor="{2}">{3}</text>' -f (Format-Invariant $x), ($height - 6), $anchor, $buckets[$i].Start.ToString('yyyy-MM-dd', $invariant)))
    }
    [void]$svg.Append('</svg></div>')
    return $svg.ToString()
}

function ConvertTo-ColumnSvg {
    # Stacked columns over a few named places (months, for one): -Label is the text under
    # each column, with a second line after a line break; -Value is one list of numbers per
    # column, a number for each series; -Series names the series for the tooltips; -Class is
    # the colour of each. The top of a column is rounded and its foot is square. '' when
    # every value is zero. Pure.
    param([string[]]$Label = @(), [object[]]$Value = @(), [string[]]$Series = @('Count'), [string[]]$Class = @('f1'), [string]$Name = 'Chart')
    $count = [Math]::Min($Label.Count, $Value.Count)
    if ($count -eq 0) { return '' }
    $most = 0.0
    for ($i = 0; $i -lt $count; $i++) {
        $sum = 0.0
        foreach ($part in @($Value[$i])) { $sum += [Math]::Max(0.0, [double]$part) }
        if ($sum -gt $most) { $most = $sum }
    }
    if ($most -le 0) { return '' }
    $scale = Get-ChartScale $most
    $width = 440; $height = 176; $left = 32; $right = 8; $top = 10; $bottom = 36
    $plotW = $width - $left - $right
    $plotH = $height - $top - $bottom
    $band = $plotW / [double]$count
    $barW = [Math]::Max(3.0, [Math]::Min(24.0, $band - 6))
    $base = $top + $plotH
    $svg = New-Object Text.StringBuilder
    [void]$svg.Append(('<div class="colw"><div class="svgw" style="padding-bottom:{3}%"><svg class="col" viewBox="0 0 {0} {1}" role="img" aria-label="{2}">' -f $width, $height, (ConvertTo-HtmlText $Name), (Format-Invariant (100.0 * $height / $width) '0.###')))
    foreach ($mark in @(0, 0.5, 1)) {
        if ($mark -eq 0.5 -and $scale -lt 2) { continue }
        $y = $top + $plotH * (1 - $mark)
        $line = if ($mark -eq 0) { 'bs' } else { 'gr' }
        [void]$svg.Append(('<line class="{3}" x1="{0}" x2="{1}" y1="{2}" y2="{2}"/>' -f $left, ($width - $right), (Format-Invariant $y), $line))
        [void]$svg.Append(('<text class="ax" x="{0}" y="{1}" text-anchor="end">{2:N0}</text>' -f ($left - 6), (Format-Invariant ($y + 4)), ($scale * $mark)))
    }
    for ($i = 0; $i -lt $count; $i++) {
        $parts = @($Value[$i])
        $lines = @(([string]$Label[$i]) -split "`n")
        $x = $left + $band * $i + ($band - $barW) / 2
        $said = New-Object System.Collections.Generic.List[string]
        for ($k = 0; $k -lt $parts.Count; $k++) {
            $said.Add(('{0:N0} {1}' -f [double]$parts[$k], $Series[[Math]::Min($k, $Series.Count - 1)].ToLower()))
        }
        $text = '{0}: {1}' -f ($lines -join ' '), ($said -join ', ')
        [void]$svg.Append(('<g><title>{0}</title><rect class="hit" x="{1}" y="{2}" width="{3}" height="{4}"/>' -f (ConvertTo-HtmlText $text), (Format-Invariant ($left + $band * $i)), $top, (Format-Invariant $band), $plotH))
        # Which part is the top one: only that one gets the rounded end
        $last = -1
        for ($k = 0; $k -lt $parts.Count; $k++) { if ([double]$parts[$k] -gt 0) { $last = $k } }
        $y = $base
        for ($k = 0; $k -lt $parts.Count; $k++) {
            $amount = [double]$parts[$k]
            if ($amount -le 0) { continue }
            $h = [Math]::Max(3.0, $plotH * $amount / $scale)
            $y -= $h
            # Two units of the surface between a part and the one above it
            $draw = if ($k -eq $last) { $h } else { [Math]::Max(1.0, $h - 2) }
            $yTop = if ($k -eq $last) { $y } else { $y + ($h - $draw) }
            $colour = $Class[[Math]::Min($k, $Class.Count - 1)]
            if ($k -eq $last) {
                $r = [Math]::Min(4.0, [Math]::Min($barW / 2, $draw))
                $numbers = @($x, ($yTop + $draw), ($yTop + $r), $yTop, ($x + $r), ($x + $barW - $r), ($x + $barW), ($yTop + $r)) | ForEach-Object { Format-Invariant $_ }
                $d = 'M{0} {1}V{2}Q{0} {3} {4} {3}H{5}Q{6} {3} {6} {7}V{1}Z' -f $numbers
                [void]$svg.Append(('<path class="{0}" d="{1}"/>' -f $colour, $d))
            }
            else {
                [void]$svg.Append(('<rect class="{0}" x="{1}" y="{2}" width="{3}" height="{4}"/>' -f $colour, (Format-Invariant $x), (Format-Invariant $yTop), (Format-Invariant $barW), (Format-Invariant $draw)))
            }
        }
        [void]$svg.Append('</g>')
        $middle = Format-Invariant ($left + $band * ($i + 0.5))
        [void]$svg.Append(('<text class="ax" x="{0}" y="{1}" text-anchor="middle">{2}</text>' -f $middle, ($base + 14), (ConvertTo-HtmlText $lines[0])))
        if ($lines.Count -gt 1) {
            [void]$svg.Append(('<text class="ax" x="{0}" y="{1}" text-anchor="middle">{2}</text>' -f $middle, ($base + 27), (ConvertTo-HtmlText $lines[1])))
        }
    }
    [void]$svg.Append('</svg></div></div>')
    return $svg.ToString()
}

function ConvertFrom-RunTranscript {
    # Turns the PowerShell transcript of a run into the report's log: the transcript's own
    # header and footer and the title banner go, every box becomes a heading with its lines,
    # and the lines are split into one part per step. -Mark gives the colour a line was written
    # in (text -> colour), so the log keeps the colours of the console. Pure.
    param([string[]]$Line = @(), [string[]]$StepName = @(), [hashtable]$Mark = @{})
    $topLeft = [string][char]0x250C
    $midLeft = [string][char]0x251C
    $bottomLeft = [string][char]0x2514
    $side = [string][char]0x2502
    $classOf = @{ Yellow = 'warn'; DarkYellow = 'warn'; Red = 'bad'; Green = 'good'; Cyan = 'head'; Magenta = 'head'; DarkGray = 'dim'; White = 'strong' }
    $sections = New-Object System.Collections.Generic.List[object]
    $current = @{ Title = 'Start'; Lines = (New-Object System.Collections.Generic.List[object]) }
    $sections.Add($current)
    $box = $null
    $blank = $true
    $inHeader = $false
    for ($i = 0; $i -lt $Line.Count; $i++) {
        $text = ([string]$Line[$i]).TrimStart([char]0xFEFF).TrimEnd()
        if ($text -match '^\*{20,}$') {
            if ($inHeader) { $inHeader = $false; continue }
            if ($i + 1 -lt $Line.Count -and ([string]$Line[$i + 1]) -match '^Windows PowerShell transcript (start|end)') { $inHeader = $true; continue }
        }
        if ($inHeader) { continue }
        if ($text -match '^(PS>|>> )?(TerminatingError|CommandInvocation|ParameterBinding)\(' -or $text -match '^Transcript started, output file is ') { continue }
        $trimmed = $text.Trim()

        if ($null -ne $box) {
            if ($trimmed.StartsWith($bottomLeft)) {
                $title = if ($box.Count -gt 0) { [string]$box[0] } else { '' }
                $rest = @(if ($box.Count -gt 1) { $box.GetRange(1, $box.Count - 1) })
                $step = $StepName | Where-Object { $_.ToUpper() -eq $title } | Select-Object -First 1
                if ($step) {
                    $current = @{ Title = [string]$step; Lines = (New-Object System.Collections.Generic.List[object]) }
                    $sections.Add($current)
                }
                elseif ($title -eq 'JOB SUMMARY') {
                    $current = @{ Title = 'Summary'; Lines = (New-Object System.Collections.Generic.List[object]) }
                    $sections.Add($current)
                    foreach ($entry in $rest) { $current.Lines.Add(@{ Text = $entry; Class = '' }) }
                }
                elseif ($title -ne 'WIN-MAINT') {
                    $class = if ($title -match 'WARNING|WHATIF') { 'warn' } elseif ($title -match 'ERROR|RESTART') { 'bad' } elseif ($title -match 'SUCCESS') { 'good' } else { '' }
                    $current.Lines.Add(@{ Text = $title; Class = $class; Box = $rest })
                }
                $box = $null
                $blank = $false
            }
            elseif ($trimmed.StartsWith($side)) { $box.Add($trimmed.Trim($side.ToCharArray()).Trim()) }
            continue
        }
        if ($trimmed.StartsWith($topLeft)) {
            $box = New-Object System.Collections.Generic.List[string]
            continue
        }
        if ($trimmed.StartsWith($midLeft) -or $trimmed.StartsWith($side) -or $trimmed.StartsWith($bottomLeft)) { continue }

        if (-not $trimmed) {
            if (-not $blank -and $current.Lines.Count -gt 0) { $current.Lines.Add(@{ Text = ''; Class = '' }) }
            $blank = $true
            continue
        }
        $blank = $false
        $class = ''
        if ($Mark.ContainsKey($trimmed)) { $class = [string]$classOf[[string]$Mark[$trimmed]] }
        elseif ($trimmed -match '^What if:') { $class = 'what' }
        elseif ($trimmed -match '^WARNING:') { $class = 'warn' }
        elseif ($trimmed -match '^(Error|ERROR):') { $class = 'bad' }
        elseif ($trimmed.StartsWith('> ')) { $class = 'dim' }
        elseif ($current.Title -eq 'Summary') {
            foreach ($name in $StepName) {
                if ($trimmed -match ('^' + [regex]::Escape($name) + '\s+(OK|Warning|Failed|Skipped)\b')) {
                    $class = @{ OK = 'good'; Warning = 'warn'; Failed = 'bad'; Skipped = 'dim' }[$Matches[1]]
                }
            }
        }
        $current.Lines.Add(@{ Text = $text; Class = $class })
    }
    foreach ($section in $sections) {
        while ($section.Lines.Count -gt 0 -and -not $section.Lines[$section.Lines.Count - 1].Text -and -not $section.Lines[$section.Lines.Count - 1].Box) {
            $section.Lines.RemoveAt($section.Lines.Count - 1)
        }
    }
    return @($sections | Where-Object { $_.Lines.Count -gt 0 -or $StepName -contains $_.Title })
}

function Get-ProblemGuideKey {
    # Which guide explains a problem of the run, from the step it happened in and its text. Pure.
    param([string]$Step, [string]$Text)
    $code = ''
    if ($Text -match '0x([0-9A-Fa-f]{8})') { $code = $Matches[1].ToUpper() }
    if ($Step -eq 'Windows Update') {
        if ($Text -match 'cannot work') { return 'p:update.broken' }
        if ($code) { return 'p:update.' + (Get-UpdateErrorKind ('0x' + $code)).ToLower() }
        return 'p:step.update'
    }
    if ($Step -eq 'Component store repair') {
        if ($code -eq '800F081F') { return 'p:dism.sourcemissing' }
        if ($code -in '800F0906', '800F0907') { return 'p:dism.sourcedownload' }
        if ($code -eq '800F0954') { return 'p:dism.wsus' }
        if ($code -in '80073712', '800F0831', '8007370D', '80073701', '800736B3', '8007371B') { return 'p:dism.storecorrupt' }
        if ($Text -match 'restart is already pending') { return 'p:repair.pending' }
        if ($Text -match 'Not enough free space') { return 'p:image.space' }
        if ($Text -match 'does not fit this machine') { return 'p:image.misfit' }
        if ($Text -match 'hash check|Download incomplete|in the share|could not be unpacked|no longer leads to an ISO|download') { return 'p:image.download' }
        if ($Text -match 'SFC|System File Checker') { return 'p:sfc.unrepaired' }
        return 'p:step.repair'
    }
    if ($Step -eq 'Volume check') {
        if ($Text -match 'could not be checked') { return 'p:volume.notchecked' }
        if ($Text -match 'error|corrupt|repair needed') { return 'p:volume.errors' }
        return 'p:step.volume'
    }
    if ($Step -eq 'Cleanup') { return 'p:step.cleanup' }
    if ($Step -eq 'Disk Cleanup') { return 'p:step.cleanmgr' }
    if ($Step -eq 'Report') { return 'p:step.report' }
    return 'p:step.other'
}

function Get-MachineFinding {
    # What the collected facts say needs a look, as problems for the report. -Facts is the plain
    # data the Report step gathered (see Get-ReportInventory). Pure.
    param([hashtable]$Facts, [bool]$WillRestart = $false)
    $found = New-Object System.Collections.Generic.List[object]
    if (-not $Facts) { return @() }
    $add = {
        param($severity, $title, $detail, $guide)
        $found.Add([pscustomobject]@{ Severity = $severity; Title = $title; Where = 'This machine'; Details = @($detail); Guide = $guide; Step = '' })
    }
    foreach ($volume in @($Facts.Volumes)) {
        if (-not $volume -or -not $volume.Drive -or [double]$volume.Size -lt 1GB) { continue }
        $share = [double]$volume.Free / [double]$volume.Size
        $detail = '{0} free of {1} ({2:P1}).' -f (Format-Size $volume.Free), (Format-Size $volume.Size), $share
        if ($share -lt 0.05) { & $add 'Critical' ('Drive {0} is almost full' -f $volume.Drive) $detail 'p:find.diskspace' }
        elseif ($share -lt 0.10) { & $add 'Warning' ('Drive {0} is low on free space' -f $volume.Drive) $detail 'p:find.diskspace' }
        if ($volume.Dirty) { & $add 'Warning' ('Drive {0} is marked as needing a check' -f $volume.Drive) 'Windows set the dirty mark on this volume.' 'p:find.dirty' }
    }
    foreach ($disk in @($Facts.Disks)) {
        if (-not $disk) { continue }
        $why = @()
        $severity = 'Warning'
        if ($disk.Health -and $disk.Health -notin 'Healthy', 'OK') { $why += 'Windows rates its health as {0}' -f $disk.Health; $severity = 'Critical' }
        if ($disk.Predict) { $why += 'its self-check (SMART) predicts a failure'; $severity = 'Critical' }
        if ($null -ne $disk.Wear -and [double]$disk.Wear -ge 90) { $why += '{0}% of its rated life is used up' -f $disk.Wear }
        if ($null -ne $disk.Temperature -and [double]$disk.Temperature -ge 60) { $why += 'it is {0} degrees Celsius' -f $disk.Temperature }
        if ([double]$disk.ReadErrors + [double]$disk.WriteErrors -gt 0) { $why += '{0} read and {1} write error(s) it could not correct' -f $disk.ReadErrors, $disk.WriteErrors }
        if ($why) { & $add $severity ('Disk "{0}" needs attention' -f $disk.Name) (($why -join '; ') + '.') 'p:find.diskhealth' }
    }
    if (@($Facts.PendingRestart).Count -gt 0 -and -not $WillRestart) {
        & $add 'Note' 'Windows is waiting for a restart' ('Waiting: {0}.' -f (@($Facts.PendingRestart) -join ', ')) 'p:find.restart'
    }
    $devices = @($Facts.ProblemDevices | Where-Object { $_ -and [int]$_.Code -ne 22 })
    foreach ($device in ($devices | Select-Object -First 6)) {
        & $add 'Warning' ('Device not working: {0}' -f $device.Name) ('Code {0}: {1}' -f $device.Code, $device.Meaning) 'p:find.device'
    }
    if ($devices.Count -gt 6) { & $add 'Warning' ('{0} more devices are not working' -f ($devices.Count - 6)) 'The Machine section lists every device with a problem.' 'p:find.device' }
    if ($Facts.DefenderRealtime -eq $false -and @($Facts.OtherAntivirus).Count -eq 0) {
        & $add 'Error' 'No antivirus protection is active' 'Microsoft Defender real-time protection is off and no other antivirus product is registered.' 'p:find.defender'
    }
    if ($Facts.DefenderRealtime -eq $true -and $null -ne $Facts.SignatureAgeDays -and [double]$Facts.SignatureAgeDays -gt 7) {
        & $add 'Warning' 'Defender definitions are out of date' ('The definitions are {0:N0} days old.' -f $Facts.SignatureAgeDays) 'p:find.signatures'
    }
    if (@($Facts.FirewallOff).Count -gt 0) {
        & $add 'Warning' 'Windows Firewall is switched off' ('Off for: {0}.' -f (@($Facts.FirewallOff) -join ', ')) 'p:find.firewall'
    }
    if ($Facts.Activated -eq $false) { & $add 'Warning' 'Windows is not activated' ([string]$Facts.ActivationText) 'p:find.activation' }
    if ($null -ne $Facts.UptimeDays -and [double]$Facts.UptimeDays -gt 30 -and -not $WillRestart) {
        & $add 'Note' 'The machine has not been restarted for a long time' ('Running for {0:N0} days.' -f $Facts.UptimeDays) 'p:find.uptime'
    }
    if ($null -ne $Facts.MemoryPercent -and [double]$Facts.MemoryPercent -ge 90) {
        & $add 'Warning' 'Memory is almost full' ('{0:N0}% of memory was in use when the report was made.' -f $Facts.MemoryPercent) 'p:find.memory'
    }
    if ($null -ne $Facts.BatteryHealth -and [double]$Facts.BatteryHealth -lt 60) {
        & $add 'Note' 'The battery is worn out' ('It holds {0:N0}% of what it held when new.' -f $Facts.BatteryHealth) 'p:find.battery'
    }
    if ($null -ne $Facts.LastUpdateDays -and [double]$Facts.LastUpdateDays -gt 60) {
        & $add 'Warning' 'No update has been installed for a long time' ('The newest installed update is {0:N0} days old.' -f $Facts.LastUpdateDays) 'p:find.updatesold'
    }
    if ($Facts.UacOn -eq $false) { & $add 'Note' 'User Account Control is off' 'EnableLUA is 0.' 'p:find.uac' }
    if ($Facts.Smb1 -eq $true) { & $add 'Warning' 'The old SMB 1 file sharing protocol is on' 'This machine still accepts SMB 1 connections.' 'p:find.smb1' }
    if ($Facts.AutoLogon) { & $add 'Note' 'Windows signs in automatically' ('Automatic sign-in is on for {0}.' -f $Facts.AutoLogon) 'p:find.autologon' }
    if ($Facts.SecureBoot -eq $false -and $Facts.Firmware -eq 'UEFI') { & $add 'Note' 'Secure Boot is off' 'The firmware is UEFI, with Secure Boot switched off.' 'p:find.secureboot' }
    if (@($Facts.StoppedServices).Count -gt 0) {
        & $add 'Warning' 'Services that should be running are stopped' ('Stopped with an error: {0}.' -f (@($Facts.StoppedServices) -join ', ')) 'p:find.services'
    }
    if ($Facts.Portable -and $Facts.BitLockerSystem -eq $false) {
        & $add 'Note' 'The Windows drive of this portable computer is not encrypted' 'BitLocker protection is off for the Windows drive.' 'p:find.bitlocker'
    }
    if ($Facts.TimeSource -match 'Local CMOS Clock|Free-running System Clock') {
        & $add 'Note' 'The clock is not synchronised with a time server' ('Clock source: {0}.' -f $Facts.TimeSource) 'p:find.timesource'
    }
    return $found.ToArray()
}

function Get-ReportProblem {
    # Everything that needs a look, most serious first: steps that failed or ended with a
    # warning, warnings raised during a step, findings about the machine, and serious events
    # of the last 30 days. Each has Severity, Title, Where, Details and Guide. Pure.
    param([object[]]$Steps = @(), [object[]]$Raised = @(), [object[]]$Findings = @(), [object[]]$EventGroups = @(), $Guides, [datetime]$Now = (Get-Date))
    $list = New-Object System.Collections.Generic.List[object]
    $byKey = @{}
    $place = {
        param($severity, $step, $state, $text)
        $guide = Get-ProblemGuideKey -Step $step -Text $text
        $key = $step + '|' + $guide
        if ($byKey.ContainsKey($key)) {
            $problem = $byKey[$key]
            if ($text -and $problem.Details -notcontains $text) { $problem.Details = @($problem.Details) + $text }
            if ($severity -eq 'Error') { $problem.Severity = 'Error' }
            return
        }
        $title = if ($Guides -and $Guides.ContainsKey($guide) -and $guide -notlike 'p:step.*') { $Guides[$guide].Title }
        elseif ($state -eq 'failed') { '{0} failed' -f $step }
        else { '{0} finished with a warning' -f $step }
        $problem = [pscustomobject]@{ Severity = $severity; Title = $title; Where = ('Step: {0}' -f $step); Details = @($text | Where-Object { $_ }); Guide = $guide; Step = $step }
        $byKey[$key] = $problem
        $list.Add($problem)
    }
    foreach ($item in $Raised) { if ($item) { & $place ([string]$item.Severity) ([string]$item.Step) '' ([string]$item.Text) } }
    foreach ($step in $Steps) {
        if (-not $step -or $step.Status -notin 'Failed', 'Warning') { continue }
        $state = ([string]$step.Status).ToLower()
        $note = [string]$step.Note
        $same = @($list | Where-Object { $_.Step -eq $step.Step })
        if ($same.Count -gt 0 -and (Get-ProblemGuideKey -Step $step.Step -Text $note) -like 'p:step.*') {
            # The step's own result says nothing the warnings raised during it did not
            if ($note -and $same[0].Details -notcontains $note) { $same[0].Details = @($same[0].Details) + $note }
            if ($state -eq 'failed') { $same[0].Severity = 'Error' }
        }
        else { & $place $(if ($state -eq 'failed') { 'Error' } else { 'Warning' }) ([string]$step.Step) $state $note }
        foreach ($problem in @($list | Where-Object { $_.Step -eq $step.Step })) { $problem.Where = 'Step: {0} ({1})' -f $step.Step, $state }
    }
    foreach ($finding in $Findings) { if ($finding) { $list.Add($finding) } }
    $rank = @{ Critical = 0; Error = 1; Warning = 2; Note = 3 }
    $promoted = 0
    $byGuide = @{}
    foreach ($group in $EventGroups) {
        if (-not $group -or -not $Guides) { continue }
        $guide = Get-EventGuide $Guides $group.Provider $group.Id
        if (-not $guide -or $guide.Flag -ne 'promote' -or $group.Last -lt $Now.AddDays(-30)) { continue }
        $severity = @{ 1 = 'Critical'; 2 = 'Error'; 3 = 'Warning' }[[int]$group.Level]
        $happened = '{0} {1}: happened {2:N0} time(s), last on {3}.' -f $group.Provider, $group.Id, $group.Count, (Format-ReportDate $group.Last)
        if ($byGuide.ContainsKey($guide.Key)) {
            # A second kind of event with the same explanation joins the card of the first
            $problem = $byGuide[$guide.Key]
            $problem.Details = @($problem.Details) + $happened + [string]$group.Message
            $problem.Where += ', {0} {1}' -f $group.Provider, $group.Id
            if ($rank[$severity] -lt $rank[[string]$problem.Severity]) { $problem.Severity = $severity }
            continue
        }
        if ($promoted -ge 10) { continue }
        $promoted++
        $problem = [pscustomobject]@{
            Severity = $severity; Title = $guide.Title
            Where    = 'Event log: {0}, {1} {2}' -f $group.Log, $group.Provider, $group.Id
            Details  = @($happened, [string]$group.Message)
            Guide    = $guide.Key; Step = ''
        }
        $byGuide[$guide.Key] = $problem
        $list.Add($problem)
    }
    $order = 0
    return @($list | ForEach-Object { $order++; [pscustomobject]@{ Rank = $rank[[string]$_.Severity]; Order = $order; Item = $_ } } |
            Sort-Object Rank, Order | ForEach-Object { $_.Item })
}

function ConvertTo-ReportGuideHtml {
    # The body of a problem: what happened, what it means, what to do (commands in copy boxes)
    # and the Ask AI row. The element around it carries class "case" and data-title.
    param($Report, [string[]]$Detail = @(), $Guide, [string]$Search = '')
    $html = New-Object Text.StringBuilder
    $tips = @{}
    foreach ($key in 'What', 'Means', 'Todo', 'Ask') { $tips[$key] = ConvertTo-HtmlText (Get-ReportLabel $Report 'Case' $key).Tip }
    $lines = @($Detail | Where-Object { $_ -and $_.Trim() })
    if ($lines.Count -gt 0) {
        [void]$html.Append(('<h4 title="{0}">What happened</h4><pre class="msg">{1}</pre>' -f $tips['What'], (ConvertTo-HtmlText ($lines -join "`n"))))
    }
    if ($Guide) {
        [void]$html.Append(('<h4 title="{0}">What it means</h4><p class="means">{1}</p>' -f $tips['Means'], (ConvertTo-HtmlText $Guide.Text)))
        if ($Guide.Steps.Count -gt 0) {
            [void]$html.Append(('<h4 title="{0}">What to do</h4><ol class="todo">' -f $tips['Todo']))
            foreach ($step in $Guide.Steps) {
                [void]$html.Append('<li>' + (ConvertTo-HtmlText $step.Text))
                foreach ($command in $step.Commands) {
                    $shell = $ReportShells[$command.Shell]
                    [void]$html.Append(('<div class="cmd"><span class="sh" title="{0}">{1}</span><code>{2}</code><button type="button" class="copy" title="Copy this command to the clipboard.">Copy</button></div>' -f (ConvertTo-HtmlText $shell[1]), $shell[0], (ConvertTo-HtmlText $command.Text)))
                }
                [void]$html.Append('</li>')
            }
            [void]$html.Append('</ol>')
        }
    }
    [void]$html.Append(('<div class="ai"><span class="ail" title="{0}">Ask AI</span>' -f $tips['Ask']))
    foreach ($assistant in $ReportAssistants) {
        [void]$html.Append(('<a class="aib" data-u="{0}" href="{1}" target="_blank" rel="noopener noreferrer" title="Opens {2} in the browser with a question about this problem. Names are taken out first.">{2}</a>' -f (ConvertTo-HtmlText $assistant.Url), $assistant.Home, $assistant.Name))
    }
    if ($Search) {
        [void]$html.Append(('<a class="web" href="https://www.bing.com/search?q={0}" target="_blank" rel="noopener noreferrer" title="Searches the web for this problem.">Search the web</a>' -f [uri]::EscapeDataString($Search)))
        [void]$html.Append(('<a class="web" href="https://learn.microsoft.com/en-us/search/?terms={0}" target="_blank" rel="noopener noreferrer" title="Searches Microsoft&#39;s own documentation for this problem.">Microsoft Learn</a>' -f [uri]::EscapeDataString($Search)))
    }
    [void]$html.Append('<button type="button" class="copyp" title="Copies the question, to paste into any AI assistant.">Copy the question</button><button type="button" class="showp" title="Shows exactly what would be sent.">Show the question</button><pre class="prompt"></pre></div>')
    return $html.ToString()
}

function Get-ReportGlyph {
    # The picture of a part of the page, in the coloured square in front of its heading. Pure.
    param([string]$Name)
    return ('<span class="chip"><svg xmlns:xlink="http://www.w3.org/1999/xlink" aria-hidden="true"><use xlink:href="#g-{0}"/></svg></span>' -f $Name)
}

function ConvertTo-ReportTileHtml {
    # One tile: a headline figure with its name above it and a line of detail under it. The
    # name and the tooltip are the catalog's (-Section and -Key). -Tone is the tile's colour:
    # ok, warn, bad, crit, info, aqua, violet or orange. -Small is for a value that is a text
    # and not a figure. Pure.
    param($Report, [string]$Section, [string]$Key, [string]$Value, [string]$Sub = '', [string]$Icon = '', [string]$Tone = '', [string]$Label = '', [switch]$Wide, [switch]$Small)
    $entry = Get-ReportLabel $Report $Section $Key
    if (-not $Label) { $Label = [string]$entry.Label }
    $class = 'tile'
    if ($Wide) { $class += ' wide' }
    if ($Small) { $class += ' sm' }
    if ($Tone) { $class += ' o-' + $Tone }
    $mark = if ($Icon) { Get-ReportIcon $Icon } else { '' }
    return ('<div class="{0}" title="{1}"><div class="k">{2}</div><div class="v">{3}{4}</div><div class="s">{5}</div></div>' -f $class, (ConvertTo-HtmlText $entry.Tip), (ConvertTo-HtmlText $Label), $mark, (ConvertTo-HtmlText $Value), (ConvertTo-HtmlText $Sub))
}

function ConvertTo-ReportKeyHtml {
    # The legend of a chart: a square in the colour of each series, and its name. Pure.
    param([string[]]$Name = @(), [string[]]$Class = @())
    if ($Name.Count -eq 0) { return '' }
    $html = '<p class="key">'
    for ($i = 0; $i -lt $Name.Count; $i++) {
        $html += '<span><i class="sq {0}"></i>{1}</span>' -f $Class[[Math]::Min($i, $Class.Count - 1)], (ConvertTo-HtmlText $Name[$i])
    }
    return $html + '</p>'
}

function ConvertTo-ReportChartHtml {
    # A chart in its frame, under the title and with the description the catalog has for it
    # in [Charts]. -Caption is the line under the title. '' when there is no chart. Pure.
    param($Report, [string]$Key, [string]$Body, [string]$Caption = '', [string]$Size = '')
    if (-not $Body) { return '' }
    $label = Get-ReportLabel $Report 'Charts' $Key
    return (ConvertTo-ReportPanelHtml -Title $label.Label -Tip $label.Tip -Caption $Caption -Body $Body -Size $Size)
}

function ConvertTo-MachineOverviewHtml {
    # The first tab of the Machine section: the machine in a few tiles, and charts of its
    # load, its protection, its services, its biggest processes, its programs and its updates.
    # Everything comes from the inventory's own fields and tables, so the figures are the ones
    # the other tabs show. '' when the inventory has none of it. Pure.
    param($Report)
    $inventory = $Report.Inventory
    if (-not $inventory) { return '' }
    $invariant = [Globalization.CultureInfo]::InvariantCulture
    $field = {
        param($section, $key)
        if ($inventory.Fields -and $inventory.Fields.Contains($section) -and $inventory.Fields[$section].Contains($key)) { return ([string]$inventory.Fields[$section][$key]).Trim() }
        return ''
    }
    $table = {
        param($name)
        if ($inventory.Tables -and $inventory.Tables.Contains($name)) { return @($inventory.Tables[$name] | Where-Object { $_ }) }
        return @()
    }
    $cell = { param($row, $key) if ($row.Contains($key)) { return ([string]$row[$key]).Trim() }; return '' }

    # --- Tiles
    $tiles = New-Object Text.StringBuilder
    $maker = & $field 'System' 'Manufacturer'
    $model = & $field 'System' 'Model'
    $computer = if ($model) { $model } else { $maker }
    if ($computer) {
        # The maker goes under the model, unless the model begins with the maker's name anyway.
        # A serial number as long as a virtual machine's stays on the Hardware tab.
        $under = New-Object System.Collections.Generic.List[string]
        if ($model -and $maker -and -not $model.StartsWith(($maker -split '\s+')[0], [StringComparison]::OrdinalIgnoreCase)) { $under.Add($maker) }
        $serial = & $field 'System' 'Serial'
        if ($serial -and $serial.Length -le 24) { $under.Add('serial number ' + $serial) }
        [void]$tiles.Append((ConvertTo-ReportTileHtml $Report 'System' 'Model' $computer -Sub ($under -join ', ') -Tone 'violet' -Label 'Computer' -Small))
    }
    $product = & $field 'Windows' 'Caption'
    if ($product) {
        $detail = @($(if (& $field 'Windows' 'Release') { 'Release ' + (& $field 'Windows' 'Release') }), $(if (& $field 'Windows' 'Build') { 'build ' + (& $field 'Windows' 'Build') }), (& $field 'Windows' 'Architecture')) | Where-Object { $_ }
        [void]$tiles.Append((ConvertTo-ReportTileHtml $Report 'Windows' 'Caption' $product -Sub ($detail -join ', ') -Tone 'info' -Label 'Windows' -Small))
    }
    $processors = @(& $table 'Processors')
    if ($processors.Count -gt 0) {
        $name = & $cell $processors[0] 'Name'
        if ($processors.Count -gt 1) { $name = '{0} x {1}' -f $processors.Count, $name }
        # The cores and threads of all of them together
        $cores = 0
        $threads = 0
        foreach ($processor in $processors) {
            $count = 0
            if ([int]::TryParse((& $cell $processor 'Cores'), [ref]$count)) { $cores += $count }
            if ([int]::TryParse((& $cell $processor 'Threads'), [ref]$count)) { $threads += $count }
        }
        $detail = @($(if ($cores -gt 0) { '{0} core{1}' -f $cores, $(if ($cores -eq 1) { '' } else { 's' }) }), $(if ($threads -gt 0) { '{0} thread{1}' -f $threads, $(if ($threads -eq 1) { '' } else { 's' }) })) | Where-Object { $_ }
        if ($name) { [void]$tiles.Append((ConvertTo-ReportTileHtml $Report 'Processors' 'Name' $name -Sub ($detail -join ', ') -Tone 'orange' -Small)) }
    }
    $memory = & $field 'Memory' 'Installed'
    if ($memory) {
        $inUse = & $field 'Memory' 'InUse'
        [void]$tiles.Append((ConvertTo-ReportTileHtml $Report 'Memory' 'Installed' $memory -Sub $(if ($inUse) { $inUse + ' in use' } else { '' }) -Tone 'aqua' -Label 'Memory'))
    }
    $uptime = & $field 'Windows' 'Uptime'
    if ($uptime) {
        $boot = & $field 'Windows' 'LastBoot'
        [void]$tiles.Append((ConvertTo-ReportTileHtml $Report 'Windows' 'Uptime' $uptime -Sub $(if ($boot) { 'since ' + $boot } else { '' }) -Tone 'violet'))
    }
    $lastUpdate = & $field 'Updates' 'LastInstall'
    if ($lastUpdate) {
        $installed = & $field 'Updates' 'Hotfixes'
        [void]$tiles.Append((ConvertTo-ReportTileHtml $Report 'Updates' 'LastInstall' $lastUpdate -Sub $(if ($installed) { $installed + ' updates installed' } else { '' }) -Tone 'info' -Label 'Last update'))
    }

    $charts = New-Object Text.StringBuilder

    # --- Protection: the settings that matter, each with its state in its colour
    $checks = New-Object Text.StringBuilder
    foreach ($pair in @(@('Security', 'Defender'), @('Security', 'Firewall'), @('Security', 'Uac'), @('Security', 'Tamper'), @('Security', 'BitLocker'), @('Security', 'Smb1'),
            @('Security', 'AutoLogon'), @('Security', 'RemoteDesktop'), @('System', 'SecureBoot'), @('System', 'Tpm'), @('Windows', 'Activation'), @('Windows', 'PendingRestart'))) {
        $text = & $field $pair[0] $pair[1]
        if (-not $text) { continue }
        $label = Get-ReportLabel $Report $pair[0] $pair[1]
        [void]$checks.Append(('<div class="ck" title="{0}"><span class="cn">{1}</span><span>{2}</span></div>' -f (ConvertTo-HtmlText $label.Tip), (ConvertTo-HtmlText $label.Label), (ConvertTo-ReportValueHtml $Report $pair[0] $pair[1] $text)))
    }
    if ($checks.Length -gt 0) {
        [void]$charts.Append((ConvertTo-ReportChartHtml $Report 'Protection' ('<div class="cks">' + $checks.ToString() + '</div>') -Caption 'Green is as it should be; yellow and red need a look; grey is switched off or not there.' -Size 'w3'))
    }

    # --- Load: the processor, the memory and the committed memory as shares of the whole
    $loads = New-Object System.Collections.Generic.List[object]
    $sources = @(@('Performance', 'Cpu'), @('Performance', 'Memory'))
    if (-not (& $field 'Performance' 'Memory')) { $sources = @(@('Performance', 'Cpu'), @('Memory', 'InUse')) }
    foreach ($pair in $sources) {
        $text = & $field $pair[0] $pair[1]
        $number = ConvertFrom-ReportNumber $text
        if ($null -eq $number) { continue }
        $share = [Math]::Max(0.0, [Math]::Min(100.0, [double]$number))
        $label = Get-ReportLabel $Report $pair[0] $pair[1]
        $item = @{ Name = [string]$label.Label; Value = $share; Text = $text; Tip = ('{0}: {1}. {2}' -f $label.Label, $text, $label.Tip)
            Tone = $(if ($share -ge 95) { 'full' } elseif ($share -ge 80) { 'low' } else { '' })
        }
        $loads.Add($item)
    }
    $commit = [regex]::Match((& $field 'Memory' 'Commit'), '^(.+?) of (.+)$')
    if ($commit.Success) {
        $used = ConvertFrom-ReportNumber $commit.Groups[1].Value
        $limit = ConvertFrom-ReportNumber $commit.Groups[2].Value
        if ($null -ne $used -and $null -ne $limit -and [double]$limit -gt 0) {
            $share = [Math]::Max(0.0, [Math]::Min(100.0, 100.0 * [double]$used / [double]$limit))
            $label = Get-ReportLabel $Report 'Memory' 'Commit'
            $item = @{ Name = [string]$label.Label; Value = $share; Text = ('{0:N0}%' -f $share); Tip = ('{0}: {1}. {2}' -f $label.Label, $commit.Value, $label.Tip)
                Tone = $(if ($share -ge 95) { 'full' } elseif ($share -ge 80) { 'low' } else { '' })
            }
            $loads.Add($item)
        }
    }
    if ($loads.Count -gt 0) {
        [void]$charts.Append((ConvertTo-ReportChartHtml $Report 'Load' (ConvertTo-BarListHtml -Item $loads.ToArray() -Max 100 -Meter) -Caption 'Share in use when the report was made.'))
    }

    # --- Services
    $items = New-Object System.Collections.Generic.List[object]
    foreach ($key in 'Running', 'Stopped', 'AutoStopped') {
        $text = & $field 'Services' $key
        $number = ConvertFrom-ReportNumber $text
        if ($null -eq $number) { continue }
        $label = Get-ReportLabel $Report 'Services' $key
        $item = @{ Name = [string]$label.Label; Value = [double]$number; Text = $text; Tip = ('{0}: {1}. {2}' -f $label.Label, $text, $label.Tip) }
        $items.Add($item)
    }
    if ($items.Count -gt 0) {
        [void]$charts.Append((ConvertTo-ReportChartHtml $Report 'Services' (ConvertTo-BarListHtml -Item $items.ToArray() -Class 'f5') -Caption 'Number of services.'))
    }

    # --- Updates in each of the last twelve months: from Windows Update's history, or from
    #     the list of installed updates where there is no history
    $last = New-Object datetime(([datetime]$Report.Ended).Year, ([datetime]$Report.Ended).Month, 1)
    $perMonth = @{}
    $months = @(11..0 | ForEach-Object { $last.AddMonths(-$_) })
    foreach ($month in $months) { $perMonth[$month.ToString('yyyy-MM', $invariant)] = @(0, 0) }
    $history = @(& $table 'UpdateHistory')
    $series = @('Installed', 'Failed')
    foreach ($row in $history) {
        $date = & $cell $row 'Date'
        if ($date.Length -lt 7 -or -not $perMonth.ContainsKey($date.Substring(0, 7))) { continue }
        $result = & $cell $row 'Result'
        if ($result -match '^Failed') { $perMonth[$date.Substring(0, 7)][1]++ }
        elseif ($result -match '^Succeeded') { $perMonth[$date.Substring(0, 7)][0]++ }
    }
    if ($history.Count -eq 0) {
        $series = @('Installed')
        foreach ($row in @(& $table 'Hotfixes')) {
            $date = & $cell $row 'Installed'
            if ($date.Length -ge 7 -and $perMonth.ContainsKey($date.Substring(0, 7))) { $perMonth[$date.Substring(0, 7)][0]++ }
        }
    }
    $labels = New-Object System.Collections.Generic.List[string]
    $values = New-Object System.Collections.Generic.List[object]
    foreach ($month in $months) {
        $text = $month.ToString('MMM', $invariant)
        if ($labels.Count -eq 0 -or $month.Month -eq 1) { $text += "`n" + $month.ToString('yyyy', $invariant) }
        $labels.Add($text)
        $pair = $perMonth[$month.ToString('yyyy-MM', $invariant)]
        if ($series.Count -eq 1) { $pair = @($pair[0]) }
        $values.Add($pair)
    }
    $columns = ConvertTo-ColumnSvg -Label $labels.ToArray() -Value $values.ToArray() -Series $series -Class 'f1', 'fe1' -Name 'Updates per month'
    if ($columns) {
        if ($series.Count -gt 1) { $columns += ConvertTo-ReportKeyHtml -Name $series -Class 'f1', 'fe1' }
        [void]$charts.Append((ConvertTo-ReportChartHtml $Report 'UpdateMonths' $columns -Caption 'Updates in each of the last twelve months.'))
    }

    # --- The processes that hold the most memory
    $items = New-Object System.Collections.Generic.List[object]
    foreach ($row in @(& $table 'Processes')) {
        $bytes = ConvertFrom-ReportNumber (& $cell $row 'Memory')
        if ($null -eq $bytes -or [double]$bytes -le 0) { continue }
        $name = & $cell $row 'Name'
        $who = & $cell $row 'Company'
        $item = @{ Name = $name; Value = [double]$bytes; Text = (& $cell $row 'Memory')
            Tip = ('{0} (process {1}): {2} of memory{3}' -f $name, (& $cell $row 'Id'), (& $cell $row 'Memory'), $(if ($who) { ', from ' + $who } else { '' }))
        }
        $items.Add($item)
    }
    if ($items.Count -gt 0) {
        $top = @($items.ToArray() | Sort-Object @{ Expression = { [double]$_.Value }; Descending = $true }, @{ Expression = { [string]$_.Name } } | Select-Object -First 8)
        [void]$charts.Append((ConvertTo-ReportChartHtml $Report 'Processes' (ConvertTo-BarListHtml -Item $top -Class 'f1') -Caption 'Memory in use, the biggest first.'))
    }

    # --- Who made the installed programs
    $perPublisher = @{}
    $programs = @(& $table 'Software')
    foreach ($row in $programs) {
        $who = & $cell $row 'Publisher'
        if (-not $who) { $who = '(no publisher given)' }
        $perPublisher[$who] = 1 + [int]$perPublisher[$who]
    }
    if ($perPublisher.Count -gt 0) {
        $ranked = @($perPublisher.Keys | Sort-Object @{ Expression = { [int]$perPublisher[$_] }; Descending = $true }, @{ Expression = { [string]$_ } })
        $items = New-Object System.Collections.Generic.List[object]
        foreach ($who in ($ranked | Select-Object -First 8)) {
            $item = @{ Name = [string]$who; Value = [double]$perPublisher[$who]; Text = ('{0:N0}' -f $perPublisher[$who]); Tip = ('{0}: {1:N0} of {2:N0} programs' -f $who, $perPublisher[$who], $programs.Count) }
            $items.Add($item)
        }
        if ($ranked.Count -gt 8) {
            $rest = 0
            foreach ($who in ($ranked | Select-Object -Skip 8)) { $rest += [int]$perPublisher[$who] }
            $item = @{ Name = ('{0:N0} other publishers' -f ($ranked.Count - 8)); Value = [double]$rest; Text = ('{0:N0}' -f $rest); Class = 'fo'; Tip = ('{0:N0} other publishers: {1:N0} of {2:N0} programs' -f ($ranked.Count - 8), $rest, $programs.Count) }
            $items.Add($item)
        }
        [void]$charts.Append((ConvertTo-ReportChartHtml $Report 'Publishers' (ConvertTo-BarListHtml -Item $items.ToArray() -Class 'f3') -Caption ('Number of programs, of {0:N0} installed.' -f $programs.Count)))
    }

    $html = ''
    if ($tiles.Length -gt 0) { $html += '<div class="tiles">' + $tiles.ToString() + '</div>' }
    if ($charts.Length -gt 0) { $html += '<div class="grid">' + $charts.ToString() + '</div>' }
    return $html
}

function ConvertTo-ReportHtml {
    # The whole report as one HTML document, from the data in -Report (see Write-RunReport for
    # what it holds). Pure: the same data gives the same page on any system.
    param([hashtable]$Report)
    $h = New-Object Text.StringBuilder
    $e = { param($text) ConvertTo-HtmlText $text }
    $tipOf = { param($section, $key) ConvertTo-HtmlText (Get-ReportLabel $Report $section $key).Tip }
    $groupTip = { param($name) if ($Report.Catalog.ContainsKey($name)) { ConvertTo-HtmlText $Report.Catalog[$name].Tip } else { '' } }
    $invariant = [Globalization.CultureInfo]::InvariantCulture
    $steps = @($Report.Steps)
    $problems = @($Report.Problems)
    $ran = @($steps | Where-Object { $_.Status -ne 'Skipped' })
    $okSteps = @($ran | Where-Object { $_.Status -eq 'OK' })
    $failed = @($steps | Where-Object { $_.Status -eq 'Failed' })
    $serious = @($problems | Where-Object { $_.Severity -in 'Critical', 'Error' })
    $warnings = @($problems | Where-Object { $_.Severity -eq 'Warning' })
    $notes = @($problems | Where-Object { $_.Severity -eq 'Note' })
    if ($failed.Count -gt 0 -or $serious.Count -gt 0) { $result = 'Needs attention'; $resultIcon = 'crit' }
    elseif ($warnings.Count -gt 0 -or @($steps | Where-Object { $_.Status -eq 'Warning' }).Count -gt 0) { $result = 'Finished with warnings'; $resultIcon = 'warn' }
    else { $result = 'All good'; $resultIcon = 'ok' }
    if ($Report.Preview) { $result += ' (preview)' }
    $started = Format-ReportDate $Report.Started
    $title = 'Win-Maint report - {0} - {1}' -f $Report.Computer, $started

    [void]$h.Append("<!DOCTYPE html>`n<!-- saved from url=(0016)http://localhost -->`n<html lang=`"en`">`n<head>`n<meta charset=`"utf-8`" />`n<meta http-equiv=`"X-UA-Compatible`" content=`"IE=edge`" />`n")
    [void]$h.Append("<meta name=`"viewport`" content=`"width=device-width, initial-scale=1`" />`n")
    [void]$h.Append(('<title>{0}</title>' -f (& $e $title)) + "`n<style>/*<![CDATA[*/`n" + $ReportStyle + "`n/*]]>*/</style>`n")
    # The dark colours, switched off until the reader asks for them, and the one line that
    # applies a choice the browser has kept before anything is drawn
    [void]$h.Append("<style id=`"wm-dark`" media=`"not all`">/*<![CDATA[*/`n" + $ReportStyleDark + "/*]]>*/</style>`n")
    [void]$h.Append("<script>//<![CDATA[`ntry{if(window.localStorage.getItem('hit-report-theme')==='dark'){document.getElementById('wm-dark').media='screen';document.documentElement.className='dark';}}catch(e){}`n//]]></script>`n")
    [void]$h.Append("</head>`n<body>`n" + $ReportIcons + "`n")
    [void]$h.Append(('<header class="top"><div class="wrap"><div class="row"><div><h1>Win-Maint report</h1><div class="sub">{0} &#183; {1} &#183; {2}</div></div><div class="rt"><div class="badge b-{6}" title="{3}">{4}{5}</div><button id="theme" class="thm" type="button" aria-pressed="false" title="{7}"><svg class="ico moon" xmlns:xlink="http://www.w3.org/1999/xlink" aria-hidden="true"><use xlink:href="#g-moon"/></svg><svg class="ico sun" xmlns:xlink="http://www.w3.org/1999/xlink" aria-hidden="true"><use xlink:href="#g-sun"/></svg><span>Dark mode</span></button></div></div></div></header>' -f (& $e $Report.Computer), (& $e $Report.System), (& $e $started), (& $tipOf 'Tiles' 'Result'), (Get-ReportIcon $resultIcon), (& $e $result), $resultIcon, (& $tipOf 'Page' 'Theme')))
    $hot = if ($serious.Count -gt 0) { ' hot' } else { '' }
    [void]$h.Append(('<nav class="bar"><div class="wrap"><a class="n-sum" href="#summary">Summary</a><a class="n-prob" href="#problems">Problems<span class="n{0}">{1}</span></a><a class="n-disk" href="#disk">Disk use</a><a class="n-mach" href="#machine">Machine</a><a class="n-hist" href="#history">Event history</a><a class="n-log" href="#log">Log</a><span class="sp"></span><button type="button" class="xall" data-open="1" title="Opens every folded part of the report, and every group of the Machine section.">Expand all</button><button type="button" class="xall" data-open="0" title="Folds every part of the report that can be folded.">Collapse all</button></div></nav>' -f $hot, $problems.Count))
    [void]$h.Append("`n<div class=`"wrap`">`n")

    # --- Summary
    $minutes = ([datetime]$Report.Ended - [datetime]$Report.Started).TotalMinutes
    $change = 0.0
    foreach ($after in @($Report.DiskAfter)) {
        $before = @($Report.DiskBefore) | Where-Object { $_.Drive -eq $after.Drive } | Select-Object -First 1
        if ($before) { $change += [double]$after.FreeGB - [double]$before.FreeGB }
    }
    $problemText = if ($problems.Count -eq 0) { 'none found' } else { (@(
                $(if ($serious.Count) { '{0} serious' -f $serious.Count }), $(if ($warnings.Count) { '{0} warning(s)' -f $warnings.Count }), $(if ($notes.Count) { '{0} note(s)' -f $notes.Count })
            ) | Where-Object { $_ }) -join ', ' }
    $stepTone = if ($failed.Count) { 'bad' } elseif ($okSteps.Count -lt $ran.Count) { 'warn' } else { 'ok' }
    $problemTone = if ($serious.Count) { 'crit' } elseif ($warnings.Count) { 'warn' } elseif ($notes.Count) { 'info' } else { 'ok' }
    [void]$h.Append(('<section class="card k-sum" id="summary"><h2>{0}Summary</h2><p class="lead">{1}</p><div class="tiles">' -f (Get-ReportGlyph 'sum'), (& $groupTip 'Tiles')))
    [void]$h.Append((ConvertTo-ReportTileHtml $Report 'Tiles' 'Result' $result -Sub $(if ($Report.Preview) { 'Nothing was changed' } else { 'Real run' }) -Icon $resultIcon -Tone $resultIcon -Wide))
    [void]$h.Append((ConvertTo-ReportTileHtml $Report 'Tiles' 'Duration' (Format-ReportSpan ([timespan]::FromMinutes([Math]::Max(0, $minutes)))) -Sub ('{0} to {1}' -f $started, ([datetime]$Report.Ended).ToString('HH:mm', $invariant)) -Tone 'info'))
    [void]$h.Append((ConvertTo-ReportTileHtml $Report 'Tiles' 'Steps' ('{0} of {1} OK' -f $okSteps.Count, $ran.Count) -Sub ('{0} skipped' -f ($steps.Count - $ran.Count)) -Icon $stepTone -Tone $stepTone))
    [void]$h.Append((ConvertTo-ReportTileHtml $Report 'Tiles' 'Problems' ([string]$problems.Count) -Sub $problemText -Icon $problemTone -Tone $problemTone))
    [void]$h.Append((ConvertTo-ReportTileHtml $Report 'Tiles' 'Space' ('{0:+0.0;-0.0;0.0} GB' -f $change) -Sub 'free space, after against before' -Tone 'aqua'))
    [void]$h.Append((ConvertTo-ReportTileHtml $Report 'Tiles' 'Restart' $(if ($Report.WillRestart) { 'Yes' } else { 'No' }) -Sub ([string]$Report.RestartText) -Tone 'violet'))
    [void]$h.Append('</div><div class="grid">')

    # The problems by how serious they are: a ring, and the four counts beside it
    $severityNames = 'Critical', 'Error', 'Warning', 'Note'
    $severityClass = @{ Critical = 'e1'; Error = 'e2'; Warning = 'e3'; Note = 'e4' }
    $perSeverity = @{}
    foreach ($name in $severityNames) { $perSeverity[$name] = @($problems | Where-Object { $_.Severity -eq $name }).Count }
    if ($problems.Count -eq 0) { $body = '<p class="allgood">{0}Nothing needs a look.</p>' -f (Get-ReportIcon 'ok') }
    else {
        $slices = foreach ($name in $severityNames) {
            if ($perSeverity[$name] -gt 0) { [pscustomobject]@{ Name = $name; Value = [double]$perSeverity[$name]; Class = $severityClass[$name]; Share = $perSeverity[$name] / [double]$problems.Count } }
        }
        $body = '<div class="pie"><div class="ring sm">' + (ConvertTo-PieSvg -Slice @($slices) -Top 'Problems' -Bottom ([string]$problems.Count) -Size 150 -Count) + '</div><div class="leg">'
        foreach ($name in $severityNames) {
            $label = Get-ReportLabel $Report 'Severity' $name
            $body += '<div class="ck" title="{0}"><span class="cn">{1}{2}</span><b>{3}</b></div>' -f (& $e $label.Tip), (Get-ReportIcon $name), (& $e $label.Label), $perSeverity[$name]
        }
        $body += '</div></div>'
    }
    [void]$h.Append((ConvertTo-ReportChartHtml $Report 'Severity' $body -Caption 'What needs a look, by how serious it is.'))

    # How long each step took
    $items = foreach ($step in $steps) {
        $took = [double]$step.Minutes
        @{ Name = [string]$step.Step; Value = $took; Mark = (Get-ReportIcon ([string]$step.Status))
            Text = $(if ($step.Status -eq 'Skipped') { 'skipped' } else { '{0:N1} min' -f $took })
            Tip = ('{0}: {1}, {2:N1} min. {3}' -f $step.Step, $step.Status, $took, $step.Note).Trim()
        }
    }
    [void]$h.Append((ConvertTo-ReportChartHtml $Report 'StepTime' (ConvertTo-BarListHtml -Item @($items) -Class 'f1') -Caption 'Minutes each step took.'))

    # How full each drive is now
    $items = foreach ($after in @($Report.DiskAfter)) {
        $size = [double]$after.SizeGB
        $free = [double]$after.FreeGB
        if ($size -le 0) { continue }
        $share = 100.0 * $free / $size
        $tip = '{0} {1:N1} GB free of {2:N1} GB ({3:N1}%).' -f $after.Drive, $free, $size, $share
        $before = @($Report.DiskBefore) | Where-Object { $_.Drive -eq $after.Drive } | Select-Object -First 1
        if ($before) { $tip += ' Before the run: {0:N1} GB free.' -f [double]$before.FreeGB }
        @{ Name = [string]$after.Drive; Value = (100.0 - $share); Text = ('{0:N1} GB free' -f $free); Tip = $tip
            Tone = $(if ($share -lt 5) { 'full' } elseif ($share -lt 10) { 'low' } else { '' })
        }
    }
    [void]$h.Append((ConvertTo-ReportChartHtml $Report 'FreeSpace' (ConvertTo-BarListHtml -Item @($items) -Max 100 -Meter) -Caption 'The used part of each drive, after the run.'))
    [void]$h.Append('</div>')

    $rows = foreach ($step in $steps) {
        [ordered]@{ Step = [string]$step.Step; Status = [string]$step.Status; Minutes = ('{0:N1}' -f [double]$step.Minutes); Note = [string]$step.Note }
    }
    [void]$h.Append(('<h3 title="{0}">Steps</h3>' -f (& $groupTip 'Steps')))
    [void]$h.Append((ConvertTo-ReportTableHtml $Report 'Steps' @($rows) -Plain -Id 'tb-Steps'))

    $notices = @($Report.Notices | Where-Object { $_ })
    if ($notices.Count -gt 0) {
        [void]$h.Append(('<details class="d"><summary title="Lines the run wrote in yellow: things it worked around or wants you to know. They are not problems.">Notes from the run<span class="n">({0})</span></summary><ul>' -f $notices.Count))
        foreach ($notice in $notices) { [void]$h.Append(('<li><b>{0}:</b> {1}</li>' -f (& $e $notice.Step), (& $e $notice.Text))) }
        [void]$h.Append('</ul></details>')
    }

    $rows = foreach ($after in @($Report.DiskAfter)) {
        $before = @($Report.DiskBefore) | Where-Object { $_.Drive -eq $after.Drive } | Select-Object -First 1
        $gain = if ($before) { [double]$after.FreeGB - [double]$before.FreeGB } else { 0 }
        [ordered]@{
            Drive = $after.Drive; Size = '{0:N1} GB' -f $after.SizeGB
            Before = $(if ($before) { '{0:N1} GB' -f $before.FreeGB } else { '' }); After = '{0:N1} GB' -f $after.FreeGB
            Change = '{0:+0.0;-0.0;0.0} GB' -f $gain
            # The run's own figure, which is of the exact sizes; from the rounded ones otherwise
            FreePercent = $(if ($after.Free) { [string]$after.Free } else { '{0:N1}%' -f (100 * [double]$after.FreeGB / [Math]::Max(0.001, [double]$after.SizeGB)) })
        }
    }
    [void]$h.Append((ConvertTo-ReportTableHtml $Report 'DiskChange' @($rows)))

    $run = [ordered]@{
        Computer = $Report.Computer; System = $Report.System; Started = $started; Ended = (Format-ReportDate $Report.Ended)
        Mode = $(if ($Report.Preview) { 'Preview (-WhatIf): nothing was changed' } else { 'Real run' })
        Interface = $Report.Interface; User = $Report.User; Options = $(if ($Report.Options) { $Report.Options } else { '(none: every step, default settings)' })
        Version = $Report.Version; WorkFolder = $Report.WorkFolder; LogFolder = $Report.LogFolder; Restart = $Report.RestartText
    }
    [void]$h.Append(('<details class="d"><summary title="{0}">This run</summary>{1}' -f (& $groupTip 'Run'), (ConvertTo-ReportFieldHtml $Report 'Run' $run)))
    $files = @($Report.Files | Where-Object { $_ })
    if ($files.Count -gt 0) {
        [void]$h.Append('<p class="hint">Also in the log folder: ')
        [void]$h.Append((@($files | ForEach-Object { '<a href="{0}">{1}</a> ({2})' -f (& $e $_.Href), (& $e $_.Name), (& $e $_.Size) }) -join ', '))
        [void]$h.Append('</p>')
    }
    [void]$h.Append("</details></section>`n")

    # --- Problems
    [void]$h.Append(('<section class="card k-prob{0}" id="problems"><h2>{1}Problems' -f $(if ($problems.Count -eq 0) { ' none' } else { '' }), (Get-ReportGlyph 'prob')))
    if ($problems.Count -gt 1) { [void]$h.Append('<span class="tools"><button type="button" class="xall" data-open="1" title="Opens every problem.">Open all</button><button type="button" class="xall" data-open="0" title="Folds every problem down to its title.">Close all</button></span>') }
    [void]$h.Append('</h2><p class="lead">What needs a look, most serious first. Click a problem for what happened, what it means and what to do about it.</p>')
    if ($problems.Count -eq 0) {
        [void]$h.Append(('<p class="allgood">{0}No problems were found in this run or on this machine.</p>' -f (Get-ReportIcon 'ok')))
    }
    else {
        $classOf = @{ Critical = 'crit'; Error = 'bad'; Warning = 'warn'; Note = 'info' }
        $pillOf = @{ Critical = 'bad'; Error = 'ser'; Warning = 'warn'; Note = 'info' }
        foreach ($problem in $problems) {
            $guide = $null
            if ($problem.Guide -and $Report.Guides.ContainsKey([string]$problem.Guide)) { $guide = $Report.Guides[[string]$problem.Guide] }
            if (-not $guide -and $Report.Guides.ContainsKey('p:generic')) { $guide = $Report.Guides['p:generic'] }
            $search = 'Windows ' + $problem.Title
            $code = [regex]::Match((@($problem.Details) -join ' '), '0x[0-9A-Fa-f]{8}')
            if ($code.Success) { $search += ' ' + $code.Value }
            # The run's own problems and the serious ones start open; the rest show their title
            $open = if ($problem.Step -or $problem.Severity -in 'Critical', 'Error') { ' open="open"' } else { '' }
            [void]$h.Append(('<details class="case pc v-{0}" data-title="{1}"{7}><summary>{2}{3}<span class="where" title="{4}"><span class="pill p-{8}">{5}</span>{6}</span></summary>' -f $classOf[[string]$problem.Severity], (& $e $problem.Title), (Get-ReportIcon ([string]$problem.Severity)), (& $e $problem.Title), (& $tipOf 'Case' 'Where'), (& $e $problem.Severity), (& $e $problem.Where), $open, $pillOf[[string]$problem.Severity]))
            [void]$h.Append((ConvertTo-ReportGuideHtml -Report $Report -Detail @($problem.Details) -Guide $guide -Search $search))
            [void]$h.Append('</details>')
        }
        [void]$h.Append('<p class="hint">Commands: the label on each box says where it runs. Open PowerShell or the Command Prompt with "Run as administrator". Every box also works in an SSH session to this computer.</p>')
    }
    [void]$h.Append("</section>`n")

    # --- Disk use
    [void]$h.Append(('<section class="card k-disk" id="disk"><h2>{0}Disk use</h2><p class="lead">How full each fixed drive is, and which folders take the space.</p>' -f (Get-ReportGlyph 'disk')))
    $volumes = @($Report.DiskUse | Where-Object { $_ })
    if ($volumes.Count -eq 0) { [void]$h.Append(('<p class="none">{0}</p>' -f (& $e $(if ($Report.DiskUseNote) { $Report.DiskUseNote } else { 'Not collected in this run.' })))) }
    if ($volumes.Count -gt 1) {
        # Every drive on one scale: what is used and what is free
        $items = foreach ($volume in $volumes) {
            $size = [double]$volume.Size
            $free = [double]$volume.Free
            $used = [Math]::Max(0.0, $size - $free)
            $name = [string]$volume.Drive
            if ($volume.Label) { $name += ' ' + $volume.Label }
            @{ Name = $name; Value = @($used, $free); Text = ('{0} free' -f (Format-Size $free))
                Tip = ('{0}: {1} used and {2} free of {3}' -f $name, (Format-Size $used), (Format-Size $free), (Format-Size $size))
            }
        }
        [void]$h.Append('<div class="grid">' + (ConvertTo-ReportChartHtml $Report 'Drives' (ConvertTo-BarListHtml -Item @($items) -Series 'Used', 'Free' -Class 'f1', 'fn') -Caption 'The drives on one scale: the longer the bar, the bigger the drive.' -Size 'w3') + '</div>')
    }
    $first = $true
    foreach ($volume in $volumes) {
        $size = [double]$volume.Size
        $free = [double]$volume.Free
        $used = [Math]::Max(0.0, $size - $free)
        $freeShare = if ($size -gt 0) { $free / $size } else { 0 }
        $meter = if ($freeShare -lt 0.05) { ' full' } elseif ($freeShare -lt 0.10) { ' low' } else { '' }
        $state = if ($freeShare -lt 0.05) { (Get-ReportIcon 'crit') + 'Almost full. ' } elseif ($freeShare -lt 0.10) { (Get-ReportIcon 'warn') + 'Low on space. ' } else { '' }
        $name = [string]$volume.Drive
        $tag = $name -replace '[^A-Za-z0-9]', ''
        if ($volume.Label) { $name += ' ' + $volume.Label }
        [void]$h.Append(('<div class="vol{0}"><h3>{1} <span class="none">{2}</span></h3>' -f $(if ($first) { ' first' } else { '' }), (& $e $name), (& $e $volume.FileSystem)))
        $first = $false
        [void]$h.Append(('<div class="meter{0}" title="The bar shows how much of the drive is used."><span style="width:{1}%"></span></div>' -f $meter, (Format-Invariant (100 * (1 - $freeShare)) '0.#')))
        [void]$h.Append(('<p class="mt">{0}<b>{1}</b> used of {2}, <b>{3}</b> free ({4:P1}).</p>' -f $state, (Format-Size $used), (Format-Size $size), (Format-Size $free), $freeShare))
        $folders = @($volume.Folders | Where-Object { $_ })
        if ($folders.Count -gt 0) {
            # The files can add up to more than the space used (a file under two names counts
            # twice), so the shares are of whichever is bigger
            $whole = 0.0
            foreach ($folder in $folders) { $whole += [double]$folder.Bytes }
            $whole = [Math]::Max($used, $whole)
            $slices = @(Get-PieSlice -Item $folders -Whole $whole)
            $classOfName = @{}
            foreach ($slice in $slices) { $classOfName[[string]$slice.Name] = $slice.Class }
            [void]$h.Append(('<div class="pie"><div class="ring">{0}</div><div class="leg">' -f (ConvertTo-PieSvg -Slice $slices -Top 'Used' -Bottom (Format-Size $used))))
            $sorted = @($folders | Sort-Object { [double]$_.Bytes } -Descending)
            $legend = New-Object System.Collections.Generic.List[object]
            foreach ($folder in ($sorted | Select-Object -First 14)) {
                $class = if ($classOfName.ContainsKey([string]$folder.Name)) { $classOfName[[string]$folder.Name] } else { 'so' }
                $text = [string]$folder.Name
                if ($folder.Partial) { $text += ' (at least)' }
                $legend.Add([ordered]@{
                        Name = $text; Size = (Format-Size $folder.Bytes); Share = ('{0:N1}%' -f (100 * [double]$folder.Bytes / [Math]::Max(1.0, $whole))); Files = ('{0:N0}' -f $folder.Files)
                        _html_Name = ('<svg class="sw" viewBox="0 0 10 10" aria-hidden="true"><rect class="{0}" width="10" height="10" rx="2"/></svg>{1}' -f $class, (& $e $text))
                    })
            }
            if ($sorted.Count -gt 14) {
                $restBytes = 0.0
                $restFiles = 0.0
                foreach ($folder in ($sorted | Select-Object -Skip 14)) { $restBytes += [double]$folder.Bytes; $restFiles += [double]$folder.Files }
                $legend.Add([ordered]@{ Name = ('{0} smaller folders' -f ($sorted.Count - 14)); Size = (Format-Size $restBytes); Share = ('{0:N1}%' -f (100 * $restBytes / [Math]::Max(1.0, $whole))); Files = ('{0:N0}' -f $restFiles)
                        _html_Name = ('<svg class="sw" viewBox="0 0 10 10" aria-hidden="true"><rect class="so" width="10" height="10" rx="2"/></svg>{0} smaller folders' -f ($sorted.Count - 14))
                    })
            }
            $rest = $slices | Where-Object { $_.Class -eq 'sn' } | Select-Object -First 1
            if ($rest) {
                $legend.Add([ordered]@{ Name = 'Not measured'; Size = (Format-Size $rest.Value); Share = ('{0:N1}%' -f (100 * $rest.Share)); Files = ''
                        _html_Name = '<svg class="sw" viewBox="0 0 10 10" aria-hidden="true"><rect class="sn" width="10" height="10" rx="2"/></svg><span title="Used space the folders do not account for: restore points and shadow copies, the file system&#39;s own tables, and folders that could not be read.">Not measured</span>'
                    })
            }
            [void]$h.Append((ConvertTo-ReportTableHtml $Report 'Folders' $legend.ToArray() -Plain -Id ('tb-Folders-' + $tag)))
            [void]$h.Append('</div></div>')
            $deep = @($volume.Subfolders | Where-Object { $_ } | Sort-Object { [double]$_.Bytes } -Descending | Select-Object -First 15)
            if ($deep.Count -gt 0) {
                $most = [Math]::Max(1.0, [double]$deep[0].Bytes)
                $rows = foreach ($folder in $deep) {
                    [ordered]@{ Path = $folder.Path; Size = (Format-Size $folder.Bytes); Share = ('{0:N1}%' -f (100 * [double]$folder.Bytes / [Math]::Max(1.0, $whole))); Files = ('{0:N0}' -f $folder.Files)
                        _html_Share = ('{0:N1}%<span class="barc"><span style="width:{1}%"></span></span>' -f (100 * [double]$folder.Bytes / [Math]::Max(1.0, $whole)), (Format-Invariant (100 * [double]$folder.Bytes / $most) '0.#'))
                    }
                }
                [void]$h.Append((ConvertTo-ReportTableHtml $Report 'Subfolders' @($rows) -Id ('tb-Subfolders-' + $tag)))
            }
            $profiles = @($volume.Profiles | Where-Object { $_ })
            if ($profiles.Count -gt 1) {
                $profileSum = 0.0
                foreach ($entry in $profiles) { $profileSum += [double]$entry.Bytes }
                $profileSlices = @(Get-PieSlice -Item $profiles -Whole $profileSum -OtherName 'Other profiles')
                [void]$h.Append('<h3 title="How the space under the Users folder is split between the user profiles.">User profiles</h3><div class="pie"><div class="ring">')
                [void]$h.Append((ConvertTo-PieSvg -Slice $profileSlices -Top 'Users' -Bottom (Format-Size $profileSum)))
                [void]$h.Append('</div><div class="leg">')
                $rows = foreach ($slice in $profileSlices) {
                    [ordered]@{ Name = $slice.Name; Size = (Format-Size $slice.Value); Share = ('{0:N1}%' -f (100 * $slice.Share))
                        _html_Name = ('<svg class="sw" viewBox="0 0 10 10" aria-hidden="true"><rect class="{0}" width="10" height="10" rx="2"/></svg>{1}' -f $slice.Class, (& $e $slice.Name))
                    }
                }
                [void]$h.Append((ConvertTo-ReportTableHtml $Report 'Folders' @($rows) -Plain -Id ('tb-Profiles-' + $tag)))
                [void]$h.Append('</div></div>')
            }
        }
        $remarks = @($volume.Notes | Where-Object { $_ })
        if ($remarks.Count -gt 0) { [void]$h.Append(('<p class="hint">{0}</p>' -f (& $e ($remarks -join ' ')))) }
        [void]$h.Append('</div>')
    }
    if ($volumes.Count -gt 0) {
        [void]$h.Append('<p class="hint">Folder sizes are the sizes of the files added up. A file that exists under two names (common inside the Windows folder) counts twice, files kept only in the cloud count as nothing, and compressed files count at full size, so the sum can differ a little from the space used.</p>')
    }
    [void]$h.Append("</section>`n")

    # --- Machine: an overview, then one tab for each group of the inventory
    [void]$h.Append(('<section class="card k-mach" id="machine"><h2>{0}Machine</h2><p class="lead">The hardware, how Windows is set up, and a snapshot of what it was doing. Hold the mouse on any label for a description; click a column heading to sort a table.</p>' -f (Get-ReportGlyph 'mach')))
    $inventory = $Report.Inventory
    if (-not $inventory) { [void]$h.Append(('<p class="none">{0}</p>' -f (& $e $(if ($Report.InventoryNote) { $Report.InventoryNote } else { 'Not collected in this run.' })))) }
    else {
        $tabs = New-Object System.Collections.Generic.List[object]
        $overview = ConvertTo-MachineOverviewHtml -Report $Report
        if ($overview) {
            $tab = @{ Id = 'm-overview'; Title = 'Overview'; Tip = 'The machine at a glance: what it is, how busy it is, how it is protected and what is installed.'; Html = $overview }
            $tabs.Add($tab)
        }
        foreach ($group in $ReportGroups) {
            $part = New-Object Text.StringBuilder
            foreach ($name in $group.Sections) {
                if (-not $Report.Catalog.ContainsKey($name)) { continue }
                if ($Report.Catalog[$name].IsTable) {
                    if ($inventory.Tables -and $inventory.Tables.Contains($name)) { [void]$part.Append((ConvertTo-ReportTableHtml $Report $name @($inventory.Tables[$name]))) }
                }
                elseif ($inventory.Fields -and $inventory.Fields.Contains($name)) {
                    $fields = ConvertTo-ReportFieldHtml $Report $name $inventory.Fields[$name]
                    if ($fields) { [void]$part.Append(('<h3 title="{0}">{1}</h3>{2}' -f (& $groupTip $name), (& $e $Report.Catalog[$name].Title), $fields)) }
                }
            }
            if ($part.Length -eq 0) { continue }
            $tab = @{ Id = 'm-' + $group.Id; Title = [string]$group.Title; Tip = [string]$group.Tip; Html = $part.ToString() }
            $tabs.Add($tab)
        }
        if ($tabs.Count -eq 0) { [void]$h.Append('<p class="none">Nothing could be read about this machine.</p>') }
        if ($tabs.Count -gt 1) {
            [void]$h.Append('<div class="tabs">')
            foreach ($tab in $tabs) { [void]$h.Append(('<a href="#{0}" data-tab="{0}" title="{1}">{2}</a>' -f $tab.Id, (& $e $tab.Tip), (& $e $tab.Title))) }
            [void]$h.Append('<a href="#machine" data-tab="all" title="Every group, one under the other.">Everything</a></div>')
        }
        foreach ($tab in $tabs) {
            [void]$h.Append(('<div class="tabp" id="{0}"><h3 class="gh" title="{1}">{2}</h3>{3}</div>' -f $tab.Id, (& $e $tab.Tip), (& $e $tab.Title), $tab.Html))
        }
    }
    [void]$h.Append("</section>`n")

    # --- Event history
    [void]$h.Append(('<section class="card k-hist" id="history"><h2>{0}Event history</h2><p class="lead">The critical, error and warning events of this machine: from the live event logs, from the archives Win-Maint keeps (each run saves the logs before it clears them) and from archives Windows made itself. The same event is listed once, with how often it happened.</p>' -f (Get-ReportGlyph 'hist')))
    $events = $Report.Events
    if (-not $events) { [void]$h.Append(('<p class="none">{0}</p>' -f (& $e $(if ($Report.EventsNote) { $Report.EventsNote } else { 'Not collected in this run.' })))) }
    else {
        $groups = @($events.Groups | Where-Object { $_ })
        $period = if ($events.First) { '{0} to {1}' -f (Format-ReportDate $events.First -DateOnly), (Format-ReportDate $events.Last -DateOnly) } else { 'No events found' }
        $critical = [double]$events.Counts.Critical
        $errors = [double]$events.Counts.Error
        $warned = [double]$events.Counts.Warning
        [void]$h.Append('<div class="tiles">')
        [void]$h.Append((ConvertTo-ReportTileHtml $Report 'History' 'Period' $period -Sub 'oldest to newest event' -Tone 'orange' -Wide -Small))
        [void]$h.Append((ConvertTo-ReportTileHtml $Report 'History' 'Critical' ('{0:N0}' -f $critical) -Icon $(if ($critical -gt 0) { 'crit' } else { 'ok' }) -Tone $(if ($critical -gt 0) { 'crit' } else { 'ok' })))
        [void]$h.Append((ConvertTo-ReportTileHtml $Report 'History' 'Error' ('{0:N0}' -f $errors) -Icon $(if ($errors -gt 0) { 'bad' } else { 'ok' }) -Tone $(if ($errors -gt 0) { 'bad' } else { 'ok' })))
        [void]$h.Append((ConvertTo-ReportTileHtml $Report 'History' 'Warning' ('{0:N0}' -f $warned) -Icon $(if ($warned -gt 0) { 'warn' } else { 'ok' }) -Tone $(if ($warned -gt 0) { 'warn' } else { 'ok' })))
        [void]$h.Append((ConvertTo-ReportTileHtml $Report 'History' 'Kinds' ('{0:N0}' -f ($groups.Count + [int]$events.More)) -Sub ('{0:N0} listed below' -f $groups.Count) -Tone 'info'))
        [void]$h.Append((ConvertTo-ReportTileHtml $Report 'History' 'Sources' ('{0:N0}' -f $events.FilesRead) -Sub 'logs and archives' -Tone 'info'))
        [void]$h.Append('</div><div class="grid">')

        $levelSeries = 'Critical', 'Errors', 'Warnings'
        $levelClass = 'fe1', 'fe2', 'fe3'
        $chart = ConvertTo-TimelineSvg -Days $events.Days
        if ($chart) {
            $timeline = Get-TimelineBucket -Days $events.Days
            $what = @{ day = ''; week = 'Week of '; month = 'Month of ' }[[string]$timeline.Unit]
            $rows = foreach ($bucket in @($timeline.Buckets)) {
                if (($bucket.Counts[0] + $bucket.Counts[1] + $bucket.Counts[2]) -le 0) { continue }
                [ordered]@{ Start = ($what + $bucket.Start.ToString('yyyy-MM-dd', $invariant)); Critical = ('{0:N0}' -f $bucket.Counts[0]); Error = ('{0:N0}' -f $bucket.Counts[1]); Warning = ('{0:N0}' -f $bucket.Counts[2]) }
            }
            $body = $chart + (ConvertTo-ReportKeyHtml -Name $levelSeries -Class $levelClass) + (ConvertTo-ReportTableHtml $Report 'Timeline' @($rows))
            [void]$h.Append((ConvertTo-ReportChartHtml $Report 'Timeline' $body -Caption ('Events in each {0}: the critical ones at the bottom, the errors on them, the warnings on top.' -f $timeline.Unit) -Size 'w3'))
        }

        # Who wrote the events, and into which log: the listed kinds of event added up
        $perSource = @{}
        $perLog = @{}
        foreach ($group in $groups) {
            $level = [Math]::Max(1, [Math]::Min(3, [int]$group.Level))
            foreach ($pair in @(@($perSource, [string]$group.Provider), @($perLog, [string]$group.Log))) {
                $map = $pair[0]
                $name = [string]$pair[1]
                if (-not $name) { continue }
                if (-not $map.ContainsKey($name)) { $map[$name] = @(0.0, 0.0, 0.0) }
                $map[$name][$level - 1] += [double]$group.Count
            }
        }
        $stacked = {
            param($map, $most)
            $all = foreach ($name in @($map.Keys)) {
                $parts = $map[$name]
                $sum = $parts[0] + $parts[1] + $parts[2]
                @{ Name = ($name -replace '^Microsoft-Windows-', ''); Value = $parts; Sum = $sum; Text = ('{0:N0}' -f $sum)
                    Tip = ('{0}: {1:N0} critical, {2:N0} errors, {3:N0} warnings' -f $name, $parts[0], $parts[1], $parts[2])
                }
            }
            return @($all | Sort-Object @{ Expression = { [double]$_.Sum }; Descending = $true }, @{ Expression = { [string]$_.Name } } | Select-Object -First $most)
        }
        $items = @(& $stacked $perSource 8)
        if ($items.Count -gt 0) {
            [void]$h.Append((ConvertTo-ReportChartHtml $Report 'TopSources' (ConvertTo-BarListHtml -Item $items -Series $levelSeries -Class $levelClass) -Caption 'Events of the kinds listed below, by who wrote them.' -Size 'w2'))
        }
        $items = @(& $stacked $perLog 6)
        if ($items.Count -gt 0) {
            [void]$h.Append((ConvertTo-ReportChartHtml $Report 'ByLog' (ConvertTo-BarListHtml -Item $items -Series $levelSeries -Class $levelClass) -Caption 'The same events, by the log they are in.'))
        }
        [void]$h.Append('</div>')

        [void]$h.Append((ConvertTo-ReportTableHtml $Report 'Sources' @($events.Sources)))
        if ($groups.Count -gt 0) {
            [void]$h.Append(('<h3 title="{0}">Events</h3>' -f (& $groupTip 'Events')))
            [void]$h.Append('<div class="chips"><label title="Show or hide the critical events."><input type="checkbox" class="evl" value="1" checked="checked" /> Critical</label><label title="Show or hide the errors."><input type="checkbox" class="evl" value="2" checked="checked" /> Errors</label><label title="Show or hide the warnings."><input type="checkbox" class="evl" value="3" checked="checked" /> Warnings</label>')
            [void]$h.Append('<input class="flt" id="evq" type="search" placeholder="Filter by source, ID or text" title="Type to show only the events that contain the text." />')
            [void]$h.Append('<label class="gap" for="evs" title="The order of the list.">Order</label><select class="sel" id="evs" title="The order of the list."><option value="sev">Most serious first</option><option value="new">Newest first</option><option value="cnt">Most frequent first</option><option value="src">By source</option></select>')
            [void]$h.Append(('<span class="gap"><span id="evn">{0}</span> shown</span></div>' -f $groups.Count))
            [void]$h.Append('<div class="evh">')
            foreach ($column in @(@('x1', 'Level'), @('x2', 'Last'), @('x3', 'Count'), @('x4', 'Source'), @('x5', 'Id'), @('x6', 'What'))) {
                $label = Get-ReportLabel $Report 'Events' $column[1]
                [void]$h.Append(('<span class="{0}" title="{1}">{2}</span>' -f $column[0], (& $e $label.Tip), (& $e $label.Label)))
            }
            [void]$h.Append('</div><div id="evlist">')
            $levelName = @{ 1 = 'Critical'; 2 = 'Error'; 3 = 'Warning' }
            $levelIcon = @{ 1 = 'crit'; 2 = 'bad'; 3 = 'warn' }
            # The most serious first and, within a level, the newest first: the order the list's own 'Order' box starts with
            $ordered = @($groups | Sort-Object @{ Expression = { [int]$_.Level } }, @{ Expression = { $_.Last }; Descending = $true })
            foreach ($group in $ordered) {
                $guide = Get-EventGuide $Report.Guides $group.Provider $group.Id
                $message = [string]$group.Message
                $firstLine = ($message -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -First 1)
                $what = if ($guide) { $guide.Title } else { [string]$firstLine }
                if ($what.Length -gt 130) { $what = $what.Substring(0, 127) + '...' }
                if ($guide -and $guide.Flag -eq 'benign') { $what += ' (usually harmless)' }
                $shown = if ($guide) { $guide } else { $Report.Guides['e:generic'] }
                $level = [Math]::Max(1, [Math]::Min(3, [int]$group.Level))
                $caseTitle = 'Windows event {0} from {1} ({2})' -f $group.Id, $group.Provider, $levelName[$level]
                if ($guide) { $caseTitle += ': ' + $guide.Title }
                [void]$h.Append(('<details class="ev case l{0}" data-l="{0}" data-n="{9}" data-d="{4}" data-s="{6}" data-title="{1}"><summary><span class="x1">{2}{3}</span><span class="x2">{4}</span><span class="x3">{5:N0}</span><span class="x4">{6}</span><span class="x5">{7}</span><span class="x6">{8}</span></summary><div class="body">' -f $level, (& $e $caseTitle), (Get-ReportIcon $levelIcon[$level]), $levelName[$level], (Format-ReportDate $group.Last), $group.Count, (& $e $group.Provider), $group.Id, (& $e $what), (Format-Invariant ([double]$group.Count) '0')))
                $facts = [ordered]@{ First = (Format-ReportDate $group.First); Last = (Format-ReportDate $group.Last); Count = ('{0:N0}' -f $group.Count); Log = $group.Log }
                [void]$h.Append((ConvertTo-ReportFieldHtml $Report 'Events' $facts))
                [void]$h.Append((ConvertTo-ReportGuideHtml -Report $Report -Detail @($message) -Guide $shown -Search ('Windows event {0} {1}' -f $group.Id, $group.Provider)))
                [void]$h.Append('</div></details>')
            }
            [void]$h.Append('</div>')
            if ([int]$events.More -gt 0) { [void]$h.Append(('<p class="hint">{0:N0} more kinds of event, all rarer or older than the ones listed, are not shown.</p>' -f $events.More)) }
        }
        $remarks = @($events.Notes | Where-Object { $_ })
        if ($remarks.Count -gt 0) { [void]$h.Append(('<p class="hint">{0}</p>' -f (& $e ($remarks -join ' ')))) }
    }
    [void]$h.Append("</section>`n")

    # --- Log
    [void]$h.Append(('<section class="card k-log" id="log"><h2>{0}Log<span class="tools"><button type="button" class="xall" data-open="1" title="Opens the log of every step.">Open all</button><button type="button" class="xall" data-open="0" title="Folds the log of every step.">Close all</button></span></h2><p class="lead">Everything the run wrote, step by step, in the colours of the console.</p>' -f (Get-ReportGlyph 'log')))
    $statusOf = @{}
    foreach ($step in $steps) { $statusOf[[string]$step.Step] = [string]$step.Status }
    $sections = @($Report.Log | Where-Object { $_ })
    if ($sections.Count -eq 0) { [void]$h.Append('<p class="none">The log of this run could not be read.</p>') }
    foreach ($section in $sections) {
        $status = $statusOf[[string]$section.Title]
        $open = if ($status -in 'Failed', 'Warning' -or $section.Title -eq 'Summary') { ' open="open"' } else { '' }
        $mark = if ($status) { Get-ReportIcon $status } else { '' }
        [void]$h.Append(('<details class="d"{0}><summary>{1}{2}<span class="n">{3}</span></summary><pre class="log">' -f $open, $mark, (& $e $section.Title), (& $e $(if ($status) { $status } else { '' }))))
        foreach ($line in $section.Lines) {
            if ($line.Box -or ($line.ContainsKey('Box'))) {
                $class = if ($line.Class) { ' l-' + $line.Class } else { '' }
                [void]$h.Append(('<span class="l-box{0}"><span class="l-strong">{1}</span>' -f $class, (& $e $line.Text)))
                foreach ($entry in @($line.Box)) { [void]$h.Append("`n" + (& $e $entry)) }
                [void]$h.Append("</span>")
            }
            elseif ($line.Class) { [void]$h.Append(('<span class="l-{0}">{1}</span>' -f $line.Class, (& $e $line.Text)) + "`n") }
            else { [void]$h.Append((& $e $line.Text) + "`n") }
        }
        [void]$h.Append('</pre></details>')
    }
    [void]$h.Append("</section>`n")

    # --- Notes and footer
    $remarks = @($Report.Notes | Where-Object { $_ })
    if ($remarks.Count -gt 0) {
        [void]$h.Append(('<section class="card" id="notes"><details class="d"><summary title="Things the report could not read on this machine, and why. Most are normal: not every machine has every part.">What could not be read<span class="n">({0})</span></summary><ul class="notes">' -f $remarks.Count))
        foreach ($remark in $remarks) { [void]$h.Append(('<li>{0}</li>' -f (& $e $remark))) }
        [void]$h.Append("</ul></details></section>`n")
    }
    [void]$h.Append(('<p class="foot">Made by Win-Maint {0} on {1}. The Ask AI buttons open the assistant you choose with a question about one problem; computer and user names, addresses and account numbers are taken out of it first, and nothing leaves this computer until you click one. &#169; David Andrews.</p>' -f (& $e $Report.Version), (& $e (Format-ReportDate $Report.Ended))))
    [void]$h.Append("</div>`n")

    # What the page's script needs to know: the system (for the Ask AI question), how this
    # system writes a decimal (to sort the numbers in the tables) and the names to take out
    $pairs = @($Report.Scrub | Where-Object { $_ } | ForEach-Object { '[{0},{1}]' -f (ConvertTo-JsString ([string]$_[0])), (ConvertTo-JsString ([string]$_[1])) }) -join ','
    $decimal = [string][Globalization.CultureInfo]::CurrentCulture.NumberFormat.NumberDecimalSeparator
    [void]$h.Append("<script>//<![CDATA[`nwindow.WM={sys:" + (ConvertTo-JsString ([string]$Report.System)) + ',dec:' + (ConvertTo-JsString $decimal) + ',scrub:[' + $pairs + "]};`n" + $ReportScriptText + "`n//]]></script>`n</body>`n</html>`n")
    return $h.ToString()
}

# --- Reading the machine (the functions from here to the end of the region run on Windows only)
function Get-ReportItem {
    # One read for the report. A read that fails must not stop the others: the reason goes to
    # the report's "What could not be read" list, or with -Quiet only to the verbose output
    # (for things many machines simply do not have).
    param([string]$What, [scriptblock]$Query, [switch]$Quiet)
    try { return (& $Query) }
    catch {
        $text = '{0}: {1}' -f $What, (([string]$_.Exception.Message) -replace '\s+', ' ').Trim()
        if ($Quiet) { Write-Verbose $text } else { $ReportNotes.Add($text) }
        return $null
    }
}

function Get-RegistryValue {
    # A registry value, or nothing when the key or the value is not there
    param([string]$Path, [string]$Name)
    try {
        $key = Get-Item -LiteralPath $Path -ErrorAction Stop
        return $key.GetValue($Name, $null)
    }
    catch { return $null }
}

function Get-NativeText {
    # The output lines of a console program; nothing when it fails or is not there
    param([string]$File, [string[]]$Arguments = @())
    # 'Continue': Windows PowerShell 5.1 turns redirected stderr of a native command into a
    # terminating error under 'Stop'
    $ErrorActionPreference = 'Continue'
    try {
        $lines = @(& $File @Arguments 2>$null)
        if ($LASTEXITCODE -ne 0) { return @() }
        return @($lines | ForEach-Object { [string]$_ })
    }
    catch { return @() }
}

function Get-WmiRow {
    # Rows of a WMI class through System.Management. For the few classes (the battery's, in
    # root\wmi) that answer "Generic failure" to Get-CimInstance.
    param([string]$Namespace, [string]$Query)
    $searcher = New-Object System.Management.ManagementObjectSearcher($Namespace, $Query)
    try { return @($searcher.Get()) }
    finally { $searcher.Dispose() }
}

function Format-FirmwareText {
    # A text the firmware gives (serial number, model, asset tag). The placeholders that board
    # makers leave in ("To be filled by O.E.M.", "Default string") come back empty. Pure.
    param($Value)
    if ($null -eq $Value) { return '' }
    $text = (([string]$Value) -replace '\s+', ' ').Trim()
    $empty = '^(to be filled by o\.?e\.?m\.?|default string|system serial number|system product name|system manufacturer|system version|' +
    'chassis serial number|base board serial number|base board asset tag|type1productconfigid|type1family|no asset tag|asset tag|' +
    'no asset information|not specified|not available|not applicable|none|n/a|unknown|invalid|empty|null|sku|oem|' +
    '[0f-]+|x+|\.+|\*+)$'
    if ($text -match $empty) { return '' }
    return $text
}

function Format-Flag {
    # Yes or No (or the two words given) for a value that is true or false; nothing for unknown. Pure.
    param($Value, [string]$Yes = 'Yes', [string]$No = 'No')
    if ($null -eq $Value) { return '' }
    if ([bool]$Value) { return $Yes }
    return $No
}

function ConvertTo-PrefixLength {
    # A subnet mask as the number of its leading one bits: 255.255.255.0 -> 24. Pure.
    param([string]$Mask)
    $address = $null
    if (-not [Net.IPAddress]::TryParse($Mask, [ref]$address)) { return $null }
    $bits = 0
    foreach ($byte in $address.GetAddressBytes()) {
        $value = [int]$byte
        while ($value -band 0x80) {
            $bits++
            $value = ($value -shl 1) -band 0xFF
        }
        if ([int]$byte -ne 255) { break }
    }
    return $bits
}

function Get-DeviceProblemText {
    # What a Device Manager problem code means, in plain words. Pure.
    param([int]$Code)
    $meanings = @{
        1 = 'The device is not set up correctly.'; 3 = 'Its driver is damaged, or the machine is low on memory.'
        10 = 'The device cannot start.'; 12 = 'It cannot find enough free resources to use.'
        14 = 'It needs a restart to work.'; 18 = 'Its driver must be installed again.'
        19 = 'Its settings in the registry are damaged.'; 21 = 'Windows is removing the device.'
        22 = 'The device is disabled.'; 24 = 'The device is not there, is not working, or lacks part of its driver.'
        28 = 'No driver is installed for it.'; 29 = 'The firmware gave it no resources: it is switched off in the BIOS or UEFI setup.'
        31 = 'Windows cannot load the driver it needs.'; 32 = 'Its driver is switched off.'
        33 = 'Windows cannot work out which resources it needs.'; 34 = 'It needs to be set up by hand.'
        35 = 'The firmware lacks the information to set it up: a firmware update is needed.'
        37 = 'Its driver failed to start.'; 38 = 'An earlier copy of its driver is still in memory.'
        39 = 'Its driver is damaged or missing.'; 40 = 'Its service entry in the registry is damaged or missing.'
        41 = 'The driver loaded, but Windows cannot find the device.'; 42 = 'A second device with the same identity is already running.'
        43 = 'Windows stopped the device because it reported problems.'; 44 = 'A program or service shut the device down.'
        45 = 'The device is not connected.'; 46 = 'Windows is shutting down and cannot reach it.'
        47 = 'It was prepared for safe removal but is still plugged in.'; 48 = 'Its driver is blocked because it is known to cause problems.'
        49 = 'The registry is too large for the device to start.'; 50 = 'Windows cannot apply all of its settings.'
        51 = 'It is waiting for another device to start.'; 52 = 'The signature of its driver cannot be checked.'
        53 = 'It is reserved for the Windows kernel debugger.'; 54 = 'The device failed and is being reset.'
    }
    if ($meanings.ContainsKey($Code)) { return $meanings[$Code] }
    return 'Device Manager problem code {0}.' -f $Code
}

function Add-InventoryMachine {
    # The computer itself: maker, model, firmware, processors, memory, graphics, monitors
    param([hashtable]$Inventory)
    $facts = $Inventory.Facts
    $cs = Get-ReportItem 'Computer system' { Get-CimInstance Win32_ComputerSystem }
    $os = Get-ReportItem 'Operating system' { Get-CimInstance Win32_OperatingSystem }
    $bios = Get-ReportItem 'Firmware' { Get-CimInstance Win32_BIOS | Select-Object -First 1 }
    $board = Get-ReportItem 'Mainboard' { Get-CimInstance Win32_BaseBoard | Select-Object -First 1 } -Quiet
    $product = Get-ReportItem 'System product' { Get-CimInstance Win32_ComputerSystemProduct | Select-Object -First 1 } -Quiet
    $enclosure = Get-ReportItem 'Case' { Get-CimInstance Win32_SystemEnclosure | Select-Object -First 1 } -Quiet

    $system = [ordered]@{}
    $virtual = ''
    if ($cs) {
        $system.Name = [string]$cs.Name
        $system.Membership = if ($cs.PartOfDomain) { 'Domain {0}' -f $cs.Domain } else { 'Workgroup {0}' -f $cs.Workgroup }
        $roles = @('Stand-alone workstation', 'Domain workstation', 'Stand-alone server', 'Member server', 'Domain controller (backup)', 'Domain controller (primary)')
        if ($null -ne $cs.DomainRole -and [int]$cs.DomainRole -lt $roles.Count) { $system.Role = $roles[[int]$cs.DomainRole] }
        $system.Manufacturer = Format-FirmwareText $cs.Manufacturer
        $system.Model = Format-FirmwareText $cs.Model
        $system.Family = Format-FirmwareText $cs.SystemFamily
        $system.Sku = Format-FirmwareText $cs.SystemSKUNumber
        $maker = '{0} {1}' -f $cs.Manufacturer, $cs.Model
        $hosts = @(
            @('Parallels', 'Parallels'), @('VMware', 'VMware'), @('VirtualBox|innotek', 'VirtualBox'),
            @('Microsoft Corporation Virtual Machine', 'Hyper-V'), @('\bKVM\b', 'KVM'), @('QEMU', 'QEMU'),
            @('\bXen\b|HVM domU', 'Xen'), @('Bochs', 'Bochs'), @('Google Compute Engine', 'Google Cloud'),
            @('Amazon EC2', 'Amazon EC2'), @('OpenStack', 'OpenStack'), @('Nutanix', 'Nutanix AHV'), @('RHEV|oVirt', 'oVirt')
        )
        foreach ($pair in $hosts) {
            if ($maker -match $pair[0]) { $virtual = $pair[1]; break }
        }
        $system.Virtual = if ($virtual) { 'Yes ({0})' -f $virtual } else { 'No' }
    }
    $facts.Virtual = [bool]$virtual
    if ($bios) {
        $system.Serial = Format-FirmwareText $bios.SerialNumber
        $system.BiosVendor = Format-FirmwareText $bios.Manufacturer
        $system.BiosVersion = Format-FirmwareText $bios.SMBIOSBIOSVersion
        $system.BiosDate = Format-ReportDate $bios.ReleaseDate -DateOnly
        if ($null -ne $bios.SMBIOSMajorVersion) { $system.Smbios = '{0}.{1}' -f $bios.SMBIOSMajorVersion, $bios.SMBIOSMinorVersion }
    }
    $facts.Serial = [string]$system.Serial
    if ($product) { $system.Uuid = Format-FirmwareText $product.UUID }
    if ($enclosure) {
        $system.AssetTag = Format-FirmwareText $enclosure.SMBIOSAssetTag
        $kinds = @{
            3 = 'Desktop'; 4 = 'Low-profile desktop'; 5 = 'Pizza box'; 6 = 'Mini tower'; 7 = 'Tower'; 8 = 'Portable'; 9 = 'Laptop'
            10 = 'Notebook'; 11 = 'Handheld'; 12 = 'Docking station'; 13 = 'All in one'; 14 = 'Sub-notebook'; 15 = 'Space-saving'
            16 = 'Lunch box'; 17 = 'Server'; 18 = 'Expansion chassis'; 19 = 'Sub-chassis'; 20 = 'Bus expansion chassis'
            21 = 'Peripheral chassis'; 22 = 'RAID chassis'; 23 = 'Rack server'; 24 = 'Sealed-case PC'; 25 = 'Multi-system chassis'
            28 = 'Blade'; 29 = 'Blade enclosure'; 30 = 'Tablet'; 31 = 'Convertible'; 32 = 'Detachable'; 33 = 'IoT gateway'
            34 = 'Embedded PC'; 35 = 'Mini PC'; 36 = 'Stick PC'
        }
        $type = @($enclosure.ChassisTypes | Where-Object { $_ }) | Select-Object -First 1
        if ($type) {
            $system.Chassis = if ($kinds.ContainsKey([int]$type)) { $kinds[[int]$type] } else { 'Type {0}' -f $type }
            $facts.Portable = ([int]$type -in 8, 9, 10, 11, 14, 30, 31, 32) -and -not $virtual
        }
    }
    $firmware = [string]$env:firmware_type
    if ($firmware -notin 'UEFI', 'Legacy') {
        $type = Get-RegistryValue 'HKLM:\SYSTEM\CurrentControlSet\Control' 'PEFirmwareType'
        $firmware = if ($type -eq 2) { 'UEFI' } elseif ($type -eq 1) { 'Legacy' } else { '' }
    }
    $system.Firmware = if ($firmware -eq 'Legacy') { 'Legacy BIOS' } else { $firmware }
    $facts.Firmware = $firmware
    $secure = Get-RegistryValue 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State' 'UEFISecureBootEnabled'
    if ($null -ne $secure) {
        $facts.SecureBoot = ([int]$secure -eq 1)
        $system.SecureBoot = Format-Flag $facts.SecureBoot 'On' 'Off'
    }
    $tpm = Get-ReportItem 'TPM' { Get-CimInstance -Namespace 'root\cimv2\Security\MicrosoftTpm' -ClassName Win32_Tpm | Select-Object -First 1 } -Quiet
    if ($tpm) {
        $version = (([string]$tpm.SpecVersion) -split ',')[0].Trim()
        $ready = ($tpm.IsEnabled_InitialValue -and $tpm.IsActivated_InitialValue)
        $system.Tpm = '{0}, {1}' -f $version, $(if ($ready) { 'ready' } else { 'not ready' })
    }
    else { $system.Tpm = 'None found' }
    if ($board) {
        $system.Board = (@((Format-FirmwareText $board.Manufacturer), (Format-FirmwareText $board.Product), (Format-FirmwareText $board.Version)) | Where-Object { $_ }) -join ' '
        $system.BoardSerial = Format-FirmwareText $board.SerialNumber
    }
    $Inventory.Fields.System = $system

    $processors = @(Get-ReportItem 'Processors' { Get-CimInstance Win32_Processor } | Where-Object { $_ })
    $loads = @($processors | Where-Object { $null -ne $_.LoadPercentage } | ForEach-Object { [double]$_.LoadPercentage })
    if ($loads.Count -gt 0) { $facts.CpuLoad = ($loads | Measure-Object -Average).Average }
    $rows = foreach ($cpu in $processors) {
        $cache = @()
        if ($cpu.L2CacheSize) { $cache += 'L2 ' + (Format-Size ([double]$cpu.L2CacheSize * 1KB)) }
        if ($cpu.L3CacheSize) { $cache += 'L3 ' + (Format-Size ([double]$cpu.L3CacheSize * 1KB)) }
        $virtualization = ''
        if ($cs -and $cs.HypervisorPresent) { $virtualization = 'In use: a hypervisor is running' }
        elseif ($null -ne $cpu.VirtualizationFirmwareEnabled) { $virtualization = Format-Flag $cpu.VirtualizationFirmwareEnabled 'On in the firmware' 'Off in the firmware' }
        [ordered]@{
            Name           = (([string]$cpu.Name) -replace '\s+', ' ').Trim()
            Maker          = [string]$cpu.Manufacturer
            Cores          = [string]$cpu.NumberOfCores
            Threads        = [string]$cpu.NumberOfLogicalProcessors
            Speed          = $(if ($cpu.MaxClockSpeed) { '{0:N0} MHz' -f $cpu.MaxClockSpeed } else { '' })
            Socket         = Format-FirmwareText $cpu.SocketDesignation
            Cache          = $cache -join ', '
            Virtualization = $virtualization
            Load           = $(if ($null -ne $cpu.LoadPercentage) { '{0}%' -f $cpu.LoadPercentage } else { '' })
        }
    }
    $Inventory.Tables.Processors = @($rows)

    $modules = @(Get-ReportItem 'Memory modules' { Get-CimInstance Win32_PhysicalMemory } -Quiet | Where-Object { $_ })
    $arrays = @(Get-ReportItem 'Memory slots' { Get-CimInstance Win32_PhysicalMemoryArray } -Quiet | Where-Object { $_ })
    $memory = [ordered]@{}
    $installed = 0.0
    foreach ($module in $modules) { $installed += [double]$module.Capacity }
    if ($installed -le 0 -and $cs) { $installed = [double]$cs.TotalPhysicalMemory }
    if ($installed -gt 0) { $memory.Installed = Format-Size $installed }
    if ($os) {
        $usable = [double]$os.TotalVisibleMemorySize * 1KB
        $free = [double]$os.FreePhysicalMemory * 1KB
        $memory.Usable = Format-Size $usable
        $memory.Free = Format-Size $free
        if ($usable -gt 0) {
            $facts.MemoryPercent = [Math]::Round(100 * ($usable - $free) / $usable)
            $memory.InUse = '{0:N0}%' -f $facts.MemoryPercent
        }
        $limit = [double]$os.TotalVirtualMemorySize * 1KB
        if ($limit -gt 0) { $memory.Commit = '{0} of {1}' -f (Format-Size ($limit - [double]$os.FreeVirtualMemory * 1KB)), (Format-Size $limit) }
    }
    $slots = 0
    $most = 0.0
    foreach ($array in $arrays) {
        $slots += [int]$array.MemoryDevices
        $capacity = if ($array.MaxCapacityEx) { [double]$array.MaxCapacityEx } else { [double]$array.MaxCapacity }
        $most += $capacity * 1KB
    }
    if ($slots -gt 0 -and $modules.Count -gt 0) { $memory.Slots = '{0} of {1} used' -f $modules.Count, $slots }
    if ($most -gt 0 -and $most -ge $installed) { $memory.Maximum = Format-Size $most }
    $pageFiles = @(Get-ReportItem 'Page file' { Get-CimInstance Win32_PageFileUsage } -Quiet | Where-Object { $_ })
    $texts = foreach ($file in $pageFiles) {
        '{0}: {1}, {2} in use' -f $file.Name, (Format-Size ([double]$file.AllocatedBaseSize * 1MB)), (Format-Size ([double]$file.CurrentUsage * 1MB))
    }
    $memory.PageFile = if ($texts) { @($texts) -join '; ' } else { 'None' }
    $Inventory.Fields.Memory = $memory

    $types = @{ 20 = 'DDR'; 21 = 'DDR2'; 22 = 'DDR2 FB-DIMM'; 24 = 'DDR3'; 26 = 'DDR4'; 27 = 'LPDDR'; 28 = 'LPDDR2'; 29 = 'LPDDR3'; 30 = 'LPDDR4'; 34 = 'DDR5'; 35 = 'LPDDR5' }
    $forms = @{ 8 = 'DIMM'; 9 = 'TSOP'; 11 = 'RIMM'; 12 = 'SODIMM'; 13 = 'SRIMM' }
    $rows = foreach ($module in $modules) {
        $speed = if ($module.ConfiguredClockSpeed) { $module.ConfiguredClockSpeed } else { $module.Speed }
        [ordered]@{
            Slot   = (@((Format-FirmwareText $module.DeviceLocator), (Format-FirmwareText $module.BankLabel)) | Where-Object { $_ }) -join ', '
            Size   = Format-Size ([double]$module.Capacity)
            Type   = $(if ($module.SMBIOSMemoryType -and $types.ContainsKey([int]$module.SMBIOSMemoryType)) { $types[[int]$module.SMBIOSMemoryType] } else { '' })
            Speed  = $(if ($speed) { '{0:N0} MHz' -f $speed } else { '' })
            Form   = $(if ($module.FormFactor -and $forms.ContainsKey([int]$module.FormFactor)) { $forms[[int]$module.FormFactor] } else { '' })
            Maker  = Format-FirmwareText $module.Manufacturer
            Part   = Format-FirmwareText $module.PartNumber
            Serial = Format-FirmwareText $module.SerialNumber
        }
    }
    $Inventory.Tables.MemoryModules = @($rows)

    $rows = foreach ($adapter in @(Get-ReportItem 'Graphics' { Get-CimInstance Win32_VideoController } -Quiet | Where-Object { $_ })) {
        $mode = ''
        if ($adapter.CurrentHorizontalResolution) {
            $mode = '{0} x {1}' -f $adapter.CurrentHorizontalResolution, $adapter.CurrentVerticalResolution
            if ($adapter.CurrentRefreshRate) { $mode += ', {0} Hz' -f $adapter.CurrentRefreshRate }
        }
        [ordered]@{
            Name       = [string]$adapter.Name
            Driver     = [string]$adapter.DriverVersion
            DriverDate = Format-ReportDate $adapter.DriverDate -DateOnly
            Memory     = $(if ($adapter.AdapterRAM) { Format-Size ([double]$adapter.AdapterRAM) } else { '' })
            Mode       = $mode
            Status     = [string]$adapter.Status
        }
    }
    $Inventory.Tables.Graphics = @($rows)

    $decode = { param($codes) (-join (@($codes) | Where-Object { $_ -gt 0 } | ForEach-Object { [char][int]$_ })).Trim() }
    $rows = foreach ($monitor in @(Get-ReportItem 'Monitors' { Get-CimInstance -Namespace 'root\wmi' -ClassName WmiMonitorID } -Quiet | Where-Object { $_ })) {
        [ordered]@{
            Maker  = (& $decode $monitor.ManufacturerName)
            Name   = (& $decode $monitor.UserFriendlyName)
            Serial = Format-FirmwareText (& $decode $monitor.SerialNumberID)
            Year   = $(if ($monitor.YearOfManufacture -gt 1980) { [string]$monitor.YearOfManufacture } else { '' })
        }
    }
    $Inventory.Tables.Monitors = @($rows)
}

function Add-InventorySystem {
    # Windows itself: version, set-up, clock, licence, power, and what it is doing right now
    param([hashtable]$Inventory, $Platform)
    $facts = $Inventory.Facts
    $os = Get-ReportItem 'Operating system' { Get-CimInstance Win32_OperatingSystem }
    $windows = [ordered]@{
        Caption      = [string]$Platform.Caption
        Edition      = '{0} ({1})' -f $Platform.EditionID, $Platform.InstallationType
        Release      = [string]$Platform.Release
        Build        = (@($Platform.Build, $Platform.UBR) | Where-Object { $null -ne $_ -and ([string]$_) -ne '' }) -join '.'
        Architecture = [string]$Platform.Architecture
        Variants     = (@($Platform.Variants) | Where-Object { $_ }) -join ', '
        Servicing    = $(if ($Platform.BaseBuild -ne $Platform.MaxBuild) { 'Builds {0} to {1}' -f $Platform.BaseBuild, $Platform.MaxBuild } else { 'Build {0}' -f $Platform.BaseBuild })
        Language     = [string]$Platform.Language
        Locale       = [string](Get-Culture).Name
        SystemDrive  = [string]$env:SystemDrive
        PowerShell   = [string]$PSVersionTable.PSVersion
    }
    if ($os) {
        $windows.Installed = Format-ReportDate $os.InstallDate
        $windows.LastBoot = Format-ReportDate $os.LastBootUpTime
        if ($os.LastBootUpTime) {
            $up = (Get-Date) - [datetime]$os.LastBootUpTime
            $windows.Uptime = Format-ReportSpan $up
            $facts.UptimeDays = [Math]::Floor($up.TotalDays)
        }
    }
    $windows.TimeZone = [string][TimeZoneInfo]::Local.DisplayName

    $source = [string](Get-NativeText (Join-Path $env:windir 'System32\w32tm.exe') @('/query', '/source') | Where-Object { $_.Trim() } | Select-Object -First 1)
    if (-not $source) {
        $type = Get-RegistryValue 'HKLM:\SYSTEM\CurrentControlSet\Services\W32Time\Parameters' 'Type'
        $server = Get-RegistryValue 'HKLM:\SYSTEM\CurrentControlSet\Services\W32Time\Parameters' 'NtpServer'
        $source = if ($type -eq 'NT5DS') { 'The domain (as configured; the time service was not running)' }
        elseif ($server) { '{0} (as configured; the time service was not running)' -f (([string]$server) -replace ',0x[0-9a-fA-F]+', '') }
        else { '' }
    }
    $windows.TimeSource = $source.Trim()
    # A virtual machine takes its time from its host, whatever the time service says
    if (-not $facts.Virtual) { $facts.TimeSource = $windows.TimeSource }

    $license = Get-ReportItem 'Activation' {
        Get-CimInstance SoftwareLicensingProduct -Filter "ApplicationID='55c92734-d682-4d71-983e-d6ec3f16059f' AND PartialProductKey IS NOT NULL" |
            Sort-Object { if ($_.LicenseStatus -eq 1) { 0 } else { 1 } } | Select-Object -First 1
    } -Quiet
    if ($license) {
        $states = @('Not activated', 'Activated', 'Grace period (not activated yet)', 'Grace period (the hardware changed)',
            'Grace period (not genuine)', 'Not activated (notification mode)', 'Extended grace period')
        $status = [int]$license.LicenseStatus
        $text = if ($status -lt $states.Count) { $states[$status] } else { 'State {0}' -f $status }
        if (([string]$license.Description) -match '(\S+) channel') { $text += ', {0} licence' -f ($Matches[1] -replace '_', ' ') }
        $windows.Activation = $text
        $facts.Activated = if ($status -eq 1) { $true } elseif ($status -in 0, 4, 5) { $false } else { $null }
        $facts.ActivationText = $text
    }

    $pending = @()
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') { $pending += 'updates or repairs to Windows components' }
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') { $pending += 'Windows Update' }
    $active = Get-RegistryValue 'HKLM:\SYSTEM\CurrentControlSet\Control\ComputerName\ActiveComputerName' 'ComputerName'
    $next = Get-RegistryValue 'HKLM:\SYSTEM\CurrentControlSet\Control\ComputerName\ComputerName' 'ComputerName'
    if ($active -and $next -and $active -ne $next) { $pending += 'a new computer name' }
    $boot = @(Get-RegistryValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' 'BootExecute')
    if (@($boot | Where-Object { $_ -match 'autochk\s+/' }).Count -gt 0) { $pending += 'a disk check before Windows starts' }
    $windows.PendingRestart = if ($pending) { 'Yes: ' + ($pending -join ', ') } else { 'No' }
    $facts.PendingRestart = $pending

    $release = Get-RegistryValue 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full' 'Release'
    if ($release) {
        $names = @(
            @(533320, '4.8.1'), @(528040, '4.8'), @(461808, '4.7.2'), @(461308, '4.7.1'), @(460798, '4.7'), @(394802, '4.6.2'),
            @(394254, '4.6.1'), @(393295, '4.6'), @(379893, '4.5.2'), @(378675, '4.5.1'), @(378389, '4.5')
        )
        foreach ($pair in $names) {
            if ([int]$release -ge $pair[0]) { $windows.DotNet = '{0} (release {1})' -f $pair[1], $release; break }
        }
    }
    $Inventory.Fields.Windows = $windows

    $power = [ordered]@{}
    $plan = Get-ReportItem 'Power plan' { Get-CimInstance -Namespace 'root\cimv2\power' -ClassName Win32_PowerPlan -Filter 'IsActive=TRUE' | Select-Object -First 1 } -Quiet
    if ($plan) { $power.Plan = [string]$plan.ElementName }
    $hibernate = Get-RegistryValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' 'HibernateEnabled'
    if ($null -ne $hibernate) { $power.Hibernate = Format-Flag ([int]$hibernate -eq 1) 'On' 'Off' }
    $fast = Get-RegistryValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' 'HiberbootEnabled'
    if ($null -ne $fast) { $power.FastStartup = Format-Flag ([int]$fast -eq 1 -and ($null -eq $hibernate -or [int]$hibernate -eq 1)) 'On' 'Off' }
    $battery = Get-ReportItem 'Battery' { Get-CimInstance Win32_Battery | Select-Object -First 1 } -Quiet
    if ($battery) {
        $onMains = ([int]$battery.BatteryStatus -in 2, 6, 7, 8, 9, 11)
        $power.Battery = '{0}%, {1}' -f $battery.EstimatedChargeRemaining, $(if ($onMains) { 'on mains power' } else { 'on battery' })
        $full = Get-ReportItem 'Battery capacity' { Get-WmiRow 'root\wmi' 'SELECT FullChargedCapacity FROM BatteryFullChargedCapacity' | Select-Object -First 1 } -Quiet
        $design = Get-ReportItem 'Battery design capacity' { Get-WmiRow 'root\wmi' 'SELECT DesignedCapacity FROM BatteryStaticData' | Select-Object -First 1 } -Quiet
        if ($full -and $design -and [double]$design.DesignedCapacity -gt 0) {
            $facts.BatteryHealth = [Math]::Min(100, [Math]::Round(100 * [double]$full.FullChargedCapacity / [double]$design.DesignedCapacity))
            $power.BatteryHealth = '{0:N0}%' -f $facts.BatteryHealth
        }
        $cycles = Get-ReportItem 'Battery charge cycles' { Get-WmiRow 'root\wmi' 'SELECT CycleCount FROM BatteryCycleCount' | Select-Object -First 1 } -Quiet
        if ($cycles -and [int]$cycles.CycleCount -gt 0) { $power.BatteryCycles = '{0:N0}' -f $cycles.CycleCount }
    }
    else { $power.Battery = 'None' }
    $Inventory.Fields.Power = $power

    $performance = [ordered]@{}
    if ($null -ne $facts.CpuLoad) { $performance.Cpu = '{0:N0}%' -f $facts.CpuLoad }
    if ($null -ne $facts.MemoryPercent) { $performance.Memory = '{0:N0}%' -f $facts.MemoryPercent }
    $processes = @(Get-ReportItem 'Processes' { Get-Process } | Where-Object { $_ })
    if ($processes.Count -gt 0) {
        $threads = 0
        $handles = 0
        foreach ($process in $processes) {
            try {
                $threads += $process.Threads.Count
                $handles += $process.HandleCount
            }
            catch { Write-Verbose ('Process {0} ended while it was read.' -f $process.Id) }
        }
        $performance.Processes = '{0:N0}' -f $processes.Count
        $performance.Threads = '{0:N0}' -f $threads
        $performance.Handles = '{0:N0}' -f $handles
    }
    $stability = Get-ReportItem 'Stability index' { Get-CimInstance Win32_ReliabilityStabilityMetrics -OperationTimeoutSec 20 | Sort-Object TimeGenerated -Descending | Select-Object -First 1 } -Quiet
    if ($stability -and $null -ne $stability.SystemStabilityIndex) { $performance.Stability = '{0:N1} of 10' -f $stability.SystemStabilityIndex }
    $Inventory.Fields.Performance = $performance

    $rows = foreach ($process in ($processes | Sort-Object WorkingSet64 -Descending | Select-Object -First 15)) {
        $started = ''
        $company = ''
        $cpu = ''
        try {
            if ($process.StartTime) { $started = Format-ReportDate $process.StartTime }
            if ($null -ne $process.TotalProcessorTime) { $cpu = Format-Duration $process.TotalProcessorTime.TotalSeconds }
            $company = [string]$process.Company
        }
        catch { Write-Verbose ('Process {0}: {1}' -f $process.Id, $_.Exception.Message) }
        [ordered]@{
            Name    = [string]$process.ProcessName
            Id      = [string]$process.Id
            Memory  = Format-Size ([double]$process.WorkingSet64)
            Cpu     = $cpu
            Started = $started
            Company = $company
        }
    }
    $Inventory.Tables.Processes = @($rows)
}

function Add-InventoryStorage {
    # The physical disks with what they report about their health, and the volumes on them
    param([hashtable]$Inventory)
    $facts = $Inventory.Facts
    $drives = @(Get-ReportItem 'Disk drives' { Get-CimInstance Win32_DiskDrive } | Where-Object { $_ })

    # The self-check (SMART) verdicts, by disk number. Not every disk answers: NVMe and virtual
    # disks usually do not.
    $verdict = @{}
    foreach ($entry in @(Get-ReportItem 'Disk self-check (SMART)' { Get-CimInstance -Namespace 'root\wmi' -ClassName MSStorageDriver_FailurePredictStatus } -Quiet | Where-Object { $_ })) {
        $instance = ([string]$entry.InstanceName).ToUpper()
        foreach ($drive in $drives) {
            $device = ([string]$drive.PNPDeviceID).ToUpper()
            if ($device -and $instance.StartsWith($device)) { $verdict[[string]$drive.Index] = [bool]$entry.PredictFailure }
        }
    }

    $rows = New-Object System.Collections.Generic.List[object]
    $diskFacts = New-Object System.Collections.Generic.List[object]
    $physical = @()
    if (Get-Command Get-PhysicalDisk -ErrorAction SilentlyContinue) {
        $physical = @(Get-ReportItem 'Physical disks' { Get-PhysicalDisk } -Quiet | Where-Object { $_ })
    }
    if ($physical.Count -gt 0) {
        $layouts = @{}
        foreach ($disk in @(Get-ReportItem 'Disk layout' { Get-Disk } -Quiet | Where-Object { $_ })) { $layouts[[string]$disk.Number] = [string]$disk.PartitionStyle }
        foreach ($disk in ($physical | Sort-Object DeviceId)) {
            $number = [string]$disk.DeviceId
            $counter = Get-ReportItem ('Reliability counters of disk {0}' -f $number) { $disk | Get-StorageReliabilityCounter } -Quiet
            $temperature = $null
            $wear = $null
            $hours = $null
            $readErrors = 0.0
            $writeErrors = 0.0
            if ($counter) {
                if ($null -ne $counter.Temperature -and [int]$counter.Temperature -gt 0) { $temperature = [int]$counter.Temperature }
                if ($null -ne $counter.Wear -and ([int]$counter.Wear -gt 0 -or [string]$disk.MediaType -eq 'SSD')) { $wear = [int]$counter.Wear }
                if ($null -ne $counter.PowerOnHours -and [double]$counter.PowerOnHours -gt 0) { $hours = [double]$counter.PowerOnHours }
                if ($null -ne $counter.ReadErrorsUncorrected) { $readErrors = [double]$counter.ReadErrorsUncorrected }
                if ($null -ne $counter.WriteErrorsUncorrected) { $writeErrors = [double]$counter.WriteErrorsUncorrected }
            }
            $health = [string]$disk.HealthStatus
            $fails = ($verdict.ContainsKey($number) -and $verdict[$number])
            $row = [ordered]@{
                Number      = $number
                Model       = (([string]$disk.FriendlyName) -replace '\s+', ' ').Trim()
                Media       = $(if ([string]$disk.MediaType -in 'SSD', 'HDD', 'SCM') { [string]$disk.MediaType } else { 'Unknown' })
                Bus         = [string]$disk.BusType
                Size        = Format-Size ([double]$disk.Size)
                Health      = $health
                Status      = (@($disk.OperationalStatus) | ForEach-Object { [string]$_ }) -join ', '
                Layout      = [string]$layouts[$number]
                Firmware    = ([string]$disk.FirmwareVersion).Trim()
                Serial      = Format-FirmwareText $disk.SerialNumber
                Temperature = $(if ($null -ne $temperature) { '{0} C' -f $temperature } else { '' })
                Wear        = $(if ($null -ne $wear) { '{0}%' -f $wear } else { '' })
                Hours       = $(if ($null -ne $hours) { '{0:N0} h' -f $hours } else { '' })
                Errors      = $(if ($counter -and $null -ne $counter.ReadErrorsUncorrected) { '{0:N0} / {1:N0}' -f $readErrors, $writeErrors } else { '' })
                Predicted   = $(if ($verdict.ContainsKey($number)) { Format-Flag $fails } else { '' })
            }
            $rows.Add($row)
            $fact = [pscustomobject]@{
                Name = $row.Model; Health = $(if ($health -in 'Warning', 'Unhealthy') { $health } else { $null }); Predict = $fails
                Wear = $wear; Temperature = $temperature; ReadErrors = $readErrors; WriteErrors = $writeErrors
            }
            $diskFacts.Add($fact)
        }
    }
    else {
        # Before Windows 8 and Server 2012: what WMI knows
        foreach ($drive in ($drives | Sort-Object Index)) {
            $number = [string]$drive.Index
            $fails = ($verdict.ContainsKey($number) -and $verdict[$number])
            $row = [ordered]@{
                Number    = $number
                Model     = (([string]$drive.Model) -replace '\s+', ' ').Trim()
                Bus       = [string]$drive.InterfaceType
                Size      = Format-Size ([double]$drive.Size)
                Status    = [string]$drive.Status
                Firmware  = ([string]$drive.FirmwareRevision).Trim()
                Serial    = Format-FirmwareText $drive.SerialNumber
                Predicted = $(if ($verdict.ContainsKey($number)) { Format-Flag $fails } else { '' })
            }
            $rows.Add($row)
            $fact = [pscustomobject]@{
                Name = $row.Model; Health = $(if ([string]$drive.Status -in 'Pred Fail', 'Error', 'Degraded') { [string]$drive.Status } else { $null }); Predict = $fails
                Wear = $null; Temperature = $null; ReadErrors = 0.0; WriteErrors = 0.0
            }
            $diskFacts.Add($fact)
        }
    }
    $Inventory.Tables.Disks = $rows.ToArray()
    $facts.Disks = $diskFacts.ToArray()

    $bitlocker = @{}
    foreach ($entry in @(Get-ReportItem 'BitLocker' { Get-CimInstance -Namespace 'root\cimv2\Security\MicrosoftVolumeEncryption' -ClassName Win32_EncryptableVolume } -Quiet | Where-Object { $_ })) {
        if ($entry.DriveLetter) { $bitlocker[[string]$entry.DriveLetter] = [int]$entry.ProtectionStatus }
    }
    $volumeFacts = New-Object System.Collections.Generic.List[object]
    $rows = New-Object System.Collections.Generic.List[object]
    $volumes = @(Get-ReportItem 'Volumes' { Get-CimInstance Win32_Volume -Filter 'DriveType=3' } | Where-Object { $_ })
    foreach ($volume in ($volumes | Sort-Object { if ($_.DriveLetter) { '0' + $_.DriveLetter } else { '1' + $_.Label } })) {
        $size = [double]$volume.Capacity
        $free = [double]$volume.FreeSpace
        $letter = [string]$volume.DriveLetter
        $state = ''
        if ($letter -and $bitlocker.ContainsKey($letter)) { $state = @('Off', 'On', 'Locked')[[Math]::Max(0, [Math]::Min(2, $bitlocker[$letter]))] }
        $row = [ordered]@{
            Drive       = $(if ($letter) { $letter } elseif ($volume.Label) { [string]$volume.Label } else { '(no letter)' })
            Label       = $(if ($letter) { [string]$volume.Label } else { '' })
            FileSystem  = [string]$volume.FileSystem
            Size        = Format-Size $size
            Used        = Format-Size ([Math]::Max(0.0, $size - $free))
            Free        = Format-Size $free
            FreePercent = $(if ($size -gt 0) { '{0:N1}%' -f (100 * $free / $size) } else { '' })
            BitLocker   = $state
            Dirty       = Format-Flag ([bool]$volume.DirtyBitSet)
            Cluster     = $(if ($volume.BlockSize) { Format-Size ([double]$volume.BlockSize) } else { '' })
        }
        $rows.Add($row)
        if ($letter) {
            $fact = [pscustomobject]@{ Drive = $letter; Size = $size; Free = $free; Dirty = [bool]$volume.DirtyBitSet }
            $volumeFacts.Add($fact)
        }
    }
    $Inventory.Tables.Volumes = $rows.ToArray()
    $facts.Volumes = $volumeFacts.ToArray()
    $facts.BitLockerSystem = if ($bitlocker.ContainsKey([string]$env:SystemDrive)) { $bitlocker[[string]$env:SystemDrive] -eq 1 } else { $null }
}

function Add-InventoryNetwork {
    # Names, adapters with their addresses, and what the machine shares
    param([hashtable]$Inventory)
    $network = [ordered]@{}
    $properties = Get-ReportItem 'Network names' { [Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties() }
    if ($properties) {
        $network.HostName = [string]$properties.HostName
        $network.DnsDomain = [string]$properties.DomainName
    }
    if (Get-Command Get-NetConnectionProfile -ErrorAction SilentlyContinue) {
        $categories = @(Get-ReportItem 'Network type' { Get-NetConnectionProfile } -Quiet | Where-Object { $_ })
        $network.Profiles = @($categories | ForEach-Object { '{0}: {1}' -f $_.Name, $_.NetworkCategory }) -join '; '
    }
    $proxy = @(Get-NativeText (Join-Path $env:windir 'System32\netsh.exe') @('winhttp', 'show', 'proxy'))
    $server = ''
    foreach ($line in $proxy) {
        if ($line -match 'Proxy Server\(s\)\s*:\s*(.+)$') { $server = $Matches[1].Trim() }
    }
    $network.Proxy = if ($server) { $server } elseif (@($proxy | Where-Object { $_ -match 'Direct access' }).Count -gt 0) { 'Direct access (no proxy)' } else { '' }
    $Inventory.Fields.Network = $network

    $configs = @{}
    foreach ($config in @(Get-ReportItem 'Network settings' { Get-CimInstance Win32_NetworkAdapterConfiguration } | Where-Object { $_ })) { $configs[[string]$config.Index] = $config }
    $states = @{
        0 = 'Disconnected'; 1 = 'Connecting'; 2 = 'Up'; 3 = 'Disconnecting'; 4 = 'Hardware not present'; 5 = 'Hardware disabled'
        6 = 'Hardware malfunction'; 7 = 'Cable unplugged'; 8 = 'Authenticating'; 9 = 'Authentication succeeded'
        10 = 'Authentication failed'; 11 = 'Invalid address'; 12 = 'Credentials required'
    }
    $adapters = @(Get-ReportItem 'Network adapters' { Get-CimInstance Win32_NetworkAdapter -Filter 'NetConnectionID IS NOT NULL' } | Where-Object { $_ })
    $rows = foreach ($adapter in ($adapters | Sort-Object NetConnectionID)) {
        $config = $configs[[string]$adapter.Index]
        $status = ''
        if ($adapter.ConfigManagerErrorCode -eq 22) { $status = 'Disabled' }
        elseif ($null -ne $adapter.NetConnectionStatus -and $states.ContainsKey([int]$adapter.NetConnectionStatus)) { $status = $states[[int]$adapter.NetConnectionStatus] }
        $speed = ''
        if ($status -eq 'Up' -and $adapter.Speed -and [double]$adapter.Speed -gt 0 -and [double]$adapter.Speed -lt 1e14) {
            $bits = [double]$adapter.Speed
            $speed = if ($bits -ge 1e9) { '{0:0.#} Gbps' -f ($bits / 1e9) } else { '{0:N0} Mbps' -f ($bits / 1e6) }
        }
        $v4 = @()
        $v6 = @()
        $gateway = ''
        $dns = ''
        $dhcp = ''
        if ($config) {
            $addresses = @($config.IPAddress)
            $masks = @($config.IPSubnet)
            for ($i = 0; $i -lt $addresses.Count; $i++) {
                $address = [string]$addresses[$i]
                if (-not $address) { continue }
                if ($address -match ':') { $v6 += $address; continue }
                $prefix = if ($i -lt $masks.Count) { ConvertTo-PrefixLength ([string]$masks[$i]) } else { $null }
                $v4 += $(if ($null -ne $prefix) { '{0}/{1}' -f $address, $prefix } else { $address })
            }
            $gateway = @($config.DefaultIPGateway | Where-Object { $_ }) -join ', '
            $dns = @($config.DNSServerSearchOrder | Where-Object { $_ }) -join ', '
            if ($config.IPEnabled) {
                $dhcp = if (-not $config.DHCPEnabled) { 'Set by hand' } elseif ($config.DHCPServer) { 'DHCP ({0})' -f $config.DHCPServer } else { 'DHCP' }
            }
        }
        [ordered]@{
            Name    = [string]$adapter.NetConnectionID
            Device  = [string]$adapter.Name
            Status  = $status
            Speed   = $speed
            Mac     = ([string]$adapter.MACAddress) -replace ':', '-'
            IPv4    = $v4 -join ', '
            IPv6    = $v6 -join ', '
            Gateway = $gateway
            Dns     = $dns
            Dhcp    = $dhcp
        }
    }
    $Inventory.Tables.Adapters = @($rows)

    $rows = foreach ($share in @(Get-ReportItem 'Shares' { Get-CimInstance Win32_Share } -Quiet | Where-Object { $_ } | Sort-Object Name)) {
        $type = [double]$share.Type
        $kind = if ($type -ge 2147483648) { 'Administrative share' } elseif ($type -eq 1) { 'Printer' } elseif ($type -eq 0) { 'Folder' } else { 'Other' }
        [ordered]@{ Name = [string]$share.Name; Path = [string]$share.Path; Description = [string]$share.Description; Kind = $kind }
    }
    $Inventory.Tables.Shares = @($rows)
}

function Add-InventorySecurity {
    # Antivirus, firewall and the other settings that protect the machine; accounts and profiles
    param([hashtable]$Inventory, $Platform)
    $facts = $Inventory.Facts
    $security = [ordered]@{}
    $defender = $null
    if (Get-Command Get-MpComputerStatus -ErrorAction SilentlyContinue) { $defender = Get-ReportItem 'Microsoft Defender' { Get-MpComputerStatus } -Quiet }
    # Windows Security lists the antivirus and firewall products on workstations only
    $products = @(Get-ReportItem 'Antivirus products' { Get-CimInstance -Namespace 'root\SecurityCenter2' -ClassName AntiVirusProduct } -Quiet | Where-Object { $_ -and $_.displayName })
    $others = @($products | ForEach-Object { [string]$_.displayName } | Where-Object { $_ -notmatch 'Windows Defender|Microsoft Defender' } | Sort-Object -Unique)
    if ($defender) {
        $enabled = [bool]$defender.AntivirusEnabled
        $realtime = [bool]$defender.RealTimeProtectionEnabled
        $passive = (([string]$defender.AMRunningMode) -match 'Passive|EDR')
        $security.Defender = if ($passive) { 'Passive: another antivirus is the active one' }
        elseif (-not $enabled) { 'Off' }
        elseif ($realtime) { 'On, real-time protection on' }
        else { 'On, but real-time protection is off' }
        # No verdict where another product may be doing the work: passive mode, or a server
        # (which has no list of antivirus products) with Defender off
        $facts.DefenderRealtime = if ($passive -or (-not $enabled -and $Platform.IsServer)) { $null } else { ($enabled -and $realtime) }
        if ($defender.AntivirusSignatureLastUpdated) {
            $age = [Math]::Max(0, [Math]::Floor(((Get-Date) - [datetime]$defender.AntivirusSignatureLastUpdated).TotalDays))
            $security.Signatures = '{0}, {1} ({2:N0} days old)' -f $defender.AntivirusSignatureVersion, (Format-ReportDate $defender.AntivirusSignatureLastUpdated -DateOnly), $age
            $facts.SignatureAgeDays = $age
        }
        $security.QuickScan = Format-ReportDate $defender.QuickScanEndTime
        $security.FullScan = if ($defender.FullScanEndTime) { Format-ReportDate $defender.FullScanEndTime } else { 'Never' }
        if ($null -ne $defender.IsTamperProtected) { $security.Tamper = Format-Flag ([bool]$defender.IsTamperProtected) 'On' 'Off' }
    }
    else { $security.Defender = 'Not running or not installed' }
    $security.Antivirus = @($products | ForEach-Object { [string]$_.displayName } | Sort-Object -Unique) -join ', '
    $facts.OtherAntivirus = $others

    $states = @()
    $off = @()
    if (Get-Command Get-NetFirewallProfile -ErrorAction SilentlyContinue) {
        foreach ($entry in @(Get-ReportItem 'Firewall' { Get-NetFirewallProfile -PolicyStore ActiveStore } -Quiet | Where-Object { $_ })) {
            $on = ([string]$entry.Enabled -eq 'True')
            $states += '{0} {1}' -f $entry.Name, $(if ($on) { 'on' } else { 'off' })
            if (-not $on) { $off += [string]$entry.Name }
        }
    }
    if ($states.Count -eq 0) {
        foreach ($pair in @(@('Domain', 'DomainProfile'), @('Private', 'StandardProfile'), @('Public', 'PublicProfile'))) {
            $value = Get-RegistryValue ('HKLM:\SOFTWARE\Policies\Microsoft\WindowsFirewall\' + $pair[1]) 'EnableFirewall'
            if ($null -eq $value) { $value = Get-RegistryValue ('HKLM:\SYSTEM\CurrentControlSet\Services\SharedAccess\Parameters\FirewallPolicy\' + $pair[1]) 'EnableFirewall' }
            if ($null -eq $value) { continue }
            $states += '{0} {1}' -f $pair[0], $(if ([int]$value -eq 1) { 'on' } else { 'off' })
            if ([int]$value -ne 1) { $off += $pair[0] }
        }
    }
    $security.Firewall = $states -join ', '
    $firewalls = @(Get-ReportItem 'Firewall products' { Get-CimInstance -Namespace 'root\SecurityCenter2' -ClassName FirewallProduct } -Quiet | Where-Object { $_ -and $_.displayName })
    if ($off.Count -gt 0 -and $firewalls.Count -gt 0) {
        $security.Firewall += ' (another firewall is registered: {0})' -f (@($firewalls | ForEach-Object { [string]$_.displayName } | Sort-Object -Unique) -join ', ')
        $off = @()
    }
    $facts.FirewallOff = $off

    $lua = Get-RegistryValue 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' 'EnableLUA'
    if ($null -ne $lua) {
        $facts.UacOn = ([int]$lua -ne 0)
        $security.Uac = Format-Flag $facts.UacOn 'On' 'Off'
    }
    $deny = Get-RegistryValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' 'fDenyTSConnections'
    if ($null -ne $deny) {
        if ([int]$deny -eq 0) {
            $nla = Get-RegistryValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp' 'UserAuthentication'
            $security.RemoteDesktop = if ([int]$nla -eq 1) { 'Allowed, sign-in before the session opens (NLA)' } else { 'Allowed, without NLA' }
        }
        else { $security.RemoteDesktop = 'Not allowed' }
    }
    if ($null -ne $facts.BitLockerSystem) { $security.BitLocker = Format-Flag $facts.BitLockerSystem 'On' 'Off' }

    $smb1 = $null
    if (Get-Command Get-SmbServerConfiguration -ErrorAction SilentlyContinue) {
        $smb = Get-ReportItem 'File sharing settings' { Get-SmbServerConfiguration } -Quiet
        if ($smb -and $null -ne $smb.EnableSMB1Protocol) { $smb1 = [bool]$smb.EnableSMB1Protocol }
    }
    if ($null -eq $smb1) {
        $value = Get-RegistryValue 'HKLM:\SYSTEM\CurrentControlSet\Services\LanmanServer\Parameters' 'SMB1'
        # No value: on by default up to Windows 10 1703 and Server 2016
        if ($null -ne $value) { $smb1 = ([int]$value -ne 0) } elseif ($Platform.Build -lt 16299) { $smb1 = $true }
    }
    if ($null -ne $smb1) {
        $security.Smb1 = Format-Flag $smb1 'On' 'Off'
        $facts.Smb1 = $smb1
    }

    $guard = Get-ReportItem 'Virtualization-based security' { Get-CimInstance -Namespace 'root\Microsoft\Windows\DeviceGuard' -ClassName Win32_DeviceGuard | Select-Object -First 1 } -Quiet
    if ($guard) {
        $state = @('Off', 'Switched on, not running', 'Running')[[Math]::Max(0, [Math]::Min(2, [int]$guard.VirtualizationBasedSecurityStatus))]
        $names = @{ 1 = 'Credential Guard'; 2 = 'memory integrity'; 3 = 'System Guard'; 4 = 'firmware protection'; 5 = 'kernel stack protection' }
        $running = @($guard.SecurityServicesRunning | Where-Object { $_ -and $names.ContainsKey([int]$_) } | ForEach-Object { $names[[int]$_] })
        $security.Vbs = if ($running.Count -gt 0) { '{0}: {1}' -f $state, ($running -join ', ') } else { $state }
    }

    $winlogon = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
    if ([string](Get-RegistryValue $winlogon 'AutoAdminLogon') -eq '1') {
        $account = [string](Get-RegistryValue $winlogon 'DefaultUserName')
        if (-not $account) { $account = 'an account' }
        $facts.AutoLogon = $account
        $security.AutoLogon = 'On, for {0}' -f $account
    }
    else { $security.AutoLogon = 'Off' }

    # The members of the built-in Administrators group, whatever it is called in this language
    $admins = @(Get-ReportItem 'Administrators' {
            $sid = New-Object Security.Principal.SecurityIdentifier('S-1-5-32-544')
            $groupName = $sid.Translate([Security.Principal.NTAccount]).Value.Split('\')[-1]
            $group = [ADSI]('WinNT://{0}/{1},group' -f $env:COMPUTERNAME, $groupName)
            foreach ($member in @($group.psbase.Invoke('Members'))) { [string]$member.GetType().InvokeMember('Name', 'GetProperty', $null, $member, $null) }
        } -Quiet | Where-Object { $_ })
    $security.Admins = $admins -join ', '
    $Inventory.Fields.Security = $security

    $rows = @()
    if ($Platform.ProductType -eq 2) {
        $ReportNotes.Add('Local accounts: this is a domain controller, so its accounts are the domain''s own and are not listed.')
    }
    elseif (Get-Command Get-LocalUser -ErrorAction SilentlyContinue) {
        $rows = foreach ($account in @(Get-ReportItem 'Local accounts' { Get-LocalUser } | Where-Object { $_ })) {
            $expires = if ($account.PasswordExpires) { Format-ReportDate $account.PasswordExpires -DateOnly } elseif ($account.PasswordLastSet) { 'Never' } else { '' }
            [ordered]@{
                Name            = [string]$account.Name
                Enabled         = Format-Flag ([bool]$account.Enabled)
                LastLogon       = Format-ReportDate $account.LastLogon
                PasswordSet     = Format-ReportDate $account.PasswordLastSet -DateOnly
                PasswordExpires = $expires
                Description     = [string]$account.Description
            }
        }
    }
    else {
        $rows = foreach ($account in @(Get-ReportItem 'Local accounts' { Get-CimInstance Win32_UserAccount -Filter 'LocalAccount=TRUE' } | Where-Object { $_ })) {
            [ordered]@{
                Name            = [string]$account.Name
                Enabled         = Format-Flag (-not $account.Disabled)
                PasswordExpires = $(if ($account.PasswordExpires) { '' } else { 'Never' })
                Description     = [string]$account.Description
            }
        }
    }
    $Inventory.Tables.Users = @($rows)
    $facts.Accounts = @($rows | ForEach-Object { [string]$_['Name'] })

    $rows = foreach ($entry in @(Get-ReportItem 'User profiles' { Get-CimInstance Win32_UserProfile -Filter 'Special=FALSE' } | Where-Object { $_ } | Sort-Object LocalPath)) {
        $account = [string]$entry.SID
        try { $account = (New-Object Security.Principal.SecurityIdentifier([string]$entry.SID)).Translate([Security.Principal.NTAccount]).Value }
        catch { Write-Verbose ('No account name for {0}: {1}' -f $entry.SID, $_.Exception.Message) }
        [ordered]@{
            Account  = $account
            Path     = [string]$entry.LocalPath
            LastUsed = Format-ReportDate $entry.LastUseTime
            Loaded   = Format-Flag ([bool]$entry.Loaded)
        }
    }
    $Inventory.Tables.Profiles = @($rows)
}

function Add-InventoryUpdate {
    # Where updates come from, what is installed and what Windows Update's own history says
    param([hashtable]$Inventory)
    $updates = [ordered]@{}
    $policy = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
    $server = Get-RegistryValue $policy 'WUServer'
    $useServer = Get-RegistryValue ($policy + '\AU') 'UseWUServer'
    $updates.Source = if ($server -and [int]$useServer -eq 1) { 'The organisation''s update server (WSUS): {0}' -f $server } else { 'Microsoft (Windows Update)' }
    $disabled = Get-RegistryValue ($policy + '\AU') 'NoAutoUpdate'
    $option = Get-RegistryValue ($policy + '\AU') 'AUOptions'
    $updates.Policy = if ([int]$disabled -eq 1) { 'Switched off by policy' }
    elseif ($null -eq $option) { 'Managed by Windows (no policy)' }
    else {
        switch ([int]$option) {
            2 { 'Policy: tell before downloading' }
            3 { 'Policy: download, then tell before installing' }
            4 { 'Policy: download and install on a schedule' }
            5 { 'Policy: the local administrator chooses' }
            7 { 'Policy: download, install and tell before restarting' }
            default { 'Policy: option {0}' -f $option }
        }
    }

    $hotfixes = @(Get-ReportItem 'Installed updates' { Get-HotFix } | Where-Object { $_ })
    $list = foreach ($fix in $hotfixes) {
        $when = $null
        try { if ($fix.InstalledOn) { $when = [datetime]$fix.InstalledOn } }
        catch { Write-Verbose ('No date for {0}: {1}' -f $fix.HotFixID, $_.Exception.Message) }
        [pscustomobject]@{ Id = [string]$fix.HotFixID; Kind = [string]$fix.Description; When = $when; By = [string]$fix.InstalledBy }
    }
    $list = @($list | Sort-Object When -Descending)
    $updates.Hotfixes = '{0:N0}' -f $list.Count
    $Inventory.Tables.Hotfixes = @($list | Select-Object -First 40 | ForEach-Object { [ordered]@{ Id = $_.Id; Kind = $_.Kind; Installed = (Format-ReportDate $_.When -DateOnly); By = $_.By } })

    $history = @(Get-UpdateHistory -Count 40 | Where-Object { $_ })
    $results = @{ 0 = 'Not started'; 1 = 'In progress'; 2 = 'Succeeded'; 3 = 'Succeeded with errors'; 4 = 'Failed'; 5 = 'Stopped part-way' }
    $rows = foreach ($entry in $history) {
        [ordered]@{
            Date   = Format-ReportDate $entry.Date
            Title  = $(if ($entry.Operation -eq 2) { 'Removed: ' + $entry.Title } else { [string]$entry.Title })
            Result = [string]$results[[int]$entry.Result]
            Code   = $(if ($entry.Result -in 3, 4, 5) { [string]$entry.Code } else { '' })
        }
    }
    $Inventory.Tables.UpdateHistory = @($rows)

    # The newest real update: not the daily definitions of Defender, which say nothing about
    # whether Windows itself is being updated
    $newest = $null
    foreach ($entry in $list) {
        if ($entry.When -and (-not $newest -or $entry.When -gt $newest)) { $newest = $entry.When }
    }
    foreach ($entry in $history) {
        if ($entry.Operation -ne 1 -or $entry.Result -notin 2, 3) { continue }
        if ($entry.Title -match 'Security Intelligence|Definition Update|Malicious Software Removal') { continue }
        if (-not $newest -or $entry.Date -gt $newest) { $newest = $entry.Date }
    }
    if ($newest) {
        $updates.LastInstall = Format-ReportDate $newest -DateOnly
        $Inventory.Facts.LastUpdateDays = [Math]::Max(0, [Math]::Floor(((Get-Date) - $newest).TotalDays))
    }
    $check = Get-ReportItem 'Last update check' { (New-Object -ComObject Microsoft.Update.AutoUpdate).Results.LastSearchSuccessDate } -Quiet
    if ($check -is [datetime]) { $updates.LastCheck = Format-ReportDate $check.ToLocalTime() }
    $updates.Repaired = Format-Flag ([bool]$UpdateRepaired)
    $Inventory.Fields.Updates = $updates
}

function Add-InventoryService {
    # Services, what starts with Windows, and the scheduled tasks that are not Windows' own
    param([hashtable]$Inventory)
    $services = @(Get-ReportItem 'Services' { Get-CimInstance Win32_Service } | Where-Object { $_ })
    $stopped = New-Object System.Collections.Generic.List[object]
    $bad = @()
    $waiting = 0
    foreach ($service in ($services | Where-Object { $_.StartMode -eq 'Auto' -and $_.State -ne 'Running' } | Sort-Object Name)) {
        $onDemand = Test-Path -LiteralPath ('HKLM:\SYSTEM\CurrentControlSet\Services\{0}\TriggerInfo' -f $service.Name)
        $code = [double]$service.ExitCode
        if (-not $onDemand) {
            $waiting++
            # 0 is a normal stop; 1077 means the service has not run since the last start
            if ($code -notin 0, 1077) { $bad += [string]$service.DisplayName }
        }
        $row = [ordered]@{
            Name     = [string]$service.Name
            Title    = [string]$service.DisplayName
            State    = [string]$service.State
            ExitCode = [string]$service.ExitCode
            Account  = [string]$service.StartName
            OnDemand = Format-Flag $onDemand
        }
        $stopped.Add($row)
    }
    $Inventory.Tables.ServicesStopped = $stopped.ToArray()
    $running = @($services | Where-Object { $_.State -eq 'Running' }).Count
    $Inventory.Fields.Services = [ordered]@{
        Running     = '{0:N0}' -f $running
        Stopped     = '{0:N0}' -f ($services.Count - $running)
        AutoStopped = '{0:N0}' -f $waiting
    }
    if ($bad.Count -gt 8) { $bad = @($bad | Select-Object -First 8) + ('{0} more' -f ($bad.Count - 8)) }
    $Inventory.Facts.StoppedServices = $bad

    # Services whose program is not Microsoft's
    $companyOf = @{}
    $other = New-Object System.Collections.Generic.List[object]
    foreach ($service in ($services | Sort-Object DisplayName)) {
        $file = ''
        $path = [string]$service.PathName
        if ($path -match '^\s*"([^"]+)"') { $file = $Matches[1] }
        elseif ($path -match '^\s*(.+?\.exe)(\s|$)') { $file = $Matches[1] }
        if (-not $file) { continue }
        $file = [Environment]::ExpandEnvironmentVariables($file)
        if (-not $companyOf.ContainsKey($file)) {
            $company = ''
            try {
                if (Test-Path -LiteralPath $file) { $company = [string][Diagnostics.FileVersionInfo]::GetVersionInfo($file).CompanyName }
            }
            catch { Write-Verbose ('No version information for {0}: {1}' -f $file, $_.Exception.Message) }
            $companyOf[$file] = $company
        }
        if ($companyOf[$file] -match 'Microsoft') { continue }
        $row = [ordered]@{
            Name    = [string]$service.Name
            Title   = [string]$service.DisplayName
            State   = [string]$service.State
            Start   = $(if ($service.StartMode -eq 'Auto') { 'Automatic' } else { [string]$service.StartMode })
            Account = [string]$service.StartName
            Path    = $file
        }
        $other.Add($row)
        if ($other.Count -ge 80) { break }
    }
    $Inventory.Tables.ServicesOther = $other.ToArray()

    $rows = foreach ($entry in @(Get-ReportItem 'Start-up programs' { Get-CimInstance Win32_StartupCommand } -Quiet | Where-Object { $_ } | Sort-Object Name)) {
        [ordered]@{ Name = [string]$entry.Name; Command = [string]$entry.Command; Location = [string]$entry.Location; User = [string]$entry.User }
    }
    $Inventory.Tables.Startup = @($rows)

    $rows = @()
    if (Get-Command Get-ScheduledTask -ErrorAction SilentlyContinue) {
        $tasks = @(Get-ReportItem 'Scheduled tasks' { Get-ScheduledTask } -Quiet | Where-Object { $_ -and $_.TaskPath -notlike '\Microsoft\*' } | Sort-Object TaskPath, TaskName | Select-Object -First 60)
        $rows = foreach ($task in $tasks) {
            $info = Get-ReportItem ('Task {0}' -f $task.TaskName) { $task | Get-ScheduledTaskInfo } -Quiet
            $ran = ($info -and $info.LastRunTime -and ([datetime]$info.LastRunTime).Year -gt 1999)
            [ordered]@{
                Name    = [string]$task.TaskName
                Path    = [string]$task.TaskPath
                State   = [string]$task.State
                LastRun = $(if ($ran) { Format-ReportDate $info.LastRunTime } else { 'Never' })
                Result  = $(if ($ran) { '0x{0:X}' -f [uint32]$info.LastTaskResult } else { '' })
                NextRun = $(if ($info) { Format-ReportDate $info.NextRunTime } else { '' })
            }
        }
    }
    $Inventory.Tables.Tasks = @($rows)
}

function Add-InventorySoftware {
    # Installed programs, Windows features, printers, and devices and drivers worth a look
    param([hashtable]$Inventory, $Platform)
    $seen = @{}
    $programs = New-Object System.Collections.Generic.List[object]
    foreach ($root in 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall') {
        foreach ($key in @(Get-ReportItem 'Installed programs' { Get-ChildItem -LiteralPath $root -ErrorAction SilentlyContinue } -Quiet | Where-Object { $_ })) {
            $name = [string]$key.GetValue('DisplayName')
            if (-not $name -or [string]$key.GetValue('SystemComponent') -eq '1' -or $key.GetValue('ParentKeyName')) { continue }
            $version = [string]$key.GetValue('DisplayVersion')
            $id = $name + '|' + $version
            if ($seen.ContainsKey($id)) { continue }
            $seen[$id] = $true
            $date = [string]$key.GetValue('InstallDate')
            $date = if ($date -match '^(\d{4})(\d{2})(\d{2})$') { '{0}-{1}-{2}' -f $Matches[1], $Matches[2], $Matches[3] } else { '' }
            $size = $key.GetValue('EstimatedSize')
            $row = [ordered]@{
                Name      = $name
                Version   = $version
                Publisher = [string]$key.GetValue('Publisher')
                Installed = $date
                Size      = $(if ($size) { Format-Size ([double]$size * 1KB) } else { '' })
            }
            $programs.Add($row)
        }
    }
    $Inventory.Tables.Software = @($programs | Sort-Object { [string]$_['Name'] })

    $rows = @()
    if ($Platform.IsServer -and (Get-Command Get-WindowsFeature -ErrorAction SilentlyContinue)) {
        $rows = foreach ($feature in @(Get-ReportItem 'Roles and features' { Get-WindowsFeature } -Quiet | Where-Object { $_ -and $_.Installed })) {
            [ordered]@{ Name = [string]$feature.Name; Title = [string]$feature.DisplayName; Kind = [string]$feature.FeatureType }
        }
    }
    else {
        $rows = foreach ($feature in @(Get-ReportItem 'Windows features' { Get-CimInstance Win32_OptionalFeature -Filter 'InstallState=1' } -Quiet | Where-Object { $_ } | Sort-Object Name)) {
            [ordered]@{ Name = [string]$feature.Name; Title = [string]$feature.Caption; Kind = 'Feature' }
        }
    }
    $Inventory.Tables.Features = @($rows)

    $states = @{ 3 = 'Ready'; 4 = 'Printing'; 5 = 'Warming up'; 6 = 'Stopped'; 7 = 'Offline' }
    $rows = foreach ($printer in @(Get-ReportItem 'Printers' { Get-CimInstance Win32_Printer } -Quiet | Where-Object { $_ } | Sort-Object Name)) {
        $state = if ($printer.WorkOffline) { 'Offline' } elseif ($states.ContainsKey([int]$printer.PrinterStatus)) { $states[[int]$printer.PrinterStatus] } else { '' }
        [ordered]@{
            Name    = [string]$printer.Name
            Driver  = [string]$printer.DriverName
            Port    = [string]$printer.PortName
            Default = Format-Flag ([bool]$printer.Default)
            Shared  = Format-Flag ([bool]$printer.Shared)
            Status  = $state
        }
    }
    $Inventory.Tables.Printers = @($rows)

    $deviceFacts = New-Object System.Collections.Generic.List[object]
    $rows = foreach ($device in @(Get-ReportItem 'Devices with a problem' { Get-CimInstance Win32_PnPEntity -Filter 'ConfigManagerErrorCode<>0' } | Where-Object { $_ } | Sort-Object Name)) {
        $code = [int]$device.ConfigManagerErrorCode
        $name = if ($device.Name) { [string]$device.Name } else { [string]$device.DeviceID }
        $meaning = Get-DeviceProblemText $code
        $fact = [pscustomobject]@{ Name = $name; Code = $code; Meaning = $meaning }
        $deviceFacts.Add($fact)
        [ordered]@{
            Name    = $name
            Class   = [string]$device.PNPClass
            Maker   = [string]$device.Manufacturer
            Code    = [string]$code
            Meaning = $meaning
            Id      = [string]$device.DeviceID
        }
    }
    $Inventory.Tables.ProblemDevices = @($rows)
    $Inventory.Facts.ProblemDevices = $deviceFacts.ToArray()

    $seen = @{}
    $drivers = New-Object System.Collections.Generic.List[object]
    foreach ($driver in @(Get-ReportItem 'Drivers' { Get-CimInstance Win32_PnPSignedDriver } -Quiet | Where-Object { $_ -and $_.DriverProviderName -and $_.DriverProviderName -notmatch '^Microsoft' -and $_.DeviceName })) {
        $id = '{0}|{1}' -f $driver.DeviceName, $driver.InfName
        if ($seen.ContainsKey($id)) { continue }
        $seen[$id] = $true
        $row = [ordered]@{
            Device   = [string]$driver.DeviceName
            Provider = [string]$driver.DriverProviderName
            Version  = [string]$driver.DriverVersion
            Date     = Format-ReportDate $driver.DriverDate -DateOnly
            Class    = [string]$driver.DeviceClass
            Inf      = [string]$driver.InfName
        }
        $drivers.Add($row)
    }
    $Inventory.Tables.Drivers = @($drivers | Sort-Object { [string]$_['Provider'] }, { [string]$_['Device'] } | Select-Object -First 80)
}

function Get-ReportInventory {
    # Everything the report's Machine section shows (Fields: group -> name -> text; Tables:
    # table -> rows), and the plain Facts that Get-MachineFinding turns into findings. The
    # keys are the ones $ReportCatalogText describes.
    param($Platform)
    $inventory = @{ Fields = @{}; Tables = @{}; Facts = @{} }
    # What is read, the function that reads it, and whether that function needs the platform profile
    $parts = @(
        @('The computer, its processors and memory', 'Add-InventoryMachine', $false),
        @('Windows, power and performance', 'Add-InventorySystem', $true),
        @('Disks and volumes', 'Add-InventoryStorage', $false),
        @('Network', 'Add-InventoryNetwork', $false),
        @('Security and accounts', 'Add-InventorySecurity', $true),
        @('Windows Update', 'Add-InventoryUpdate', $false),
        @('Services and tasks', 'Add-InventoryService', $false),
        @('Programs, features, devices and drivers', 'Add-InventorySoftware', $true)
    )
    $number = 0
    foreach ($part in $parts) {
        Set-UiProgress -Activity 'Reading the machine' -Status $part[0] -Percent (100.0 * $number / $parts.Count)
        $number++
        $arguments = @{ Inventory = $inventory }
        if ($part[2]) { $arguments['Platform'] = $Platform }
        try { $null = & $part[1] @arguments }
        catch { $ReportNotes.Add(('{0}: {1}' -f $part[0], $_.Exception.Message)) }
    }
    return $inventory
}

# Adds up the files of every folder on a volume, which PowerShell itself is far too slow for
# (C# 5, the compiler Windows PowerShell 5.1 has). One pass over the volume with FindFirstFileEx:
# sizes and file counts for the folders at the top and one level down, nothing kept below that.
# Junctions and symbolic links are not followed, so nothing is counted twice or off the volume;
# files that exist only in the cloud count as files of no size.
$FolderScanSource = @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;

namespace WinMaint
{
    public sealed class FolderSize
    {
        public string Path;
        public long Bytes;
        public long Files;
        public bool Partial;
    }

    public sealed class FolderScanResult
    {
        public List<FolderSize> Top = new List<FolderSize>();
        public List<FolderSize> Second = new List<FolderSize>();
        public long RootBytes;
        public long RootFiles;
        public long TotalBytes;
        public long TotalFiles;
        public long Folders;
        public long Unreadable;
        public bool TimedOut;
    }

    public static class FolderScan
    {
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct FindData
        {
            public uint Attributes;
            public uint CreationLow;
            public uint CreationHigh;
            public uint AccessLow;
            public uint AccessHigh;
            public uint WriteLow;
            public uint WriteHigh;
            public uint SizeHigh;
            public uint SizeLow;
            public uint Reserved0;
            public uint Reserved1;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)]
            public string Name;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 14)]
            public string ShortName;
        }

        private struct Frame
        {
            public string Path;
            public int Depth;
            public int Top;
            public int Second;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct Luid
        {
            public uint Low;
            public int High;
        }

        [StructLayout(LayoutKind.Sequential, Pack = 4)]
        private struct TokenPrivileges
        {
            public uint Count;
            public Luid Luid;
            public uint Attributes;
        }

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern IntPtr FindFirstFileExW(string name, int infoLevel, out FindData data, int searchOp, IntPtr filter, int flags);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool FindNextFileW(IntPtr handle, out FindData data);

        [DllImport("kernel32.dll")]
        private static extern bool FindClose(IntPtr handle);

        [DllImport("kernel32.dll")]
        private static extern bool CloseHandle(IntPtr handle);

        [DllImport("advapi32.dll", SetLastError = true)]
        private static extern bool OpenProcessToken(IntPtr process, uint access, out IntPtr token);

        [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool LookupPrivilegeValueW(string system, string name, out Luid luid);

        [DllImport("advapi32.dll", SetLastError = true)]
        private static extern bool AdjustTokenPrivileges(IntPtr token, bool disableAll, ref TokenPrivileges state, int length, IntPtr previous, IntPtr returned);

        private static readonly IntPtr Invalid = new IntPtr(-1);

        // Switches on a privilege this process holds but does not use by default. With
        // SeBackupPrivilege an administrator can list folders whose permissions leave
        // administrators out (other users' profiles, System Volume Information).
        public static bool EnablePrivilege(string name)
        {
            IntPtr token;
            if (!OpenProcessToken(Process.GetCurrentProcess().Handle, 0x0028, out token)) { return false; }
            try
            {
                TokenPrivileges state = new TokenPrivileges();
                state.Count = 1;
                state.Attributes = 2;
                if (!LookupPrivilegeValueW(null, name, out state.Luid)) { return false; }
                if (!AdjustTokenPrivileges(token, false, ref state, 0, IntPtr.Zero, IntPtr.Zero)) { return false; }
                return Marshal.GetLastWin32Error() == 0;
            }
            finally
            {
                CloseHandle(token);
            }
        }

        // root: the volume as \\?\C:\  seconds: when to give up (the folders not finished by
        // then are marked Partial)
        public static FolderScanResult Measure(string root, int seconds)
        {
            FolderScanResult result = new FolderScanResult();
            Stopwatch watch = Stopwatch.StartNew();
            Stack<Frame> stack = new Stack<Frame>();
            Frame first = new Frame();
            first.Path = root.EndsWith("\\") ? root : root + "\\";
            first.Depth = 0;
            first.Top = -1;
            first.Second = -1;
            stack.Push(first);
            // FindExInfoBasic and a large fetch: faster, from Windows 7 and Server 2008 R2
            bool basic = true;

            while (stack.Count > 0)
            {
                if (watch.Elapsed.TotalSeconds > seconds)
                {
                    result.TimedOut = true;
                    break;
                }
                Frame frame = stack.Pop();
                result.Folders++;
                FindData data;
                IntPtr handle = FindFirstFileExW(frame.Path + "*", basic ? 1 : 0, out data, 0, IntPtr.Zero, basic ? 2 : 0);
                if (handle == Invalid && basic && Marshal.GetLastWin32Error() == 87)
                {
                    basic = false;
                    handle = FindFirstFileExW(frame.Path + "*", 0, out data, 0, IntPtr.Zero, 0);
                }
                if (handle == Invalid)
                {
                    int error = Marshal.GetLastWin32Error();
                    if (error != 2 && error != 3 && error != 18) { result.Unreadable++; }
                    continue;
                }
                try
                {
                    do
                    {
                        uint attributes = data.Attributes;
                        if ((attributes & 0x10) != 0)
                        {
                            string name = data.Name;
                            if (name == "." || name == "..") { continue; }
                            // A reparse point that stands for another place (junction, symbolic
                            // link, mounted volume): not followed
                            if ((attributes & 0x400) != 0 && (data.Reserved0 & 0x20000000) != 0) { continue; }
                            Frame child = new Frame();
                            child.Path = frame.Path + name + "\\";
                            child.Depth = frame.Depth + 1;
                            child.Top = frame.Top;
                            child.Second = frame.Second;
                            if (frame.Depth == 0)
                            {
                                FolderSize folder = new FolderSize();
                                folder.Path = name;
                                result.Top.Add(folder);
                                child.Top = result.Top.Count - 1;
                            }
                            else if (frame.Depth == 1)
                            {
                                FolderSize folder = new FolderSize();
                                folder.Path = result.Top[frame.Top].Path + "\\" + name;
                                result.Second.Add(folder);
                                child.Second = result.Second.Count - 1;
                            }
                            stack.Push(child);
                        }
                        else
                        {
                            long size = 0;
                            // Offline, recall on open, recall on data access: the content is
                            // not on this disk
                            if ((attributes & 0x441000) == 0) { size = ((long)data.SizeHigh << 32) | (long)data.SizeLow; }
                            result.TotalBytes += size;
                            result.TotalFiles++;
                            if (frame.Top >= 0)
                            {
                                result.Top[frame.Top].Bytes += size;
                                result.Top[frame.Top].Files++;
                            }
                            else
                            {
                                result.RootBytes += size;
                                result.RootFiles++;
                            }
                            if (frame.Second >= 0)
                            {
                                result.Second[frame.Second].Bytes += size;
                                result.Second[frame.Second].Files++;
                            }
                        }
                    }
                    while (FindNextFileW(handle, out data));
                }
                finally
                {
                    FindClose(handle);
                }
            }

            foreach (Frame left in stack)
            {
                if (left.Top >= 0) { result.Top[left.Top].Partial = true; }
                if (left.Second >= 0) { result.Second[left.Second].Partial = true; }
            }
            return result;
        }
    }
}
'@

function Initialize-FolderScan {
    # Compiles the folder scanner once per session
    if ('WinMaint.FolderScan' -as [type]) { return }
    Add-Type -TypeDefinition $FolderScanSource -Language CSharp
}

function Get-ReportDiskUse {
    # For every fixed volume with a drive letter: how full it is, the size of each folder at
    # the top, the biggest folders one level down and, on the Windows volume, the size of each
    # user profile. One entry per volume, in the shape ConvertTo-ReportHtml draws.
    Initialize-FolderScan
    if (-not [WinMaint.FolderScan]::EnablePrivilege('SeBackupPrivilege')) {
        Write-Verbose 'The backup privilege could not be switched on; folders that administrators may not read are not counted.'
    }
    $disks = @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' | Where-Object { $_.DeviceID -match '^[A-Za-z]:$' } | Sort-Object DeviceID)
    $budget = [double]$ReportScanTotal
    $number = 0
    foreach ($disk in $disks) {
        $number++
        $drive = [string]$disk.DeviceID
        $entry = @{
            Drive = $drive; Label = [string]$disk.VolumeName; FileSystem = [string]$disk.FileSystem
            Size = [double]$disk.Size; Free = [double]$disk.FreeSpace
            Folders = @(); Subfolders = @(); Profiles = @(); Notes = @()
        }
        if ($entry.Size -le 0) {
            $entry.Notes = @('Windows could not read this volume.')
            $entry
            continue
        }
        $limit = [int][Math]::Floor([Math]::Min([double]$ReportScanSeconds, $budget))
        if ($limit -lt 5) {
            $entry.Notes = @('The folders of this drive were not measured: the time allowed for measuring was used up by the other drives.')
            $entry
            continue
        }
        Set-UiProgress -Activity 'Measuring folders' -Status ('Drive {0} ({1} of {2})' -f $drive, $number, $disks.Count)
        $timer = [Diagnostics.Stopwatch]::StartNew()
        try { $scan = [WinMaint.FolderScan]::Measure(('\\?\' + $drive + '\'), $limit) }
        catch {
            $entry.Notes = @('The folders of this drive could not be measured: {0}' -f $_.Exception.Message)
            $entry
            continue
        }
        $timer.Stop()
        $budget -= $timer.Elapsed.TotalSeconds

        $folders = New-Object System.Collections.Generic.List[object]
        foreach ($folder in $scan.Top) {
            if ($folder.Bytes -le 0 -and -not $folder.Partial) { continue }
            $item = [pscustomobject]@{ Name = [string]$folder.Path; Bytes = [double]$folder.Bytes; Files = [double]$folder.Files; Partial = [bool]$folder.Partial }
            $folders.Add($item)
        }
        if ($scan.RootBytes -gt 0) {
            # Mostly the page file, the hibernation file and the swap file
            $item = [pscustomobject]@{ Name = '(files in the root folder)'; Bytes = [double]$scan.RootBytes; Files = [double]$scan.RootFiles; Partial = $false }
            $folders.Add($item)
        }
        $entry.Folders = $folders.ToArray()
        $entry.Subfolders = @($scan.Second | Where-Object { $_.Bytes -gt 0 } | Sort-Object Bytes -Descending | Select-Object -First 15 | ForEach-Object {
                [pscustomobject]@{ Path = ($drive + '\' + $_.Path); Bytes = [double]$_.Bytes; Files = [double]$_.Files }
            })
        if ($drive -eq [string]$env:SystemDrive) {
            $prefix = (Split-Path $UsersRoot -Leaf) + '\'
            $entry.Profiles = @($scan.Second | Where-Object { $_.Bytes -gt 0 -and $_.Path.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase) } | ForEach-Object {
                    [pscustomobject]@{ Name = $_.Path.Substring($prefix.Length); Bytes = [double]$_.Bytes }
                })
        }
        $notes = @()
        if ($scan.TimedOut) { $notes += 'Measuring stopped after {0} seconds; the folders marked "at least" are bigger than shown.' -f $limit }
        if ($scan.Unreadable -gt 0) { $notes += '{0:N0} folder(s) could not be read and are not counted.' -f $scan.Unreadable }
        $entry.Notes = $notes
        Write-Info ('{0} {1:N0} files in {2:N0} folders, {3} in all, measured in {4:N1} s{5}' -f $drive, $scan.TotalFiles, $scan.Folders, (Format-Size $scan.TotalBytes), $timer.Elapsed.TotalSeconds, $(if ($scan.TimedOut) { ' (stopped at the time limit)' } else { '' }))
        $entry
    }
}

function Get-ReportEventHistory {
    # The critical, error and warning events of this machine, grouped by kind (source, ID and
    # level) with how often, when first and last, and the newest message. Read from:
    #   1. the live event logs,
    #   2. the archives Win-Maint keeps (<WorkFolder>\Logs\<run>\EventLogs: the Cleanup step
    #      exports every log there before it clears it), newest run first,
    #   3. the archives Windows makes itself when a log is set to archive when full.
    # An event that is in two places is counted once. From the Security log only failed
    # sign-ins and account lockouts are read. It stops at $ReportEventSeconds; what was not
    # read by then is said in Notes.
    $deadline = (Get-Date).AddSeconds($ReportEventSeconds)
    $invariant = [Globalization.CultureInfo]::InvariantCulture
    $serious = '*[System[(Level=1 or Level=2 or Level=3)]]'
    $signIns = '*[System[(EventID=4625 or EventID=4740)]]'
    $groups = @{}
    $seen = New-Object 'System.Collections.Generic.HashSet[string]'
    $days = @{}
    $counts = @{ Critical = 0; Error = 0; Warning = 0 }
    $levelNames = @{ 1 = 'Critical'; 2 = 'Error'; 3 = 'Warning' }
    $notes = New-Object System.Collections.Generic.List[string]
    $sources = New-Object System.Collections.Generic.List[object]
    $state = @{ First = $null; Last = $null; Files = 0; TimedOut = $false; Unreadable = 0; Cut = 0 }

    # Reads one live log (by name) or one archive file into the groups; returns what it added
    $read = {
        param([string]$Path, [bool]$IsFile, [bool]$IsSecurity)
        $added = @{ Events = 0; First = $null; Last = $null }
        $kind = if ($IsFile) { [Diagnostics.Eventing.Reader.PathType]::FilePath } else { [Diagnostics.Eventing.Reader.PathType]::LogName }
        $query = New-Object Diagnostics.Eventing.Reader.EventLogQuery($Path, $kind, $(if ($IsSecurity) { $signIns } else { $serious }))
        $query.ReverseDirection = $true
        $log = $null
        try {
            $log = New-Object Diagnostics.Eventing.Reader.EventLogReader($query)
            $number = 0
            while ($true) {
                if ($number -ge $ReportEventsPerFile) { $state.Cut++; break }
                if (($number % 200) -eq 0 -and (Get-Date) -gt $deadline) { $state.TimedOut = $true; break }
                $record = $log.ReadEvent()
                if ($null -eq $record) { break }
                $number++
                try {
                    if ($null -eq $record.TimeCreated) { continue }
                    $time = [datetime]$record.TimeCreated
                    if (-not $seen.Add(('{0}|{1}|{2}' -f $record.LogName, $record.RecordId, $time.Ticks))) { continue }
                    # A failed sign-in is an "audit failure", which has no level of its own
                    $level = if ($IsSecurity) { 3 } else { [int]$record.Level }
                    if ($level -lt 1 -or $level -gt 3) { continue }
                    $provider = [string]$record.ProviderName
                    $key = '{0}|{1}|{2}' -f $provider, $record.Id, $level
                    $group = $groups[$key]
                    if ($null -eq $group) {
                        $group = @{ Provider = $provider; Id = [int]$record.Id; Level = $level; Log = [string]$record.LogName; Count = 0; First = $time; Last = [datetime]::MinValue; Message = '' }
                        $groups[$key] = $group
                    }
                    $group['Count']++
                    if ($time -lt $group.First) { $group.First = $time }
                    if ($time -gt $group.Last) {
                        $group.Last = $time
                        # The text of the newest event of the kind. Windows builds it from the
                        # source's message file, which an archive from another time may lack.
                        $message = ''
                        try { $message = [string]$record.FormatDescription() }
                        catch { Write-Verbose ('No message text for {0} {1}: {2}' -f $provider, $record.Id, $_.Exception.Message) }
                        if (-not $message) {
                            try { $message = (@($record.Properties | ForEach-Object { [string]$_.Value }) | Where-Object { $_ }) -join '; ' }
                            catch { Write-Verbose ('No event data for {0} {1}: {2}' -f $provider, $record.Id, $_.Exception.Message) }
                        }
                        if ($message.Length -gt 1500) { $message = $message.Substring(0, 1500) + ' ...' }
                        if ($message) { $group.Message = $message }
                    }
                    $counts[$levelNames[$level]]++
                    $day = $time.ToString('yyyy-MM-dd', $invariant)
                    if (-not $days.ContainsKey($day)) { $days[$day] = @(0, 0, 0) }
                    $days[$day][$level - 1]++
                    $added.Events++
                    if ($null -eq $added.First -or $time -lt $added.First) { $added.First = $time }
                    if ($null -eq $added.Last -or $time -gt $added.Last) { $added.Last = $time }
                }
                finally { $record.Dispose() }
            }
        }
        catch {
            $state.Unreadable++
            Write-Verbose ('Event log {0} not read: {1}' -f $Path, $_.Exception.Message)
        }
        finally {
            if ($null -ne $log) { $log.Dispose() }
        }
        $state.Files++
        if ($added.First -and ($null -eq $state.First -or $added.First -lt $state.First)) { $state.First = $added.First }
        if ($added.Last -and ($null -eq $state.Last -or $added.Last -gt $state.Last)) { $state.Last = $added.Last }
        return $added
    }
    # Adds what one place gave to the table of sources
    $total = {
        param([string]$Name, [object[]]$Parts)
        $events = 0
        $from = $null
        $to = $null
        foreach ($part in $Parts) {
            $events += $part.Events
            if ($part.First -and ($null -eq $from -or $part.First -lt $from)) { $from = $part.First }
            if ($part.Last -and ($null -eq $to -or $part.Last -gt $to)) { $to = $part.Last }
        }
        $row = [ordered]@{
            Source = $Name; Files = ('{0:N0}' -f $Parts.Count); Events = ('{0:N0}' -f $events)
            From = (Format-ReportDate $from -DateOnly); To = (Format-ReportDate $to -DateOnly)
        }
        $sources.Add($row)
    }

    # 1. The live logs: System and Application first, the Security log last
    Set-UiProgress -Activity 'Reading the event history' -Status 'Live event logs'
    $live = @(Get-WinEvent -ListLog * -ErrorAction SilentlyContinue | Where-Object { $_.RecordCount -gt 0 -and [string]$_.LogType -in 'Administrative', 'Operational' })
    $order = { param($name) if ($name -eq 'System') { '0' } elseif ($name -eq 'Application') { '1' } elseif ($name -eq 'Security') { '9' } else { '5' + $name } }
    $parts = New-Object System.Collections.Generic.List[object]
    foreach ($entry in ($live | Sort-Object { & $order $_.LogName })) {
        if ($state.TimedOut) { break }
        $parts.Add((& $read ([string]$entry.LogName) $false ($entry.LogName -eq 'Security')))
    }
    & $total 'Live event logs' $parts.ToArray()

    # 2. Win-Maint's own archives, newest run first
    $runs = @(Get-ChildItem -LiteralPath (Join-Path $WorkFolder 'Logs') -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending)
    $skipped = 0
    foreach ($run in $runs) {
        $files = @(Get-ChildItem -LiteralPath (Join-Path $run.FullName 'EventLogs') -Filter '*.evtx' -File -ErrorAction SilentlyContinue | Sort-Object Name)
        if ($files.Count -eq 0) { continue }
        if ($state.TimedOut) { $skipped++; continue }
        Set-UiProgress -Activity 'Reading the event history' -Status ('Archive of the run {0}' -f $run.Name)
        $parts = New-Object System.Collections.Generic.List[object]
        foreach ($file in $files) {
            if ($state.TimedOut) { break }
            $parts.Add((& $read ([string]$file.FullName) $true ($file.BaseName -eq 'Security')))
        }
        & $total ('Win-Maint archive {0}' -f $run.Name) $parts.ToArray()
    }

    # 3. Archives Windows made itself
    $archives = @(Get-ChildItem -LiteralPath (Join-Path $env:windir 'System32\winevt\Logs') -Filter 'Archive-*.evtx' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
    if ($archives.Count -gt 0) {
        if ($state.TimedOut) { $skipped += $archives.Count }
        else {
            Set-UiProgress -Activity 'Reading the event history' -Status 'Archives made by Windows'
            $parts = New-Object System.Collections.Generic.List[object]
            foreach ($file in $archives) {
                if ($state.TimedOut) { break }
                $parts.Add((& $read ([string]$file.FullName) $true ($file.Name -like 'Archive-Security-*')))
            }
            & $total 'Archives made by Windows' $parts.ToArray()
        }
    }

    $notes.Add('From the Security log only failed sign-ins (4625) and account lockouts (4740) are read; they are counted as warnings.')
    if ($state.TimedOut) {
        $notes.Add(('Reading stopped after {0} seconds{1}; older events may be missing.' -f $ReportEventSeconds, $(if ($skipped -gt 0) { ', with {0} older archive(s) not read' -f $skipped } else { '' })))
    }
    if ($state.Cut -gt 0) { $notes.Add(('{0} log(s) held more than {1:N0} such events; only the newest {1:N0} of each were read.' -f $state.Cut, $ReportEventsPerFile)) }
    if ($state.Unreadable -gt 0) { $notes.Add(('{0} log(s) or archive file(s) could not be read.' -f $state.Unreadable)) }

    # Most serious first, then newest first
    $all = @($groups.Values | Sort-Object @{ Expression = { $_.Level } }, @{ Expression = { $_.Last }; Descending = $true })
    $kept = @($all | Select-Object -First $ReportEventGroups | ForEach-Object { [pscustomobject]$_ })
    return @{
        Groups = $kept; Counts = $counts; Days = $days; More = ($all.Count - $kept.Count); FilesRead = $state.Files
        First = $state.First; Last = $state.Last; Sources = $sources.ToArray(); Notes = $notes.ToArray()
    }
}

# --- The Report step, the file, and showing it
function Add-ReportProblem {
    # Notes a warning or an error raised inside a step (a warning box, an error box, a red
    # line) for the report's Problems section. Outside a step it notes nothing.
    param([ValidateSet('Warning', 'Error')][string]$Severity, [string]$Text)
    if (-not $ReportStep -or -not $Text) { return }
    $problem = [pscustomobject]@{ Severity = $Severity; Step = $ReportStep; Text = $Text }
    $ReportProblems.Add($problem)
}

function Invoke-ReportCollection {
    # The Report step: reads the machine for the report. It changes nothing on the machine, so
    # it runs in a preview exactly as in a real run. What it finds is kept in $ReportData until
    # Write-RunReport writes the file at the end of the run.
    param($Platform)
    $missed = @()
    $done = @()
    # Reading is no preview, even in a preview. The switch is turned off for the whole script
    # while the step runs, not only here: started with -File, the script's scope is the global
    # one, and that is where the Windows modules behind many Get- commands look for it. Left
    # on, they print "What if:" lines for their own housekeeping and while they load.
    $requested = $script:WhatIfPreference
    $script:WhatIfPreference = $false
    try {
        Write-Section 'Hardware, configuration and metrics'
        try {
            $inventory = Get-ReportInventory -Platform $Platform
            $ReportData.Inventory = $inventory
            $rows = 0
            foreach ($table in $inventory.Tables.Values) { $rows += @($table).Count }
            Write-Info ('{0} groups of settings and {1} tables with {2:N0} rows read.' -f $inventory.Fields.Count, $inventory.Tables.Count, $rows)
            $done += '{0} tables' -f $inventory.Tables.Count
        }
        catch {
            $missed += 'the machine details'
            $ReportData.InventoryNote = 'The machine details could not be read: {0}' -f $_.Exception.Message
            Write-Info $ReportData.InventoryNote Yellow
        }

        Write-Section 'Disk use by folder'
        try {
            $ReportData.DiskUse = @(Get-ReportDiskUse)
            $done += '{0} drive(s) measured' -f @($ReportData.DiskUse | Where-Object { @($_.Folders).Count -gt 0 }).Count
        }
        catch {
            $missed += 'the disk use by folder'
            $ReportData.DiskUseNote = 'The disk use by folder could not be measured: {0}' -f $_.Exception.Message
            Write-Info $ReportData.DiskUseNote Yellow
        }

        Write-Section 'Event history'
        try {
            $history = Get-ReportEventHistory
            $ReportData.Events = $history
            Write-Info ('{0:N0} critical, {1:N0} error and {2:N0} warning events of {3:N0} kinds, from {4:N0} logs and archive files.' -f $history.Counts.Critical, $history.Counts.Error, $history.Counts.Warning, (@($history.Groups).Count + $history.More), $history.FilesRead)
            $done += '{0:N0} kinds of event' -f (@($history.Groups).Count + $history.More)
        }
        catch {
            $missed += 'the event history'
            $ReportData.EventsNote = 'The event history could not be read: {0}' -f $_.Exception.Message
            Write-Info $ReportData.EventsNote Yellow
        }
    }
    finally { $script:WhatIfPreference = $requested }

    if ($missed) { Set-StepOutcome -Status Warning -Note ('could not read {0}' -f ($missed -join ', ')) }
    else { $script:StepNote = $done -join ', ' }
}

function Write-RunReport {
    # Writes the run's report (Win-Maint-Report.html in the run's log folder) from what the run
    # recorded and what the Report step collected, and returns its path. Called at the very end
    # of the run, after the transcript is closed: the transcript becomes the report's Log
    # section and is then deleted. If the report can't be written, the transcript stays.
    param($Platform, [datetime]$Started, $DiskBefore, $DiskAfter, [bool]$WillRestart, [string]$RestartText)
    # The report is the record of the run, like the transcript: it is written in a preview too
    $preview = [bool]$WhatIfPreference
    $WhatIfPreference = $false
    $path = Join-Path $RunLogFolder $ReportFileName
    try {
        if (-not $ReportCatalog) { $script:ReportCatalog = ConvertFrom-ReportCatalog $ReportCatalogText }
        if (-not $ReportGuides) { $script:ReportGuides = ConvertFrom-ReportGuide $ReportGuideText }
        if (-not $ReportTones) { $script:ReportTones = ConvertFrom-ReportTone $ReportToneText }

        $logFile = Join-Path $RunLogFolder 'Win-Maint.log'
        $log = @()
        if (Test-Path -LiteralPath $logFile) {
            $lines = [IO.File]::ReadAllLines($logFile)
            $log = @(ConvertFrom-RunTranscript -Line $lines -StepName @($StepDefinitions | ForEach-Object { $_.Name }) -Mark $ReportMarks)
        }

        $collected = @($StepResults | Where-Object { $_.Step -eq 'Report' -and $_.Status -ne 'Skipped' }).Count -gt 0
        $absent = if ($collected) { 'Not collected in this run.' } else { 'Not collected: the Report step was switched off for this run.' }
        $inventory = $ReportData.Inventory
        $facts = $null
        if ($inventory) { $facts = $inventory.Facts }
        else {
            # Without the Report step there is still the free space the run itself measured
            $volumes = foreach ($disk in @($DiskAfter)) {
                if ($disk) { [pscustomobject]@{ Drive = $disk.Drive; Size = [double]$disk.SizeGB * 1GB; Free = [double]$disk.FreeGB * 1GB; Dirty = $false } }
            }
            $facts = @{ Volumes = @($volumes) }
        }
        $findings = @(Get-MachineFinding -Facts $facts -WillRestart $WillRestart)
        $groups = @()
        if ($ReportData.Events) { $groups = @($ReportData.Events.Groups) }
        $problems = @(Get-ReportProblem -Steps $StepResults.ToArray() -Raised $ReportProblems.ToArray() -Findings $findings -EventGroups $groups -Guides $ReportGuides -Now (Get-Date))

        # The options as given, without the switches the window adds for its own use and
        # without the share link, which is not for a report that gets passed around
        $plumbing = @('UiEvents', 'UiRestart')
        if ($UiEvents) { $plumbing += 'NoCountdown', 'NoRestart' }
        $options = New-Object System.Collections.Generic.List[string]
        foreach ($bound in $BoundParameters.GetEnumerator()) {
            if ($bound.Key -in $plumbing) { continue }
            $text = '-' + $bound.Key
            if ($bound.Value -is [System.Management.Automation.SwitchParameter]) {
                if (-not $bound.Value.IsPresent) { continue }
            }
            elseif ($bound.Key -eq 'IsoShareUrl') { $text += $(if ($bound.Value) { ' (a share link)' } else { " ''" }) }
            else { $text += ' ' + [string]$bound.Value }
            $options.Add($text)
        }

        $system = ([string]$Platform.Caption) -replace '^Microsoft\s+', ''
        if ($Platform.Release -and $system -notmatch [regex]::Escape([string]$Platform.Release)) { $system += ' ' + $Platform.Release }
        $system = '{0}, build {1}.{2}, {3}' -f $system, $Platform.Build, $Platform.UBR, $Platform.Architecture
        $user = [Security.Principal.WindowsIdentity]::GetCurrent().Name

        # The other things in the run's folder, as links beside the report
        $files = foreach ($item in @(Get-ChildItem -LiteralPath $RunLogFolder -Force -ErrorAction SilentlyContinue | Sort-Object Name)) {
            if ($item.Name -in $ReportFileName, 'Win-Maint.log') { continue }
            if ($item.PSIsContainer) {
                $count = @(Get-ChildItem -LiteralPath $item.FullName -File -Recurse -Force -ErrorAction SilentlyContinue).Count
                @{ Name = $item.Name; Href = ([Uri]::EscapeDataString($item.Name) + '/'); Size = ('{0:N0} files' -f $count) }
            }
            else { @{ Name = $item.Name; Href = [Uri]::EscapeDataString($item.Name); Size = (Format-Size $item.Length) } }
        }

        # Names that are taken out of a question before it goes to an AI assistant
        $names = New-Object System.Collections.Generic.List[object]
        $addName = {
            param($name, [string]$with)
            $name = ([string]$name).Trim()
            if ($name.Length -lt 3 -or $name -in 'Administrator', 'Administrators', 'Guest', 'Public', 'Default', 'DefaultAccount', 'WDAGUtilityAccount', 'SYSTEM', 'user', 'Users', 'WORKGROUP') { return }
            $pair = @($name, $with)
            $names.Add($pair)
        }
        & $addName $Platform.ComputerName 'COMPUTER'
        $leaf = ($user -split '\\')[-1]
        & $addName $leaf 'user'
        if ($env:USERDOMAIN -and $env:USERDOMAIN -ne $Platform.ComputerName) { & $addName $env:USERDOMAIN 'DOMAIN' }
        if ($inventory) {
            & $addName $inventory.Facts.Serial 'SERIAL'
            foreach ($account in @($inventory.Facts.Accounts)) { & $addName $account 'user' }
            if ($inventory.Fields.Network) { & $addName $inventory.Fields.Network.DnsDomain 'DOMAIN' }
        }
        $scrub = @($names | Sort-Object { -([string]$_[0]).Length })

        $notes = New-Object System.Collections.Generic.List[string]
        foreach ($note in @($ReportNotes | Select-Object -Unique)) { $notes.Add([string]$note) }
        $report = @{
            Catalog = $ReportCatalog; Guides = $ReportGuides; Tones = $ReportTones; Missing = (New-Object System.Collections.Generic.List[string])
            Computer = [string]$Platform.ComputerName; System = $system
            Started = $Started; Ended = (Get-Date); Preview = $preview
            Interface = $(if ($UiEvents) { 'The Win-Maint window' } else { 'A console' }); User = $user
            Options = ($options -join ' '); Version = $ScriptVersion; WorkFolder = $WorkFolder; LogFolder = $RunLogFolder
            WillRestart = $WillRestart; RestartText = $RestartText
            Steps = $StepResults.ToArray(); Problems = $problems; Notices = $ReportNotices.ToArray()
            DiskBefore = @($DiskBefore); DiskAfter = @($DiskAfter); Files = @($files)
            DiskUse = @($ReportData.DiskUse); DiskUseNote = $(if ($ReportData.DiskUseNote) { $ReportData.DiskUseNote } else { $absent })
            Inventory = $inventory; InventoryNote = $(if ($ReportData.InventoryNote) { $ReportData.InventoryNote } else { $absent })
            Events = $ReportData.Events; EventsNote = $(if ($ReportData.EventsNote) { $ReportData.EventsNote } else { $absent })
            Log = $log; Notes = $notes; Scrub = $scrub
        }
        $html = ConvertTo-ReportHtml -Report $report
        if ($report.Missing.Count -gt 0) {
            # A field the catalog has no line for: say so in the report, so that it gets one
            $notes.Add(('Fields without a description yet: {0}.' -f ($report.Missing -join ', ')))
            $html = ConvertTo-ReportHtml -Report $report
        }
        [IO.File]::WriteAllText($path, $html, (New-Object Text.UTF8Encoding($true)))
        if (Test-Path -LiteralPath $logFile) { Remove-Item -LiteralPath $logFile -Force -ErrorAction SilentlyContinue -WhatIf:$false -Confirm:$false }
        return $path
    }
    catch {
        Write-Warning ('The report could not be written: {0}' -f $_.Exception.Message)
        Write-Verbose ([string]$_.ScriptStackTrace)
    }
}

function Test-ReportDesktop {
    # True when this session has a desktop with someone's Explorer on it, so that a report can
    # be shown: not session 0 (services, scheduled tasks, remote commands) and not Server Core
    $session = [Diagnostics.Process]::GetCurrentProcess().SessionId
    if ($session -eq 0 -or -not [Environment]::UserInteractive) { return $false }
    return (@(Get-Process -Name explorer -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $session }).Count -gt 0)
}

function Get-ReportViewer {
    # The SID of the person whose desktop this session shows: the owner of its Explorer, who
    # need not be the administrator this script runs as
    $session = [Diagnostics.Process]::GetCurrentProcess().SessionId
    $shell = Get-CimInstance Win32_Process -Filter ("Name='explorer.exe' AND SessionId={0}" -f $session) | Select-Object -First 1
    if (-not $shell) { return $null }
    $owner = Invoke-CimMethod -InputObject $shell -MethodName GetOwnerSid -WhatIf:$false -Confirm:$false
    return [string]$owner.Sid
}

function Open-Report {
    # Shows a report in the default browser of the person at the desktop. Through Explorer, so
    # that the browser starts as that person and not elevated, as this script is. Returns
    # whether there was a desktop to show it on.
    param([string]$Path)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $false }
    try {
        if (-not (Test-ReportDesktop)) { return $false }
        # Shown in a preview too. Set as a variable: Start-Process has no -WhatIf parameter in
        # Windows PowerShell 5.1 (it got one in PowerShell 7), so -WhatIf:$false would fail there.
        $WhatIfPreference = $false
        Start-Process -FilePath (Join-Path $env:windir 'explorer.exe') -ArgumentList (ConvertTo-ArgumentText $Path)
        return $true
    }
    catch {
        Write-Verbose ('The report was not opened: {0}' -f $_.Exception.Message)
        return $false
    }
}

function Register-ReportOpen {
    # Has a report shown at the next sign-in of the person at this desktop, for a run that ends
    # in a restart: a RunOnce entry of that person, which Windows removes when it has run.
    # Returns whether the entry was made.
    param([string]$Path)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $false }
    try {
        if (-not (Test-ReportDesktop)) { return $false }
        $sid = Get-ReportViewer
        if (-not $sid) { return $false }
        $command = '"{0}" "{1}"' -f (Join-Path $env:windir 'explorer.exe'), $Path
        $key = [Microsoft.Win32.Registry]::Users.CreateSubKey($sid + '\Software\Microsoft\Windows\CurrentVersion\RunOnce')
        try { $key.SetValue($ReportRunOnceName, $command, [Microsoft.Win32.RegistryValueKind]::String) }
        finally { $key.Close() }
        return $true
    }
    catch {
        Write-Verbose ('The report was not set to open at sign-in: {0}' -f $_.Exception.Message)
        return $false
    }
}

function Unregister-ReportOpen {
    # Takes back what Register-ReportOpen set up (the restart was cancelled)
    try {
        $sid = Get-ReportViewer
        if (-not $sid) { return }
        $key = [Microsoft.Win32.Registry]::Users.OpenSubKey($sid + '\Software\Microsoft\Windows\CurrentVersion\RunOnce', $true)
        if ($null -eq $key) { return }
        try { $key.DeleteValue($ReportRunOnceName, $false) }
        finally { $key.Close() }
    }
    catch { Write-Verbose ('The sign-in entry for the report was not removed: {0}' -f $_.Exception.Message) }
}
#endregion

#region Main
function Invoke-Maintenance {
    $startTime = Get-Date
    New-Item -Path $RunLogFolder -ItemType Directory -Force -WhatIf:$false -Confirm:$false | Out-Null
    $transcript = $false
    try {
        Start-Transcript -Path (Join-Path $RunLogFolder 'Win-Maint.log') -Force -WhatIf:$false -Confirm:$false | Out-Null
        $transcript = $true
    }
    catch {
        Write-Warning ('Could not start the transcript: {0}' -f $_.Exception.Message)
    }

    $restart = $false
    $failedCount = 0
    $diskBefore = @()
    $diskAfter = @()
    try {
        if (-not $UiEvents) { Clear-Host }
        Send-UiEvent meta @('logs', $RunLogFolder)

        Write-BoxedText -Title 'WIN-MAINT' -Messages @(
            'WINDOWS MAINTENANCE AND CLEANUP',
            ('Version {0}' -f $ScriptVersion),
            '',
            '(C) 2022-2026 David Andrews'
        ) -ForegroundColor White
        $edition = '{0} ({1})' -f $Platform.EditionID, $Platform.InstallationType
        if ($Platform.Variants) { $edition += ': ' + ($Platform.Variants -join ', ') }
        Write-BoxedText -Title 'SYSTEM DETECTION' -Messages @(
            ('Host:     {0}' -f $Platform.ComputerName),
            ('System:   {0}' -f $Platform.Caption),
            ('Release:  {0} {1}, build {2}.{3}, {4}' -f $Platform.Family, $Platform.Release, $Platform.Build, $Platform.UBR, $Platform.Architecture),
            ('Edition:  {0}' -f $edition),
            ('Image:    {0}' -f (Format-RepairSourceOrder)),
            ('ISO name: {0}' -f (Format-IsoNamePattern (Get-IsoNamePattern $Platform))),
            ('Logs:     {0}' -f $RunLogFolder)
        ) -ForegroundColor Green
        if ($WhatIfPreference) {
            Write-BoxedText -Title 'WHATIF' -Messages @('Nothing will be changed, downloaded or restarted.') -ForegroundColor Yellow
        }
        $undone = @(Invoke-PendingUndo)
        if ($undone) {
            Write-Info 'An earlier run was cut off. Put back what it had changed for its own use:' Yellow
            foreach ($line in $undone) { Write-Info ('  {0}' -f $line) Yellow }
        }

        Invoke-IntroTune
        if (-not $NoCountdown -and -not $WhatIfPreference) {
            Write-Host ''
            Write-Host 'Press CTRL-C to abort this script now...' -BackgroundColor Red -ForegroundColor Yellow
            for ($i = 15; $i -ge 0; $i--) {
                Write-Progress -Activity ('Starting in {0} seconds' -f $i) -Status 'Press CTRL-C to abort' -PercentComplete ((15 - $i) / 15 * 100)
                Start-Sleep -Seconds 1
            }
            Write-Progress -Activity 'Starting' -Completed
        }

        $diskBefore = @(Get-DiskUsage)

        foreach ($step in $StepDefinitions) {
            $skip = (Get-Variable -Name $step.Skip -ValueOnly).IsPresent
            Invoke-Step -Name $step.Name -Action $step.Action -Platform $Platform -Skip $skip
        }

        $diskAfter = @(Get-DiskUsage)
        Write-Summary -Platform $Platform -DiskBefore $diskBefore -DiskAfter $diskAfter -StartTime $startTime

        $failed = @($StepResults | Where-Object { $_.Status -eq 'Failed' })
        if ($failed) {
            Write-ErrorBox ('{0} step(s) failed; see the report.' -f $failed.Count)
        }
        else {
            Write-SuccessBox "DAVID'S SCRIPT HAS EXECUTED SUCCESSFULLY!"
        }
        $failedCount = $failed.Count
        $restart = -not $NoRestart -and -not $WhatIfPreference
        if (-not $restart -and -not $UiEvents) { Write-Info 'No restart (-NoRestart or -WhatIf).' DarkGray }
    }
    finally {
        if ($transcript) { Stop-Transcript | Out-Null }
    }

    # The report is written now, when the transcript is closed: the transcript is its Log section
    $willRestart = $restart -or ($UiRestart -and -not $WhatIfPreference)
    $restartText = if ($WhatIfPreference) { 'No: this was a preview' }
    elseif ($UiEvents -and $UiRestart) { 'Yes, 30 seconds after the run, unless it is cancelled in the window' }
    elseif ($UiEvents) { 'No: "Restart when finished" was not ticked' }
    elseif ($restart) { 'Yes, 10 seconds after the run' }
    else { 'No: -NoRestart was given' }
    $report = Write-RunReport -Platform $Platform -Started $startTime -DiskBefore $diskBefore -DiskAfter $diskAfter -WillRestart $willRestart -RestartText $restartText
    if ($report) {
        Send-UiEvent meta @('report', $report)
        Write-Info ('Report: {0}' -f $report) Cyan
    }
    Send-UiEvent done @([string]$failedCount)

    # Showing the report is the window's job when there is one. In the console it is shown
    # now, or at the next sign-in when the machine restarts first.
    if ($restart) {
        if ($report -and -not $NoReportOpen -and (Register-ReportOpen -Path $report)) { Write-Info 'The report opens at the next sign-in.' DarkGray }
        Invoke-RestartCountdown
    }
    elseif ($report -and -not $NoReportOpen -and -not $UiEvents) { $null = Open-Report -Path $report }
}

#endregion

#region Window
# The window is this same script acting as its own front end. It starts a second copy of the
# script as the engine (hidden, -NoGui -UiEvents) and reads the engine's output: plain lines go
# to the log pane, and ##WM| marker lines (see Send-UiEvent) drive the step list and the
# progress bars. The engine is the ordinary console run, so both modes do exactly the same work.
$WindowStepXaml = @'
        <Grid Margin="0,0,0,12">
          <Grid.ColumnDefinitions>
            <ColumnDefinition Width="Auto"/>
            <ColumnDefinition Width="Auto"/>
            <ColumnDefinition Width="*"/>
          </Grid.ColumnDefinitions>
          <CheckBox x:Name="chk@KEY@" IsChecked="True" Margin="0,3,6,0" VerticalAlignment="Top"/>
          <TextBlock x:Name="ico@KEY@" Grid.Column="1" Style="{StaticResource Glyph}" Text="&#x25CB;"/>
          <StackPanel Grid.Column="2">
            <TextBlock Style="{StaticResource StepName}" Text="@NAME@"/>
            <TextBlock x:Name="note@KEY@" Style="{StaticResource StepNote}" Text="@ABOUT@"/>
          </StackPanel>
        </Grid>
'@

$WindowVolumeXaml = @'
        <WrapPanel x:Name="pnlVolume" Margin="50,-6,0,12">
          <CheckBox x:Name="chkBootCheck" Content="Disk check at restart" IsChecked="True" Margin="0,0,14,5"
                    ToolTip="A full check (chkdsk /f) of every fixed drive. A drive in use, the Windows drive always, is checked at the next restart before Windows starts, so that restart takes longer. A drive nothing is using is checked during the run. Untick it to only scan the drives while Windows runs."/>
        </WrapPanel>
'@

$WindowUpdateXaml = @'
        <WrapPanel x:Name="pnlUpdate" Margin="50,-6,0,12">
          <CheckBox x:Name="chkUpdateRepair" Content="Repair Windows Update first" IsChecked="False" Margin="0,0,14,5"
                    ToolTip="Resets Windows Update before it looks for updates: stops the update services, sets the SoftwareDistribution and catroot2 folders aside so that Windows builds new ones, registers the update libraries again and starts the services. Tick it when updates fail or never arrive. The same reset is made without the tick when Windows Update is found not to be working. Afterwards the list of installed updates in Settings starts again from empty."/>
        </WrapPanel>
'@

$WindowCleanupXaml = @'
        <WrapPanel x:Name="pnlCleanup" Margin="50,-6,0,12">
          <CheckBox x:Name="chkEventLogs" Content="Event logs" IsChecked="True" Margin="0,0,14,5"/>
          <CheckBox x:Name="chkShadow" Content="Shadow copies" IsChecked="False" Margin="0,0,14,5"
                    ToolTip="Deletes all VSS shadow copies: the restore points and the previous versions of files. They are kept unless this is ticked."/>
          <CheckBox x:Name="chkProfiles" Content="Old profiles" IsChecked="True" Margin="0,0,14,5"/>
          <CheckBox x:Name="chkBrowser" Content="Browser caches" IsChecked="True" Margin="0,0,14,5"/>
          <CheckBox x:Name="chkRecycle" Content="Recycle bins" IsChecked="True" Margin="0,0,14,5"/>
        </WrapPanel>
'@

$WindowXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Win-Maint" Width="1080" Height="880" MinWidth="900" MinHeight="640"
        WindowStartupLocation="CenterScreen" Background="#FF15171C" Foreground="#FFE6E8EB"
        FontFamily="Segoe UI" FontSize="13" UseLayoutRounding="True">
  <Window.TaskbarItemInfo>
    <TaskbarItemInfo/>
  </Window.TaskbarItemInfo>
  <Window.Resources>
    <Style x:Key="Btn" TargetType="Button">
      <Setter Property="Foreground" Value="#FFE6E8EB"/>
      <Setter Property="Background" Value="#FF2B3039"/>
      <Setter Property="Padding" Value="18,8"/>
      <Setter Property="Margin" Value="8,0,0,0"/>
      <Setter Property="MinWidth" Value="104"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" Background="{TemplateBinding Background}" CornerRadius="4" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="bd" Property="Opacity" Value="0.85"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="bd" Property="Opacity" Value="0.7"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter TargetName="bd" Property="Opacity" Value="0.35"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="BtnPrimary" TargetType="Button" BasedOn="{StaticResource Btn}">
      <Setter Property="Background" Value="#FF2F7DE1"/>
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="#FFE6E8EB"/>
      <Setter Property="VerticalContentAlignment" Value="Center"/>
    </Style>
    <Style TargetType="ProgressBar">
      <Setter Property="Foreground" Value="#FF3B9EFF"/>
      <Setter Property="Background" Value="#FF2B3039"/>
      <Setter Property="BorderThickness" Value="0"/>
    </Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="Width" Value="12"/>
      <Setter Property="MinWidth" Value="12"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" IsDirectionReversed="True">
                <Track.Thumb>
                  <Thumb>
                    <Thumb.Template>
                      <ControlTemplate TargetType="Thumb">
                        <Border Background="#FF3A404B" CornerRadius="4" Margin="3,0"/>
                      </ControlTemplate>
                    </Thumb.Template>
                  </Thumb>
                </Track.Thumb>
              </Track>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Glyph" TargetType="TextBlock">
      <Setter Property="FontFamily" Value="Segoe UI Symbol"/>
      <Setter Property="FontSize" Value="15"/>
      <Setter Property="Width" Value="24"/>
      <Setter Property="TextAlignment" Value="Center"/>
      <Setter Property="Foreground" Value="#FF8B93A1"/>
      <Setter Property="VerticalAlignment" Value="Top"/>
    </Style>
    <Style x:Key="StepName" TargetType="TextBlock">
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
    </Style>
    <Style x:Key="StepNote" TargetType="TextBlock">
      <Setter Property="Foreground" Value="#FF8B93A1"/>
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="TextWrapping" Value="Wrap"/>
      <Setter Property="Margin" Value="0,1,0,0"/>
    </Style>
    <Style x:Key="Caption" TargetType="TextBlock">
      <Setter Property="Foreground" Value="#FF8B93A1"/>
      <Setter Property="FontSize" Value="11"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Margin" Value="0,0,0,10"/>
    </Style>
  </Window.Resources>
  <Grid Margin="22,18,22,18">
    <Grid.RowDefinitions>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="*"/>
      <RowDefinition Height="Auto"/>
    </Grid.RowDefinitions>

    <Grid Grid.Row="0">
      <Grid.ColumnDefinitions>
        <ColumnDefinition Width="*"/>
        <ColumnDefinition Width="Auto"/>
      </Grid.ColumnDefinitions>
      <StackPanel>
        <StackPanel Orientation="Horizontal">
          <TextBlock Text="Win-Maint" FontSize="26" FontWeight="SemiBold"/>
          <TextBlock x:Name="txtCopyright" Foreground="#FF87CEFA" FontSize="13" Margin="14,0,0,5" VerticalAlignment="Bottom"/>
        </StackPanel>
        <TextBlock x:Name="txtSubtitle" Foreground="#FF8B93A1" Text="Windows maintenance"/>
      </StackPanel>
      <StackPanel Grid.Column="1" HorizontalAlignment="Right">
        <TextBlock x:Name="txtMachine" FontSize="15" FontWeight="SemiBold" TextAlignment="Right"/>
        <TextBlock x:Name="txtSystem" Foreground="#FFC8CCD4" TextAlignment="Right"/>
        <TextBlock x:Name="txtEdition" Foreground="#FF8B93A1" TextAlignment="Right"/>
      </StackPanel>
    </Grid>

    <Border Grid.Row="1" Background="#FF1E2229" CornerRadius="6" Padding="18,14" Margin="0,16,0,16">
      <StackPanel>
        <Grid>
          <Grid.ColumnDefinitions>
            <ColumnDefinition Width="*"/>
            <ColumnDefinition Width="Auto"/>
          </Grid.ColumnDefinitions>
          <TextBlock x:Name="txtActivity" FontSize="16" FontWeight="SemiBold" TextTrimming="CharacterEllipsis" Text="Ready"/>
          <TextBlock x:Name="txtElapsed" Grid.Column="1" Foreground="#FF8B93A1" VerticalAlignment="Bottom"/>
        </Grid>
        <ProgressBar x:Name="barActivity" Height="10" Margin="0,10,0,6" Minimum="0" Maximum="100"/>
        <TextBlock x:Name="txtStatus" Foreground="#FFC8CCD4" TextTrimming="CharacterEllipsis" Text=" "/>
        <Grid Margin="0,12,0,0">
          <Grid.ColumnDefinitions>
            <ColumnDefinition Width="Auto"/>
            <ColumnDefinition Width="*"/>
          </Grid.ColumnDefinitions>
          <TextBlock x:Name="txtOverall" Foreground="#FF8B93A1" FontSize="12" Width="110" VerticalAlignment="Center" Text="Overall"/>
          <ProgressBar x:Name="barOverall" Grid.Column="1" Height="5" Minimum="0" Maximum="100" Foreground="#FF6CCB5F"/>
        </Grid>
      </StackPanel>
    </Border>

    <Grid Grid.Row="2">
      <Grid.ColumnDefinitions>
        <ColumnDefinition Width="340"/>
        <ColumnDefinition Width="*"/>
      </Grid.ColumnDefinitions>
      <ScrollViewer VerticalScrollBarVisibility="Auto" Margin="0,0,16,0">
        <StackPanel x:Name="pnlOptions">
          <TextBlock Style="{StaticResource Caption}" Text="STEPS"/>
@STEPS@
          <Border Height="1" Background="#FF2B3039" Margin="0,2,0,14"/>
          <CheckBox x:Name="chkRestart" Content="Restart when finished" IsChecked="True" Margin="0,0,0,8"/>
          <CheckBox x:Name="chkPreview" Content="Preview only (change nothing)" Margin="0,0,0,8"/>
          <CheckBox x:Name="chkOpenReport" Content="Open the report when done" IsChecked="True" Margin="0,0,0,8"
                    ToolTip="Shows the run's report in the browser when the run ends. If the machine restarts first, the report opens at the next sign-in."/>
        </StackPanel>
      </ScrollViewer>
      <Border Grid.Column="1" Background="#FF0E1014" CornerRadius="6" Padding="4">
        <RichTextBox x:Name="rtbLog" IsReadOnly="True" Background="Transparent" Foreground="#FFC8CCD4"
                     BorderThickness="0" FontFamily="Consolas" FontSize="12.5" Padding="6"
                     VerticalScrollBarVisibility="Auto">
          <RichTextBox.Resources>
            <Style TargetType="Paragraph">
              <Setter Property="Margin" Value="0"/>
            </Style>
          </RichTextBox.Resources>
          <FlowDocument/>
        </RichTextBox>
      </Border>
    </Grid>

    <Grid Grid.Row="3" Margin="0,16,0,0">
      <Grid.ColumnDefinitions>
        <ColumnDefinition Width="*"/>
        <ColumnDefinition Width="Auto"/>
      </Grid.ColumnDefinitions>
      <TextBlock x:Name="txtFooter" Foreground="#FF8B93A1" VerticalAlignment="Center" TextWrapping="Wrap"/>
      <StackPanel Grid.Column="1" Orientation="Horizontal">
        <Button x:Name="btnReport" Style="{StaticResource Btn}" Content="Open report"
                ToolTip="The report of this run, or of the last run before it."/>
        <Button x:Name="btnLogs" Style="{StaticResource Btn}" Content="Open logs"/>
        <Button x:Name="btnStop" Style="{StaticResource Btn}" Content="Stop" IsEnabled="False"/>
        <Button x:Name="btnStart" Style="{StaticResource BtnPrimary}" Content="Start"/>
        <Button x:Name="btnClose" Style="{StaticResource Btn}" Content="Close"/>
      </StackPanel>
    </Grid>
  </Grid>
</Window>
'@

function Test-GuiAvailable {
    # The window is for a person who started the script at a desktop. Everything else (-NoGui,
    # -Confirm, remote sessions, scheduled tasks in session 0, redirected output, Server Core
    # without WPF) runs in the console.
    if ($NoGui -or $UiEvents) { return $false }
    if ($BoundParameters.ContainsKey('Confirm')) { return $false }
    if ($Host.Name -ne 'ConsoleHost') { return $false }
    if (-not [Environment]::UserInteractive) { return $false }
    if ([Diagnostics.Process]::GetCurrentProcess().SessionId -eq 0) { return $false }
    if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne [Threading.ApartmentState]::STA) { return $false }
    try {
        if ([Console]::IsOutputRedirected) { return $false }
        Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml -ErrorAction Stop
    }
    catch {
        Write-Verbose ('No window on this system: {0}' -f $_.Exception.Message)
        return $false
    }
    return $true
}

function Initialize-NativeWindow {
    # The few window calls WPF has no wrapper for
    if ('WinMaint.NativeWindow' -as [type]) { return }
    Add-Type -Namespace WinMaint -Name NativeWindow -MemberDefinition @'
[DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
[DllImport("user32.dll")] public static extern IntPtr GetAncestor(IntPtr hWnd, uint flags);
[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr hWnd, int attribute, ref int value, int size);
'@
}

function Set-ConsoleWindowVisible {
    # Takes the console window the script was started in off the screen while the window is up,
    # and puts it back afterwards. Only when the console was opened just to run this script
    # (-File). A classic console window is hidden. A Windows Terminal window, which may hold
    # other tabs, is minimized.
    param([bool]$Visible)
    if (@([Environment]::GetCommandLineArgs()) -notcontains '-File') { return }
    try {
        Initialize-NativeWindow
        $console = [WinMaint.NativeWindow]::GetConsoleWindow()
        if ($console -eq [IntPtr]::Zero) { return }
        # Under Windows Terminal the console window is an invisible stand-in owned by the
        # terminal's own window (GA_ROOTOWNER = 3)
        $owner = [WinMaint.NativeWindow]::GetAncestor($console, 3)
        if ($owner -ne [IntPtr]::Zero -and $owner -ne $console) {
            $command = if ($Visible) { 9 } else { 6 }    # restore, minimize
            [void][WinMaint.NativeWindow]::ShowWindow($owner, $command)
        }
        else {
            $command = if ($Visible) { 5 } else { 0 }    # show, hide
            [void][WinMaint.NativeWindow]::ShowWindow($console, $command)
        }
    }
    catch { Write-Verbose ('Console window not changed: {0}' -f $_.Exception.Message) }
}

function ConvertTo-ArgumentText {
    # One command-line argument, quoted the way Windows programs take it apart again
    param([string]$Value)
    $escaped = $Value -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1'
    return '"' + $escaped + '"'
}

function Add-GuiLogLine {
    param([string]$Text, [string]$Color = 'Gray', [switch]$Heading)
    $brush = $Gui.Brushes[$Color]
    if (-not $brush) { $brush = $Gui.Brushes['Gray'] }
    $run = New-Object Windows.Documents.Run($Text)
    $run.Foreground = $brush
    $paragraph = New-Object Windows.Documents.Paragraph
    if ($Heading) {
        $run.FontWeight = [Windows.FontWeights]::Bold
        $paragraph.Margin = New-Object Windows.Thickness(0, 9, 0, 2)
    }
    $paragraph.Inlines.Add($run)
    $blocks = $Gui.Ui.rtbLog.Document.Blocks
    $blocks.Add($paragraph)
    if ($blocks.Count -gt 6000) { [void]$blocks.Remove($blocks.FirstBlock) }
}

function Set-GuiStep {
    # Shows a step's state in the step list: Pending, Running, OK, Warning, Failed or Skipped
    param([string]$Name, [string]$Status, [string]$Note)
    $step = $StepDefinitions | Where-Object { $_.Name -eq $Name } | Select-Object -First 1
    if (-not $step) { return }
    $look = switch ($Status) {
        'Running' { @([char]0x25B6, 'Cyan') }
        'OK' { @([char]0x2713, 'Green') }
        'Warning' { @('!', 'Yellow') }
        'Failed' { @([char]0x2715, 'Red') }
        'Skipped' { @([char]0x2013, 'DarkGray') }
        default { @([char]0x25CB, 'DarkGray') }
    }
    $icon = $Gui.Ui['ico' + $step.Key]
    $icon.Text = [string]$look[0]
    $icon.Foreground = $Gui.Brushes[$look[1]]
    $icon.FontWeight = if ($Status -eq 'Warning') { [Windows.FontWeights]::Bold } else { [Windows.FontWeights]::Normal }
    $noteBox = $Gui.Ui['note' + $step.Key]
    $noteBox.Text = if ($Note) { $Note } else { $step.About }
    $noteBox.Foreground = if ($Status -in 'Warning', 'Failed') { $Gui.Brushes[$look[1]] } else { $Gui.Brushes['DarkGray'] }
}

function Set-GuiOverall {
    $s = $Gui.State
    $fraction = if ($s.TotalSteps -gt 0) { [Math]::Min(1.0, $s.StepsDone / $s.TotalSteps) } else { 0 }
    $Gui.Ui.barOverall.Value = 100 * $fraction
    $Gui.Window.TaskbarItemInfo.ProgressValue = $fraction
    if ($s.Phase -eq 'Running' -and $s.TotalSteps -gt 0) {
        $Gui.Ui.txtOverall.Text = 'Step {0} of {1}' -f ([Math]::Min($s.TotalSteps, $s.StepsDone + 1)), $s.TotalSteps
    }
}

function Read-GuiLine {
    # One line of engine output: a ##WM| marker, or text for the log pane
    param([string]$Line, [switch]$IsError)
    $s = $Gui.State
    $u = $Gui.Ui
    $Line = $Line.TrimStart([char]0xFEFF)
    # Windows PowerShell can send progress records down the error stream as XML; not for the log
    if ($IsError -and $Line -match '^(#< CLIXML|<Objs )') { return }
    if ($Line.StartsWith('##WM|')) {
        $f = $Line.Substring(5).Split('|')
        $rest = { param([int]$from) if ($f.Count -gt $from) { $f[$from..($f.Count - 1)] -join '|' } else { '' } }
        switch ($f[0]) {
            'skip' { $s.SkipLines = [int]$f[1] }
            'color' { $s.NextColor = $f[1] }
            'box' { if ($f.Count -gt 2 -and $f[2]) { Add-GuiLogLine -Text (& $rest 2) -Color $f[1] -Heading } }
            'boxline' { Add-GuiLogLine -Text ('  ' + (& $rest 2)) -Color $f[1] }
            'meta' {
                if ($f[1] -eq 'logs') { $s.LogFolder = (& $rest 2) }
                elseif ($f[1] -eq 'report') { $s.ReportPath = (& $rest 2) }
            }
            'step' {
                switch ($f[1]) {
                    'start' { Set-GuiStep -Name $f[2] -Status Running -Note 'Running...'; $u.txtActivity.Text = $f[2] }
                    'skip' { Set-GuiStep -Name $f[2] -Status Skipped -Note (& $rest 3) }
                    'end' {
                        $note = '{0} min' -f $f[4]
                        $detail = & $rest 5
                        if ($detail) { $note += ' - ' + $detail }
                        Set-GuiStep -Name $f[2] -Status $f[3] -Note $note
                        $s.StepsDone++
                    }
                }
                Set-GuiOverall
            }
            'progress' {
                if ($f[1] -eq 'done') {
                    $u.barActivity.IsIndeterminate = $false
                    $u.barActivity.Value = 0
                    $u.txtStatus.Text = ' '
                }
                else {
                    $percent = [double]::Parse($f[1], [Globalization.CultureInfo]::InvariantCulture)
                    $u.txtActivity.Text = $f[2]
                    $status = & $rest 3
                    if ($percent -lt 0) {
                        $u.barActivity.IsIndeterminate = $true
                        $u.txtStatus.Text = if ($status) { $status } else { ' ' }
                    }
                    else {
                        $u.barActivity.IsIndeterminate = $false
                        $u.barActivity.Value = $percent
                        $u.txtStatus.Text = if ($status) { $status } else { '{0:N0}%' -f $percent }
                    }
                }
            }
            'disk' { $s.Freed += [double]::Parse($f[2], [Globalization.CultureInfo]::InvariantCulture) }
            'done' { $s.FailedSteps = [int]$f[1]; $s.EngineDone = $true }
        }
        return
    }

    if ($s.SkipLines -gt 0) { $s.SkipLines--; return }
    $text = $Line.TrimEnd()
    if ($text.Trim().Length -eq 0) { return }
    $color = 'Gray'
    if ($s.NextColor) { $color = $s.NextColor; $s.NextColor = $null }
    elseif ($IsError) { $color = 'Red' }
    elseif ($text -match '^\s*WARNING:') { $color = 'Yellow' }
    elseif ($text -match '^\s*What if:') { $color = 'Cyan' }
    elseif ($text -match '^\s*Error:') { $color = 'Red' }
    Add-GuiLogLine -Text $text -Color $color
}

function Read-GuiStream {
    # Takes the lines the engine has written since the last tick. One pending ReadLineAsync per
    # stream, looked at only from the window's own thread, so nothing runs on other threads.
    param([string]$TaskKey, [string]$ReaderName, [switch]$IsError)
    $s = $Gui.State
    $count = 0
    while ($s[$TaskKey] -and $s[$TaskKey].IsCompleted -and $count -lt 400) {
        $line = $null
        try { $line = $s[$TaskKey].Result } catch { $line = $null }
        if ($null -eq $line) { $s[$TaskKey] = $null; break }
        Read-GuiLine -Line $line -IsError:$IsError
        $s[$TaskKey] = $s.Process.$ReaderName.ReadLineAsync()
        $count++
    }
}

function Sync-GuiStepOption {
    # A step's own options can be changed only while the step itself is ticked
    $Gui.Ui.pnlVolume.IsEnabled = [bool]$Gui.Ui.chkVolume.IsChecked
    $Gui.Ui.pnlCleanup.IsEnabled = [bool]$Gui.Ui.chkCleanup.IsChecked
    $Gui.Ui.pnlUpdate.IsEnabled = [bool]$Gui.Ui.chkUpdate.IsChecked
}

function Set-GuiOptionsEnabled {
    param([bool]$Enabled)
    foreach ($name in @($Gui.Ui.Keys | Where-Object { $_ -like 'chk*' })) { $Gui.Ui[$name].IsEnabled = $Enabled }
    if ($Enabled) { Sync-GuiStepOption }
}

function Start-GuiRun {
    $u = $Gui.Ui
    $s = $Gui.State
    $arguments = @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', (ConvertTo-ArgumentText $PSCommandPath),
        '-UiEvents', '-NoCountdown', '-NoRestart')
    $s.TotalSteps = 0
    foreach ($step in $StepDefinitions) {
        if ($u['chk' + $step.Key].IsChecked) {
            $s.TotalSteps++
            Set-GuiStep -Name $step.Name -Status Pending
        }
        else {
            $arguments += '-' + $step.Skip
            Set-GuiStep -Name $step.Name -Status Skipped -Note 'Not selected'
        }
    }
    $parts = @{ chkBootCheck = 'SkipBootCheck'; chkEventLogs = 'SkipEventLogs'; chkProfiles = 'SkipProfileCleanup'; chkBrowser = 'SkipBrowserCache'; chkRecycle = 'SkipRecycleBin' }
    foreach ($name in $parts.Keys) { if (-not $u[$name].IsChecked) { $arguments += '-' + $parts[$name] } }
    # The two options that are off unless they are ticked
    if ($u.chkUpdateRepair.IsChecked) { $arguments += '-RepairWindowsUpdate' }
    if ($u.chkShadow.IsChecked) { $arguments += '-DeleteShadowCopies' }
    $s.Preview = [bool]$u.chkPreview.IsChecked
    if ($s.Preview) { $arguments += '-WhatIf' }
    # The restart is this window's job; the engine is told so that its report can say so
    elseif ($u.chkRestart.IsChecked) { $arguments += '-UiRestart' }
    foreach ($name in 'IsoShareUrl', 'WorkFolder', 'IsoPath', 'DaysToDelete', 'ProfileAge', 'IisLogAge') {
        if ($BoundParameters.ContainsKey($name)) {
            $arguments += '-' + $name
            $arguments += ConvertTo-ArgumentText ([string]$BoundParameters[$name])
        }
    }
    foreach ($name in 'NoMicrosoftDownload', 'Silent') {
        if ($BoundParameters.ContainsKey($name) -and $BoundParameters[$name]) { $arguments += '-' + $name }
    }

    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = (Get-Process -Id $PID).Path
    $info.Arguments = $arguments -join ' '
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.StandardOutputEncoding = [Text.Encoding]::UTF8
    $info.StandardErrorEncoding = [Text.Encoding]::UTF8
    $s.Process = [Diagnostics.Process]::Start($info)
    $s.OutTask = $s.Process.StandardOutput.ReadLineAsync()
    $s.ErrTask = $s.Process.StandardError.ReadLineAsync()

    $s.Phase = 'Running'
    $s.Started = Get-Date
    $s.AutoStartAt = $null
    $s.AutoStartLeft = $null
    $s.RestartAt = $null
    $s.ReportPath = $null
    $s.ReportQueued = $false
    $s.Stopped = $false
    $s.EngineDone = $false
    $s.FailedSteps = 0
    $s.StepsDone = 0
    $s.Freed = 0.0
    $s.SkipLines = 0
    $s.NextColor = $null
    Set-GuiOptionsEnabled $false
    $u.btnStart.IsEnabled = $false
    $u.btnStart.Content = 'Running'
    $u.btnStop.IsEnabled = $true
    $u.btnStop.Content = 'Stop'
    $u.txtActivity.Text = 'Starting'
    $u.barActivity.IsIndeterminate = $true
    $u.txtFooter.Text = if ($s.Preview) { 'Preview: nothing is changed, downloaded or restarted.' } else { 'Maintenance is running. Keep this window open.' }
    $Gui.Window.TaskbarItemInfo.ProgressState = 'Normal'
    Set-GuiOverall
}

function Stop-GuiRun {
    # Ends the engine and everything it started (DISM, SFC, cleanmgr)
    $s = $Gui.State
    if ($s.Phase -ne 'Running' -or -not $s.Process -or $s.Process.HasExited) { return }
    $s.Stopped = $true
    $Gui.Ui.btnStop.IsEnabled = $false
    $Gui.Ui.txtActivity.Text = 'Stopping'
    # 'Continue': Windows PowerShell 5.1 turns redirected stderr of a native command into a
    # terminating error under 'Stop'
    $ErrorActionPreference = 'Continue'
    $null = & (Join-Path $env:windir 'System32\taskkill.exe') /PID $s.Process.Id /T /F 2>&1
}

function Complete-GuiRun {
    $u = $Gui.Ui
    $s = $Gui.State
    $exitCode = $s.Process.ExitCode
    $s.Phase = 'Finished'
    $minutes = ((Get-Date) - $s.Started).TotalMinutes
    $u.barActivity.IsIndeterminate = $false
    $u.barActivity.Value = 0
    $u.txtStatus.Text = ' '
    $u.btnStop.IsEnabled = $false
    $u.btnStop.Content = 'Stop'
    $u.btnStart.IsEnabled = $true
    $u.btnStart.Content = 'Run again'
    Set-GuiOptionsEnabled $true
    foreach ($step in $StepDefinitions) {
        # A step still marked as running did not finish
        if ($u['ico' + $step.Key].Text -eq [string][char]0x25B6) {
            Set-GuiStep -Name $step.Name -Status Failed -Note $(if ($s.Stopped) { 'Stopped' } else { 'Did not finish' })
        }
    }

    if ($s.Stopped -or -not $s.EngineDone) {
        # The engine was cut off before its own clean-up: do it here
        try { foreach ($line in @(Invoke-PendingUndo)) { Add-GuiLogLine -Text ('  {0}' -f $line) -Color Yellow } }
        catch { Add-GuiLogLine -Text ('  Clean-up after the stop failed: {0}' -f $_.Exception.Message) -Color Red }
    }

    $state = 'Normal'
    $finished = $false
    if ($s.Stopped) {
        $u.txtActivity.Text = 'Stopped'
        Add-GuiLogLine -Text 'Stopped by the user.' -Color Yellow -Heading
        $u.txtFooter.Text = 'Stopped after {0:N0} min. Nothing more will run.' -f $minutes
        $state = 'Paused'
    }
    elseif (-not $s.EngineDone) {
        $u.txtActivity.Text = 'The run ended unexpectedly'
        $u.txtFooter.Text = 'The engine exited with code {0} before finishing. See the log.' -f $exitCode
        $state = 'Error'
    }
    else {
        $finished = $true
        if ($s.FailedSteps -gt 0) {
            $u.txtActivity.Text = 'Finished: {0} step(s) failed' -f $s.FailedSteps
            $u.txtFooter.Text = 'Finished in {0:N0} min. See the report for the failed step(s).' -f $minutes
            $state = 'Error'
        }
        elseif ($s.Preview) {
            $u.barOverall.Value = 100
            $u.txtActivity.Text = 'Preview finished'
            $u.txtFooter.Text = 'Preview finished in {0:N0} min. Nothing was changed.' -f $minutes
        }
        else {
            $u.barOverall.Value = 100
            $u.txtActivity.Text = 'Maintenance finished'
            $u.txtFooter.Text = 'Finished in {0:N0} min. Disk space change: {1:+0.0;-0.0;0.0} GB.' -f $minutes, $s.Freed
        }
    }
    $s.FinishText = $u.txtActivity.Text
    # Same as the console run: a finished run restarts the machine, failed steps or not
    if ($finished -and -not $s.Preview -and $u.chkRestart.IsChecked) {
        $s.RestartAt = (Get-Date).AddSeconds(30)
        $u.btnStart.Content = 'Restart now'
        $u.btnStop.Content = 'Cancel restart'
        $u.btnStop.IsEnabled = $true
    }
    # The report: shown now, or at the next sign-in when the machine restarts first
    if ($s.ReportPath -and $u.chkOpenReport.IsChecked) {
        if ($s.RestartAt) {
            $s.ReportQueued = [bool](Register-ReportOpen -Path $s.ReportPath)
            if ($s.ReportQueued) { Add-GuiLogLine -Text '  The report opens at the next sign-in.' -Color DarkGray }
        }
        else { $null = Open-Report -Path $s.ReportPath }
    }
    $u.txtOverall.Text = 'Overall'
    $Gui.Window.TaskbarItemInfo.ProgressState = $state
    $Gui.Window.TaskbarItemInfo.ProgressValue = 1
    if (-not $Silent) { [Media.SystemSounds]::Asterisk.Play() }
}

function Suspend-GuiAutoStart {
    # Pauses the countdown to the automatic start (the Pause button, or touching an option).
    # The seconds that were left are kept for Resume-GuiAutoStart.
    $s = $Gui.State
    if ($s.Phase -ne 'Idle' -or -not $s.AutoStartAt) { return }
    $s.AutoStartLeft = [Math]::Max(1.0, ($s.AutoStartAt - (Get-Date)).TotalSeconds)
    $s.AutoStartAt = $null
    $Gui.Ui.btnStart.Content = 'Start'
    $Gui.Ui.btnStop.Content = 'Resume'
    $Gui.Ui.txtFooter.Text = 'Paused with {0} s to go. Choose the steps, then Start, or Resume the countdown.' -f [int][Math]::Ceiling($s.AutoStartLeft)
}

function Resume-GuiAutoStart {
    # Goes on with a paused countdown from where it stopped
    $s = $Gui.State
    if ($s.Phase -ne 'Idle' -or -not $s.AutoStartLeft) { return }
    $s.AutoStartAt = (Get-Date).AddSeconds($s.AutoStartLeft)
    $s.AutoStartLeft = $null
    $Gui.Ui.btnStop.Content = 'Pause'
}

function Invoke-GuiTick {
    # Runs ten times a second on the window's thread
    $u = $Gui.Ui
    $s = $Gui.State

    switch ($s.Phase) {
        'Idle' {
            if ($s.AutoStartAt) {
                $left = [int][Math]::Ceiling(($s.AutoStartAt - (Get-Date)).TotalSeconds)
                if ($left -le 0) { Start-GuiRun }
                else {
                    $u.btnStart.Content = 'Start now ({0})' -f $left
                    $u.txtFooter.Text = 'Starts by itself in {0} s. Pause or change an option to wait, or close the window to cancel.' -f $left
                }
            }
        }
        'Running' {
            Read-GuiStream -TaskKey OutTask -ReaderName StandardOutput
            Read-GuiStream -TaskKey ErrTask -ReaderName StandardError -IsError
            $elapsed = (Get-Date) - $s.Started
            $u.txtElapsed.Text = '{0:00}:{1:00}:{2:00}' -f [int][Math]::Floor($elapsed.TotalHours), $elapsed.Minutes, $elapsed.Seconds
            if (-not $s.OutTask -and -not $s.ErrTask -and $s.Process.HasExited) { Complete-GuiRun }
        }
        'Finished' {
            if ($s.RestartAt) {
                # The run can finish while a "stop it?" question is still on screen (the window
                # keeps working behind it): the countdown waits for the answer
                if ($s.Asking) { $s.RestartAt = (Get-Date).AddSeconds(30) }
                $left = [int][Math]::Ceiling(($s.RestartAt - (Get-Date)).TotalSeconds)
                if ($left -le 0) {
                    $s.RestartAt = $null
                    $s.RestartNow = $true
                    $Gui.Window.Close()
                }
                else {
                    $u.txtActivity.Text = 'Restarting in {0} s' -f $left
                    $u.txtStatus.Text = 'If a disk repair was scheduled, the restart takes longer. Do not reset the machine.'
                    $u.barActivity.Value = 100 * (30 - $left) / 30
                }
            }
        }
    }
}

function Show-MaintenanceWindow {
    # Builds the window, runs it until it is closed, and restarts the machine if that was chosen
    param($Platform)

    # -WhatIf becomes the window's "Preview only" box. The window's own actions (opening the log
    # folder, the restart) must not be previews themselves.
    $preview = [bool]$WhatIfPreference
    $script:WhatIfPreference = $false
    $WhatIfPreference = $false

    $rows = foreach ($step in $StepDefinitions) {
        $WindowStepXaml.Replace('@KEY@', $step.Key).Replace('@NAME@', [Security.SecurityElement]::Escape($step.Name)).Replace('@ABOUT@', [Security.SecurityElement]::Escape($step.About))
        if ($step.Key -eq 'Volume') { $WindowVolumeXaml }
        if ($step.Key -eq 'Cleanup') { $WindowCleanupXaml }
        if ($step.Key -eq 'Update') { $WindowUpdateXaml }
    }
    [xml]$xaml = $WindowXaml.Replace('@STEPS@', ($rows -join "`r`n"))
    $window = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
    $window.Title = 'Win-Maint - {0}' -f $Platform.ComputerName
    # Fit small screens (a server console at 1024 x 768)
    $area = [Windows.SystemParameters]::WorkArea
    if ($window.Width -gt $area.Width) {
        $window.MinWidth = [Math]::Min($window.MinWidth, $area.Width)
        $window.Width = $area.Width
    }
    if ($window.Height -gt $area.Height) {
        $window.MinHeight = [Math]::Min($window.MinHeight, $area.Height)
        $window.Height = $area.Height
    }

    $ui = @{}
    foreach ($node in $xaml.SelectNodes("//*[@*[local-name()='Name']]")) {
        $name = $node.GetAttribute('Name', 'http://schemas.microsoft.com/winfx/2006/xaml')
        $control = $window.FindName($name)
        if ($control) { $ui[$name] = $control }
    }
    $converter = New-Object Windows.Media.BrushConverter
    $brushes = @{}
    $palette = @{
        Gray = '#FFC8CCD4'; DarkGray = '#FF8B93A1'; White = '#FFFFFFFF'; Green = '#FF6CCB5F'; Yellow = '#FFF2C94C'
        DarkYellow = '#FFD9A441'; Red = '#FFFF6B68'; Cyan = '#FF4FC1FF'; Magenta = '#FFD19AFF'
    }
    foreach ($name in $palette.Keys) { $brushes[$name] = $converter.ConvertFromString($palette[$name]) }

    $script:Gui = @{
        Window  = $window
        Ui      = $ui
        Brushes = $brushes
        State   = @{
            Phase = 'Idle'; Process = $null; OutTask = $null; ErrTask = $null; Started = $null
            AutoStartAt = $null; AutoStartLeft = $null; RestartAt = $null; RestartNow = $false; Stopped = $false
            ReportPath = $null; ReportQueued = $false
            EngineDone = $false; FailedSteps = 0; TotalSteps = 0; StepsDone = 0; Freed = 0.0
            SkipLines = 0; NextColor = $null; Follow = $true; Asking = $false; Preview = $false; FinishText = ''
            LogFolder = (Join-Path $WorkFolder 'Logs')
        }
    }
    $s = $Gui.State

    # What the machine is
    $system = ($Platform.Caption -replace '^Microsoft\s+', '')
    if ($Platform.Release -and $system -notmatch [regex]::Escape($Platform.Release)) { $system += ' ' + $Platform.Release }
    $ui.txtSubtitle.Text = 'Windows maintenance, version {0}' -f $ScriptVersion
    # Beside the title, in light blue: the copyright sign, the name and the year of today's date
    $ui.txtCopyright.Text = '{0} David Andrews {1}' -f [char]0x00A9, (Get-Date).Year
    $ui.txtMachine.Text = $Platform.ComputerName
    $ui.txtSystem.Text = '{0}, build {1}.{2}, {3}' -f $system, $Platform.Build, $Platform.UBR, $Platform.Architecture
    $ui.txtEdition.Text = (@('{0} ({1})' -f $Platform.EditionID, $Platform.InstallationType) + @($Platform.Variants)) -join ', '

    # Options start as the command line had them
    foreach ($step in $StepDefinitions) { $ui['chk' + $step.Key].IsChecked = -not (Get-Variable -Name $step.Skip -ValueOnly).IsPresent }
    $ui.chkBootCheck.IsChecked = -not $SkipBootCheck
    $ui.chkEventLogs.IsChecked = -not $SkipEventLogs
    $ui.chkShadow.IsChecked = [bool]$DeleteShadowCopies -and -not $SkipShadowCopies
    $ui.chkProfiles.IsChecked = -not $SkipProfileCleanup
    $ui.chkBrowser.IsChecked = -not $SkipBrowserCache
    $ui.chkRecycle.IsChecked = -not $SkipRecycleBin
    $ui.chkUpdateRepair.IsChecked = [bool]$RepairWindowsUpdate
    $ui.chkRestart.IsChecked = -not $NoRestart
    $ui.chkPreview.IsChecked = $preview
    $ui.chkOpenReport.IsChecked = -not $NoReportOpen
    $ui.pnlVolume.IsEnabled = [bool]$ui.chkVolume.IsChecked
    $ui.pnlCleanup.IsEnabled = [bool]$ui.chkCleanup.IsChecked
    $ui.pnlUpdate.IsEnabled = [bool]$ui.chkUpdate.IsChecked
    $ui.txtFooter.Text = 'Choose the steps, then Start.'
    Add-GuiLogLine -Text ('Win-Maint {0} on {1}' -f $ScriptVersion, $Platform.ComputerName) -Color White -Heading
    Add-GuiLogLine -Text ('  {0}' -f $ui.txtSystem.Text)
    Add-GuiLogLine -Text ('  Repair image:   {0}' -f (Format-RepairSourceOrder))
    Add-GuiLogLine -Text ('  Share ISO name: {0}' -f (Format-IsoNamePattern (Get-IsoNamePattern $Platform)))
    Add-GuiLogLine -Text ('  Work folder:    {0}' -f $WorkFolder)

    # Touching any option pauses the automatic start, as the Pause button does
    $hold = {
        Suspend-GuiAutoStart
        Sync-GuiStepOption
    }
    foreach ($name in @($ui.Keys | Where-Object { $_ -like 'chk*' })) { $ui[$name].Add_Click($hold) }

    $ui.btnStart.Add_Click({
            try {
                $state = $Gui.State
                if ($state.Phase -eq 'Finished' -and $state.RestartAt) {
                    $state.RestartAt = $null
                    $state.RestartNow = $true
                    $Gui.Window.Close()
                }
                elseif ($state.Phase -ne 'Running') {
                    if ($state.Phase -eq 'Finished') { Add-GuiLogLine -Text 'New run' -Color White -Heading }
                    Start-GuiRun
                }
            }
            catch { Add-GuiLogLine -Text ('Could not start: {0}' -f $_.Exception.Message) -Color Red }
        })
    $ui.btnStop.Add_Click({
            $state = $Gui.State
            if ($state.Phase -eq 'Finished' -and $state.RestartAt) {
                $state.RestartAt = $null
                $Gui.Ui.btnStop.IsEnabled = $false
                $Gui.Ui.btnStop.Content = 'Stop'
                $Gui.Ui.btnStart.Content = 'Run again'
                $Gui.Ui.txtActivity.Text = $state.FinishText
                $Gui.Ui.txtStatus.Text = 'Restart cancelled. Restart the machine yourself when it suits.'
                $Gui.Ui.barActivity.Value = 0
                # The report was waiting for the sign-in after the restart: show it now instead
                if ($state.ReportQueued) {
                    $state.ReportQueued = $false
                    Unregister-ReportOpen
                    $null = Open-Report -Path $state.ReportPath
                }
            }
            elseif ($state.Phase -eq 'Idle') {
                # Before the first run the button is Pause, then Resume, for the countdown
                if ($state.AutoStartAt) { Suspend-GuiAutoStart } else { Resume-GuiAutoStart }
            }
            elseif ($state.Phase -eq 'Running') {
                $state.Asking = $true
                try { $answer = [Windows.MessageBox]::Show($Gui.Window, 'Stop the maintenance run now? A repair or update in progress is interrupted.', 'Win-Maint', 'YesNo', 'Warning') }
                finally { $state.Asking = $false }
                if ($answer -eq 'Yes') { Stop-GuiRun }
            }
        })
    $ui.btnLogs.Add_Click({
            try {
                $folder = $Gui.State.LogFolder
                while ($folder -and -not (Test-Path -LiteralPath $folder)) { $folder = Split-Path $folder -Parent }
                if ($folder) { Start-Process -FilePath (Join-Path $env:windir 'explorer.exe') -ArgumentList (ConvertTo-ArgumentText $folder) }
            }
            catch { Add-GuiLogLine -Text ('Could not open the log folder: {0}' -f $_.Exception.Message) -Color Red }
        })
    $ui.btnReport.Add_Click({
            try {
                $path = $Gui.State.ReportPath
                if (-not $path -or -not (Test-Path -LiteralPath $path)) {
                    # No run in this window yet: the report of the last run before it. The run
                    # folders are named by date and time, so the last name is the newest.
                    $path = Get-ChildItem -LiteralPath (Join-Path $WorkFolder 'Logs') -Directory -ErrorAction SilentlyContinue |
                        ForEach-Object { Join-Path $_.FullName $ReportFileName } | Where-Object { Test-Path -LiteralPath $_ } |
                        Sort-Object -Descending | Select-Object -First 1
                }
                if (-not $path) { Add-GuiLogLine -Text 'There is no report yet. A run writes one when it ends.' -Color Yellow }
                elseif (-not (Open-Report -Path $path)) { Add-GuiLogLine -Text ('The report could not be opened: {0}' -f $path) -Color Yellow }
            }
            catch { Add-GuiLogLine -Text ('Could not open the report: {0}' -f $_.Exception.Message) -Color Red }
        })
    $ui.btnClose.Add_Click({ $Gui.Window.Close() })
    $window.Add_Closing({
            if ($Gui.State.Phase -eq 'Running') {
                $Gui.State.Asking = $true
                try { $answer = [Windows.MessageBox]::Show($Gui.Window, 'Maintenance is still running. Stop it and close?', 'Win-Maint', 'YesNo', 'Warning') }
                finally { $Gui.State.Asking = $false }
                if ($answer -eq 'Yes') { Stop-GuiRun } else { $_.Cancel = $true }
            }
        })

    # The log follows new output until the reader scrolls up, and again once they scroll back to
    # the end. Driven by the scroll events, not by a timer: the log's layout finishes in the
    # background, so its length keeps growing after the text was added.
    $follow = [Windows.Controls.ScrollChangedEventHandler] {
        param($source, $e)
        if ($e.ExtentHeightChange -ne 0 -or $e.ViewportHeightChange -ne 0) {
            if ($Gui.State.Follow) { $Gui.Ui.rtbLog.ScrollToEnd() }
        }
        elseif ($e.VerticalChange -ne 0) {
            $Gui.State.Follow = ($e.VerticalOffset + $e.ViewportHeight) -ge ($e.ExtentHeight - 2)
        }
    }
    $ui.rtbLog.AddHandler([Windows.Controls.ScrollViewer]::ScrollChangedEvent, $follow)

    $window.Add_SourceInitialized({
            # Dark title bar to go with the window (Windows 10 1809 and later; 19 before 20H1)
            try {
                Initialize-NativeWindow
                $handle = (New-Object Windows.Interop.WindowInteropHelper($Gui.Window)).Handle
                $on = 1
                if ([WinMaint.NativeWindow]::DwmSetWindowAttribute($handle, 20, [ref]$on, 4) -ne 0) {
                    [void][WinMaint.NativeWindow]::DwmSetWindowAttribute($handle, 19, [ref]$on, 4)
                }
            }
            catch { Write-Verbose ('Title bar left as it is: {0}' -f $_.Exception.Message) }
        })

    $timer = New-Object Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(100)
    $timer.Add_Tick({
            try { Invoke-GuiTick }
            catch { Add-GuiLogLine -Text ('Window error: {0}' -f $_.Exception.Message) -Color Red }
        })

    # Same habit as the console: it starts by itself unless someone steps in. While it counts
    # down, the Stop button is Pause.
    $s.AutoStartAt = if ($NoCountdown) { Get-Date } else { (Get-Date).AddSeconds(15) }
    if (-not $NoCountdown) {
        $ui.btnStop.Content = 'Pause'
        $ui.btnStop.IsEnabled = $true
    }

    Set-ConsoleWindowVisible $false
    try {
        $timer.Start()
        $script:WindowShown = $true
        [void]$window.ShowDialog()
    }
    finally {
        $timer.Stop()
        Set-ConsoleWindowVisible $true
    }

    if ($s.RestartNow) {
        Write-Host 'Restarting...' -ForegroundColor Yellow
        Restart-Computer -Force
    }
    elseif ($s.ReportQueued) {
        # Closed during the countdown, so there is no restart: show the report now instead
        Unregister-ReportOpen
        $null = Open-Report -Path $s.ReportPath
    }
}
#endregion

#region Run
# Platform discovery happens once, here, before anything else runs: every step, the image
# selection and the window work from this profile.
$Platform = Get-PlatformInfo
$WindowShown = $false

if (Test-GuiAvailable) {
    try {
        Show-MaintenanceWindow -Platform $Platform
    }
    catch {
        Set-ConsoleWindowVisible $true
        if ($WindowShown) { throw }
        Write-Warning ('The window could not be opened ({0}); running in the console instead.' -f $_.Exception.Message)
        Invoke-Maintenance
    }
}
else {
    Invoke-Maintenance
}
#endregion
