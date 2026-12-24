<#
.SYNOPSIS
    Unit tests for Win-Maint's platform logic: which Windows a set of facts is, which ISO names
    it looks for, which Microsoft sources fit it, and the order in which a repair image is
    looked for (work folder, Microsoft, ISO share).
.DESCRIPTION
    Runs anywhere PowerShell runs (Windows PowerShell 5.1, or pwsh on macOS and Linux). It loads
    the pure functions straight from the script's syntax tree, so the script itself never runs.
    Exit code: the number of failures.
.EXAMPLE
    pwsh -NoProfile -File tests/Test-Platform.ps1
#>
param([string]$ScriptPath = (Join-Path (Split-Path $PSScriptRoot -Parent) 'src/Win-Maint.ps1'))
$ErrorActionPreference = 'Stop'
$ast = [System.Management.Automation.Language.Parser]::ParseFile($ScriptPath, [ref]$null, [ref]$null)
foreach ($f in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $false)) {
    if ($f.Name -in 'Resolve-PlatformProfile', 'Format-Size', 'Format-Duration', 'Get-UpdateProgressText', 'Get-UpdateSizeText', 'ConvertTo-UpdateRow', 'Get-UpdateCacheKeepReason', 'Test-UpdatePageStale', 'Test-BootCheckScheduled', 'Initialize-TempFolder', 'Test-UpdateBusy', 'Wait-UpdateJob', 'Get-UpdateWorkerTime', 'Get-IsoNamePattern', 'Format-IsoNamePattern', 'Get-MicrosoftSource', 'Get-MicrosoftSourceRank', 'Get-MicrosoftItemOrder', 'Get-RepairImageFit', 'Get-ImageDecision', 'ConvertFrom-CatalogAnswer', 'Select-CatalogItem', 'Get-DismSourceRefusal', 'Get-ComponentStoreVerdict', 'Test-ImageReplaced', 'Get-EditionFamily', 'Get-RepairSourceOrder', 'Get-LocalImageOrder', 'Get-VolumeCheckPlan', 'ConvertTo-ErrorCodeText', 'Get-UpdateErrorKind', 'Get-UpdateRepairReason', 'Get-UpdateSearchError', 'Test-CleanMgrBusy', 'ConvertFrom-KitList', 'Compare-KitVersion', 'Get-UpdateSourceList', 'Get-UpdateDecision', 'Get-RelaunchArgument', 'ConvertTo-ArgumentText', 'Test-AiEndpoint', 'ConvertTo-KitNote', 'Get-KitSigningText', 'Test-KitSignature', 'Get-UpdatedNotice', 'Test-ScriptText', 'Get-AccessWriter', 'Get-FolderProtectionPlan', 'Test-RecycleBinAccount', 'Get-RecycleBinPlan', 'Get-RecycleBinResult', 'Get-CleanMgrHandlerPlan') { . ([scriptblock]::Create($f.Extent.Text)) }
}
foreach ($name in '$UpdateBeatSeconds', '$UpdateQuietSeconds', '$UpdateLookSeconds', '$UpdateBusySeconds', '$UpdateIdleSeconds', '$MicrosoftSources', '$UpdateErrorKinds', '$CleanMgrBusy', '$UpdateSources', '$UpdateScriptName', '$UpdateNotesMax', '$UpdateNoteLength', '$UpdateKeys', '$FolderTrustedSids', '$CleanMgrHandlers') {
    $a = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq $name }, $false) | Select-Object -First 1 -Wait
    . ([scriptblock]::Create($a.Extent.Text))
}

$cases = @(
    @{ T = 'W11 26H2 ARM64 Pro';      F = @{ Build = 26300; ProductType = 1; EditionID = 'Professional'; Architecture = 'ARM64'; Release = '26H2'; BuildLabEx = '26100.1.arm64fre.ge_release.240331-1435' }
       Family = 'Windows 11'; Base = 26100; Max = 26999; Iso = 'W11-26H2-Arm64.iso'; Src = 'Service 26100, Catalog 26100' }
    @{ T = 'W11 25H2 x64 Home';       F = @{ Build = 26200; ProductType = 1; EditionID = 'Core'; Release = '25H2'; BuildLabEx = '26100.1.amd64fre.ge_release.240331-1435' }
       Family = 'Windows 11'; Base = 26100; Max = 26999; Iso = 'W11-25H2.iso'; Src = 'Service 26100, Catalog 26100' }
    @{ T = 'W11 24H2 x64 Ent';        F = @{ Build = 26100; ProductType = 1; EditionID = 'Enterprise'; Release = '24H2'; BuildLabEx = '26100.1.amd64fre.ge_release.240331-1435' }
       Family = 'Windows 11'; Base = 26100; Max = 26999; Iso = 'W11-24H2.iso'; Src = 'Service 26100, Catalog 26100' }
    @{ T = 'W11 23H2 x64 Pro';        F = @{ Build = 22631; ProductType = 1; EditionID = 'Professional'; Release = '23H2'; BuildLabEx = '22621.1.amd64fre.ni_release.220506-1250' }
       Family = 'Windows 11'; Base = 22621; Max = 22635; Iso = 'W11-23H2.iso'; Src = 'Catalog 22631, Catalog 22621' }
    @{ T = 'W11 22H2 x64 Pro';        F = @{ Build = 22621; ProductType = 1; EditionID = 'Professional'; Release = '22H2'; BuildLabEx = '22621.1.amd64fre.ni_release.220506-1250' }
       Family = 'Windows 11'; Base = 22621; Max = 22635; Iso = 'W11-22H2.iso'; Src = 'Catalog 22631, Catalog 22621' }
    @{ T = 'W11 21H2 x64 Pro';        F = @{ Build = 22000; ProductType = 1; EditionID = 'Professional'; Release = '21H2'; BuildLabEx = '22000.1.amd64fre.co_release.210604-1628' }
       Family = 'Windows 11'; Base = 22000; Max = 22000; Iso = 'W11-21H2.iso'; Src = 'Catalog 22000' }
    @{ T = 'W11 LTSC 2024 x64';       F = @{ Build = 26100; ProductType = 1; EditionID = 'EnterpriseS'; Release = '24H2'; BuildLabEx = '26100.1.amd64fre.ge_release.240331-1435' }
       Family = 'Windows 11'; Base = 26100; Max = 26999; Iso = 'W11-LTSC2024*.iso or W11-24H2.iso'; Src = 'Iso 26100 LTSC, Iso 26100 LTSC IoT, Service 26100, Catalog 26100'; Variants = 'LTSC 2024' }
    @{ T = 'W11 IoT LTSC 2024 ARM64'; F = @{ Build = 26100; ProductType = 1; EditionID = 'IoTEnterpriseS'; Architecture = 'ARM64'; Release = '24H2'; BuildLabEx = '26100.1.arm64fre.ge_release.240331-1435' }
       Family = 'Windows 11'; Base = 26100; Max = 26999; Iso = 'W11-LTSC2024*-Arm64.iso or W11-24H2-Arm64.iso'; Src = 'Service 26100, Catalog 26100'; Variants = 'LTSC 2024, IoT' }
    @{ T = 'W10 22H2 x64 Pro';        F = @{ Build = 19045; ProductType = 1; EditionID = 'Professional'; Release = '22H2'; BuildLabEx = '19041.1.amd64fre.vb_release.191206-1406' }
       Family = 'Windows 10'; Base = 19041; Max = 19045; Iso = 'W10*-22H2.iso'; Src = 'Catalog 19045' }
    @{ T = 'W10 22H2 x86 Home';       F = @{ Build = 19045; ProductType = 1; EditionID = 'Core'; Architecture = 'x86'; Release = '22H2'; BuildLabEx = '19041.1.x86fre.vb_release.191206-1406' }
       Family = 'Windows 10'; Base = 19041; Max = 19045; Iso = 'W10*-22H2-x86.iso'; Src = 'Catalog 19045' }
    @{ T = 'W10 LTSC 2021 x64';       F = @{ Build = 19044; ProductType = 1; EditionID = 'EnterpriseS'; Release = '21H2'; BuildLabEx = '19041.1.amd64fre.vb_release.191206-1406' }
       Family = 'Windows 10'; Base = 19041; Max = 19045; Iso = 'W10-LTSC2021*.iso or W10*-21H2.iso'; Src = 'Iso 19044 LTSC, Catalog 19045'; Variants = 'LTSC 2021' }
    @{ T = 'W10 LTSC 2019 x64 eval';  F = @{ Build = 17763; ProductType = 1; EditionID = 'EnterpriseSEval'; Release = '1809'; BuildLabEx = '17763.1.amd64fre.rs5_release.180914-1434' }
       Family = 'Windows 10'; Base = 17763; Max = 17763; Iso = 'W10-LTSC2019*.iso or W10*-1809.iso'; Src = 'Iso 17763 LTSC'; Variants = 'LTSC 2019, Evaluation' }
    @{ T = 'W10 1809 x64 Pro';        F = @{ Build = 17763; ProductType = 1; EditionID = 'Professional'; Release = '1809'; BuildLabEx = '17763.1.amd64fre.rs5_release.180914-1434' }
       Family = 'Windows 10'; Base = 17763; Max = 17763; Iso = 'W10*-1809.iso'; Src = '' }
    @{ T = 'W10 multi-session';       F = @{ Build = 19045; ProductType = 3; EditionID = 'ServerRdsh'; Release = '22H2'; BuildLabEx = '19041.1.amd64fre.vb_release.191206-1406' }
       Family = 'Windows 10'; Base = 19041; Max = 19045; Iso = 'W10*-22H2.iso'; Src = 'Catalog 19045'; Variants = 'Multi-session' }
    @{ T = 'W8.1 x64 Pro';            F = @{ Build = 9600; ProductType = 1; EditionID = 'Professional'; BuildLabEx = '9600.17415.amd64fre.winblue_r4.141028-1500' }
       Family = 'Windows 8.1'; Base = 9600; Max = 9600; Iso = 'W8.1*.iso'; Src = '' }
    @{ T = 'W7 SP1 x64 Pro';          F = @{ Build = 7601; ProductType = 1; EditionID = 'Professional'; BuildLabEx = '7601.24214.amd64fre.win7sp1_ldr.180801-1700' }
       Family = 'Windows 7'; Base = 7601; Max = 7601; Iso = 'W7*.iso'; Src = ''; NoDism = $true }
    @{ T = 'W7 SP1 x86 HomePremium';  F = @{ Build = 7601; ProductType = 1; EditionID = 'HomePremium'; Architecture = 'x86'; BuildLabEx = '7601.24214.x86fre.win7sp1_ldr.180801-1700' }
       Family = 'Windows 7'; Base = 7601; Max = 7601; Iso = 'W7*-x86.iso'; Src = ''; NoDism = $true }
    @{ T = 'Server 2025 Std';         F = @{ Build = 26100; ProductType = 3; EditionID = 'ServerStandard'; InstallationType = 'Server'; Release = '24H2'; BuildLabEx = '26100.1.amd64fre.ge_release.240331-1435' }
       Family = 'Server 2025'; Base = 26100; Max = 26999; Iso = 'W2025*.iso'; Src = 'Iso 26100' }
    @{ T = 'Server 2022 DC Core';     F = @{ Build = 20348; ProductType = 3; EditionID = 'ServerDatacenter'; InstallationType = 'Server Core'; Release = '21H2'; BuildLabEx = '20348.1.amd64fre.fe_release.210507-1500' }
       Family = 'Server 2022'; Base = 20348; Max = 20348; Iso = 'W2022*.iso'; Src = 'Iso 20348'; Variants = 'Server Core' }
    @{ T = 'Server 2019 Std DC role'; F = @{ Build = 17763; ProductType = 2; EditionID = 'ServerStandard'; InstallationType = 'Server'; Release = '1809'; BuildLabEx = '17763.1.amd64fre.rs5_release.180914-1434' }
       Family = 'Server 2019'; Base = 17763; Max = 17763; Iso = 'W2019*.iso'; Src = 'Iso 17763'; Variants = 'Domain controller' }
    @{ T = 'Server 2016 Std eval';    F = @{ Build = 14393; ProductType = 3; EditionID = 'ServerStandardEval'; InstallationType = 'Server'; Release = '1607'; BuildLabEx = '14393.0.amd64fre.rs1_release.160715-1616' }
       Family = 'Server 2016'; Base = 14393; Max = 14393; Iso = 'W2016*.iso'; Src = 'Iso 14393'; Variants = 'Evaluation' }
    @{ T = 'Server 2012 R2 Std';      F = @{ Build = 9600; ProductType = 3; EditionID = 'ServerStandard'; InstallationType = 'Server'; BuildLabEx = '9600.17415.amd64fre.winblue_r4.141028-1500' }
       Family = 'Server 2012 R2'; Base = 9600; Max = 9600; Iso = 'W2012R2*.iso'; Src = 'Iso 9600' }
    @{ T = 'Server 2012 Std';         F = @{ Build = 9200; ProductType = 3; EditionID = 'ServerStandard'; InstallationType = 'Server'; BuildLabEx = '9200.16384.amd64fre.win8_rtm.120725-1247' }
       Family = 'Server 2012'; Base = 9200; Max = 9200; Iso = 'W2012*.iso'; Src = '' }
    @{ T = 'Server 2008 R2 Ent';      F = @{ Build = 7601; ProductType = 3; EditionID = 'ServerEnterprise'; InstallationType = 'Server'; BuildLabEx = '7601.24214.amd64fre.win7sp1_ldr.180801-1700' }
       Family = 'Server 2008 R2'; Base = 7601; Max = 7601; Iso = 'W2008R2*.iso'; Src = ''; NoDism = $true }
    @{ T = 'Server 23H2 DC Core';     F = @{ Build = 25398; ProductType = 3; EditionID = 'ServerDatacenter'; InstallationType = 'Server Core'; Release = '23H2'; BuildLabEx = '25398.1.amd64fre.zn_release.230610-1204' }
       Family = 'Server 23H2'; Base = 25398; Max = 25398; Iso = 'WS23H2*.iso'; Src = ''; Variants = 'Server Core' }
    @{ T = 'Azure Stack HCI 23H2';    F = @{ Build = 25398; ProductType = 3; EditionID = 'ServerAzureStackHCICor'; InstallationType = 'Server Core'; Release = '23H2'; BuildLabEx = '25398.1.amd64fre.zn_release.230610-1204' }
       Family = 'Azure Stack HCI'; Base = 25398; Max = 25398; Iso = 'HCI-23H2*.iso'; Src = ''; Variants = 'Server Core' }
)

$bad = 0
foreach ($c in $cases) {
    $facts = $c.F
    $p = Resolve-PlatformProfile @facts
    $iso = Format-IsoNamePattern (Get-IsoNamePattern $p)
    $src = (@(Get-MicrosoftSource -Platform $p) | ForEach-Object { '{0} {1}{2}{3}' -f $_.Kind, $_.Build, $(if ($_['Ltsc']) { ' LTSC' }), $(if ($_['Iot']) { ' IoT' }) }) -join ', '
    $variants = $p.Variants -join ', '
    $problems = @()
    if ($p.Family -ne $c.Family) { $problems += "family '$($p.Family)' <> '$($c.Family)'" }
    if ($p.BaseBuild -ne $c.Base -or $p.MaxBuild -ne $c.Max) { $problems += "range $($p.BaseBuild)-$($p.MaxBuild) <> $($c.Base)-$($c.Max)" }
    if ($iso -ne $c.Iso) { $problems += "iso '$iso' <> '$($c.Iso)'" }
    if ($src -ne $c.Src) { $problems += "sources '$src' <> '$($c.Src)'" }
    if ($variants -ne [string]$c['Variants']) { $problems += "variants '$variants' <> '$($c['Variants'])'" }
    if ($p.DismRestoreHealth -eq [bool]$c['NoDism']) { $problems += "DismRestoreHealth $($p.DismRestoreHealth)" }
    if ($problems) { $bad++; 'FAIL {0,-26} {1}' -f $c.T, ($problems -join '; ') }
    else { 'ok   {0,-26} {1,-22} {2,5}-{3,-5} {4,-42} {5}' -f $c.T, $p.Family, $p.BaseBuild, $p.MaxBuild, $iso, $src }
}
# every pattern must match the file name its own display form suggests
foreach ($pair in @(@('W11-26H2-Arm64.iso', 0), @('W10-LTSC2021-x64.iso', 10), @('W10-LTSC-2021.iso', 10), @('W10-Pro-22H2.iso', 8), @('W2022-Eval.iso', 18), @('W2012R2.iso', 21), @('W2012.iso', 22))) {
    $facts = $cases[$pair[1]].F
    $patterns = @(Get-IsoNamePattern (Resolve-PlatformProfile @facts))
    $hit = @($patterns | Where-Object { $pair[0] -match $_ }).Count -gt 0
    if (-not $hit) { $bad++; 'FAIL name {0} not matched for {1}' -f $pair[0], $cases[$pair[1]].T } else { 'ok   name {0} -> {1}' -f $pair[0], $cases[$pair[1]].T }
}
# and must not match another platform's ISO
$facts = $cases[22].F   # Server 2012 (not R2)
if (@(Get-IsoNamePattern (Resolve-PlatformProfile @facts) | Where-Object { 'W2012R2.iso' -match $_ })) { $bad++; 'FAIL Server 2012 pattern also matches W2012R2.iso' } else { 'ok   Server 2012 does not take W2012R2.iso' }
foreach ($e in @(@('ServerStandardEvalCor', 'ServerStandard'), @('ServerDatacenterCor', 'ServerDatacenter'), @('EnterpriseSEval', 'EnterpriseS'), @('Professional', 'Professional'), @('Core', 'Core'), @('ServerAzureStackHCICor', 'ServerAzureStackHCI'))) {
    $got = Get-EditionFamily $e[0]
    if ($got -ne $e[1]) { $bad++; 'FAIL edition {0} -> {1}' -f $e[0], $got } else { 'ok   edition {0} -> {1}' -f $e[0], $got }
}

# Where a repair image is looked for, in order: the work folder first, then a download from
# Microsoft, then the ISO share
$share = 'https://example.sharepoint.com/share'
foreach ($o in @(
        @{ T = 'default';                  A = @{ HasIsoPath = $false; NoMicrosoft = $false; ShareUrl = $share }; Want = 'Local, Microsoft, Share' }
        @{ T = '-IsoPath';                 A = @{ HasIsoPath = $true; NoMicrosoft = $false; ShareUrl = $share }; Want = 'Given, Local, Microsoft, Share' }
        @{ T = '-NoMicrosoftDownload';     A = @{ HasIsoPath = $false; NoMicrosoft = $true; ShareUrl = $share }; Want = 'Local, Share' }
        @{ T = 'no share';                 A = @{ HasIsoPath = $false; NoMicrosoft = $false; ShareUrl = '' }; Want = 'Local, Microsoft' }
        @{ T = 'blank share';              A = @{ HasIsoPath = $false; NoMicrosoft = $false; ShareUrl = '  ' }; Want = 'Local, Microsoft' }
        @{ T = 'no Microsoft, no share';   A = @{ HasIsoPath = $false; NoMicrosoft = $true; ShareUrl = '' }; Want = 'Local' }
    )) {
    $arguments = $o.A
    $got = @(Get-RepairSourceOrder @arguments) -join ', '
    if ($got -ne $o.Want) { $bad++; 'FAIL order {0}: {1} <> {2}' -f $o.T, $got, $o.Want } else { 'ok   order {0,-24} {1}' -f $o.T, $got }
}

# Which image in the work folder is tried first: the platform's own ISO names (best rule
# first), then every other image, newest first; anything that is not an image is left out
function New-TestFile([string]$Name, [string]$Date) {
    [pscustomobject]@{ Name = $Name; Extension = [IO.Path]::GetExtension($Name); LastWriteTime = [datetime]$Date }
}
$folder = @(
    (New-TestFile 'old.esd' '2026-01-01'), (New-TestFile 'W11-26H2-Arm64.iso' '2025-06-01'), (New-TestFile 'notes.txt' '2026-11-01'),
    (New-TestFile 'W11-26H2-Arm64.iso.source.json' '2026-11-02'), (New-TestFile 'big.iso.partial' '2026-11-03'), (New-TestFile 'new.wim' '2026-06-01'),
    (New-TestFile 'W11-24H2.iso' '2026-10-01'), (New-TestFile 'W11-LTSC2024-x64.iso' '2025-01-01')
)
foreach ($l in @(
        @{ T = 'W11 26H2 ARM64'; Case = 0; Want = 'W11-26H2-Arm64.iso, W11-24H2.iso, new.wim, old.esd, W11-LTSC2024-x64.iso' }
        @{ T = 'W11 LTSC 2024';  Case = 6; Want = 'W11-LTSC2024-x64.iso, W11-24H2.iso, new.wim, old.esd, W11-26H2-Arm64.iso' }
        @{ T = 'W10 1809 (no rule match)'; Case = 12; Want = 'W11-24H2.iso, new.wim, old.esd, W11-26H2-Arm64.iso, W11-LTSC2024-x64.iso' }
    )) {
    $facts = $cases[$l.Case].F
    $got = @(Get-LocalImageOrder -Files $folder -Pattern @(Get-IsoNamePattern (Resolve-PlatformProfile @facts)) | ForEach-Object { $_.Name }) -join ', '
    if ($got -ne $l.Want) { $bad++; 'FAIL local order {0}: {1} <> {2}' -f $l.T, $got, $l.Want } else { 'ok   local order {0,-26} {1}' -f $l.T, $got }
}
if (@(Get-LocalImageOrder -Files @() -Pattern @()).Count -ne 0) { $bad++; 'FAIL local order of an empty folder is not empty' } else { 'ok   local order of an empty folder is empty' }

# How close an image is to a machine (Get-RepairImageFit): DISM takes a damaged file from an
# image only when the image holds that very version of it, so the machine's own update level
# is the best there is, then its own release, then another release of the same code base. The
# case that started this: a machine at 26300.10251 was given the 24H2 image of June 2025.
$w26 = Resolve-PlatformProfile -Build 26300 -UBR 10251 -EditionID Professional -Release '26H2' -BuildLabEx '26100.1.amd64fre.ge_release.240331-1435'
$w26arm = Resolve-PlatformProfile -Build 26300 -UBR 10251 -EditionID Professional -Architecture ARM64 -Release '26H2' -BuildLabEx '26100.1.arm64fre.ge_release.240331-1435'
$w25 = Resolve-PlatformProfile -Build 26200 -UBR 10251 -EditionID Core -Release '25H2' -BuildLabEx '26100.1.amd64fre.ge_release.240331-1435'
$w24 = Resolve-PlatformProfile -Build 26100 -UBR 4400 -EditionID Enterprise -Release '24H2' -BuildLabEx '26100.1.amd64fre.ge_release.240331-1435'
$ltsc = Resolve-PlatformProfile -Build 26100 -UBR 4349 -EditionID EnterpriseS -Release '24H2' -BuildLabEx '26100.1.amd64fre.ge_release.240331-1435'
$s22 = Resolve-PlatformProfile -Build 20348 -UBR 6019 -ProductType 3 -EditionID ServerStandard -InstallationType Server -BuildLabEx '20348.1.amd64fre.fe_release.210507-1500'
$w7 = Resolve-PlatformProfile -Build 7601 -EditionID Professional -BuildLabEx '7601.24214.amd64fre.win7sp1_ldr.180801-1700'
foreach ($f in @(
        @{ T = '26H2 machine, the 26300.10251 image'; P = $w26; B = 26300; R = 10251; Level = 0; Distance = 0; Image = '26300.10251'; Machine = '26300.10251'; Says = 'own update level' }
        @{ T = '26H2 machine, the 24H2 image of 2025'; P = $w26; B = 26100; R = 4349; Level = 2; Distance = 5902; Image = '26100.4349'; Says = 'another release of this machine''s Windows \(26300\.10251\)' }
        @{ T = '26H2 machine, the 26300.9457 image'; P = $w26; B = 26300; R = 9457; Level = 1; Distance = 794; Says = 'this machine''s release at another update level \(the machine is at 10251\)' }
        @{ T = '26H2 machine, a 26100.10251 image'; P = $w26; B = 26100; R = 10251; Level = 0; Distance = 0 }
        @{ T = '25H2 machine, the 26300.10251 image'; P = $w25; B = 26300; R = 10251; Level = 0; Distance = 0; Machine = '26200.10251' }
        @{ T = '24H2 machine, the 24H2 image'; P = $w24; B = 26100; R = 4349; Level = 1; Distance = 51 }
        @{ T = '24H2 machine, the 26H2 image'; P = $w24; B = 26300; R = 10251; Level = 2; Distance = 5851 }
        @{ T = '26H2 machine, a 23H2 image'; P = $w26; B = 22631; R = 2861; Level = 9; Says = 'not this machine''s Windows' }
        @{ T = '26H2 machine, update level not known'; P = $w26; B = 26300; R = -1; Level = 1; Distance = -1; Image = '26300'; Says = '^this machine''s release$' }
        @{ T = 'Server 2022, its evaluation ISO'; P = $s22; B = 20348; R = 587; Level = 1; Distance = 5432 }
        @{ T = 'Windows 7, no update level'; P = $w7; B = 7601; R = 17514; Level = 1; Distance = -1; Machine = '7601' }
    )) {
    $fit = Get-RepairImageFit -Platform $f.P -Build $f.B -Revision $f.R
    $problems = @()
    if ($fit.Level -ne $f.Level) { $problems += "level $($fit.Level) <> $($f.Level)" }
    if ($f.ContainsKey('Distance') -and $fit.Distance -ne $f.Distance) { $problems += "distance $($fit.Distance) <> $($f.Distance)" }
    if ($f.ContainsKey('Image') -and $fit.Image -ne $f.Image) { $problems += "image '$($fit.Image)' <> '$($f.Image)'" }
    if ($f.ContainsKey('Machine') -and $fit.Machine -ne $f.Machine) { $problems += "machine '$($fit.Machine)' <> '$($f.Machine)'" }
    if ($f.ContainsKey('Says') -and $fit.Text -notmatch $f.Says) { $problems += "text '$($fit.Text)'" }
    if ($problems) { $bad++; 'FAIL fit {0}: {1}' -f $f.T, ($problems -join '; ') }
    else { 'ok   fit {0,-38} level {1}, {2}' -f $f.T, $fit.Level, $fit.Text }
}
# the rank puts them in order, the closest first
$ranks = @(@(@(26300, 10251), @(26300, 9457), @(26300, -1), @(26200, 6584), @(26100, 4349), @(22631, 2861)) | ForEach-Object { (Get-RepairImageFit -Platform $w26 -Build $_[0] -Revision $_[1]).Rank })
if ((@($ranks | Sort-Object) -join ',') -ne ($ranks -join ',') -or @($ranks | Sort-Object -Unique).Count -ne $ranks.Count) { $bad++; 'FAIL fit ranks are not in order: {0}' -f ($ranks -join ', ') }
else { 'ok   fit ranks: own level, own release, level not known, a nearer and a further other release, another Windows' }

# What is done with the image a place has come up with (Get-ImageDecision): one of the machine's
# own release is taken; one of another release is held while a place is left to ask
$fit0 = Get-RepairImageFit -Platform $w26 -Build 26300 -Revision 10251
$fit1 = Get-RepairImageFit -Platform $w26 -Build 26300 -Revision 9457
$fit2 = Get-RepairImageFit -Platform $w26 -Build 26100 -Revision 4349
$fit2near = Get-RepairImageFit -Platform $w26 -Build 26200 -Revision 6584
foreach ($d in @(
        @{ T = 'the machine''s own update level'; Fit = $fit0; Held = $null; More = $true; Want = 'Use, the new one' }
        @{ T = 'the machine''s own release'; Fit = $fit1; Held = $null; More = $true; Want = 'Use, the new one' }
        @{ T = 'another release, a place left to ask'; Fit = $fit2; Held = $null; More = $true; Want = 'Hold, the new one' }
        @{ T = 'another release, no place left'; Fit = $fit2; Held = $null; More = $false; Want = 'Use, the new one' }
        @{ T = 'a closer one after one that was held'; Fit = $fit0; Held = $fit2; More = $true; Want = 'Use, the new one' }
        @{ T = 'a further one, no place left'; Fit = $fit2; Held = $fit2near; More = $false; Want = 'Use, the held one' }
        @{ T = 'a further one, a place left'; Fit = $fit2; Held = $fit2near; More = $true; Want = 'Hold, the held one' }
        @{ T = 'one as close as the held one'; Fit = $fit2; Held = $fit2; More = $false; Want = 'Use, the held one' }
    )) {
    $decision = Get-ImageDecision -Fit $d.Fit -HeldFit $d.Held -MorePlaces $d.More
    $got = '{0}, the {1} one' -f $decision.Action, $(if ($decision.Held) { 'held' } else { 'new' })
    if ($got -ne $d.Want) { $bad++; 'FAIL decision {0}: {1} <> {2}' -f $d.T, $got, $d.Want } else { 'ok   decision {0,-38} {1}' -f $d.T, $got }
}

# Which of Microsoft's offers is fetched (Get-MicrosoftItemOrder): the kind the machine needs
# first, then the closest to its update level; what cannot repair it is left out, and with an
# image already at hand only a closer one counts
$fromService = [pscustomobject]@{ Rank = 2; Build = 26300; Revision = 10251; Name = 'service' }
$fromFixed = [pscustomobject]@{ Rank = 2; Build = 26100; Revision = 4349; Name = 'fixed' }
$fromLtsc = [pscustomobject]@{ Rank = 0; Build = 26100; Revision = 1742; Name = 'ltsc' }
$fromOther = [pscustomobject]@{ Rank = 2; Build = 22631; Revision = 2861; Name = 'other' }
$twin = [pscustomobject]@{ Rank = 2; Build = 26100; Revision = 4349; Name = 'twin' }
foreach ($o in @(
        @{ T = '26H2 machine at 10251'; P = $w26; Offer = @($fromFixed, $fromService); Want = 'service, fixed' }
        @{ T = '26H2 on ARM64 at 10251'; P = $w26arm; Offer = @($fromFixed, $fromService); Want = 'service, fixed' }
        @{ T = '25H2 machine at 10251'; P = $w25; Offer = @($fromFixed, $fromService); Want = 'service, fixed' }
        @{ T = '24H2 machine at 4400'; P = $w24; Offer = @($fromService, $fromFixed); Want = 'fixed, service' }
        @{ T = 'another Windows is left out'; P = $w26; Offer = @($fromOther, $fromFixed); Want = 'fixed' }
        @{ T = 'LTSC: its own ISO first'; P = $ltsc; Offer = @($fromService, $fromFixed, $fromLtsc); Want = 'ltsc, fixed, service' }
        @{ T = 'equally close: as they were given'; P = $w26; Offer = @($twin, $fromFixed); Want = 'twin, fixed' }
        @{ T = 'the 24H2 image at hand'; P = $w26; Offer = @($fromFixed, $fromService); Closer = $fit2.Rank; Want = 'service' }
        @{ T = 'the 26300.9457 image at hand'; P = $w26; Offer = @($fromFixed, $fromService); Closer = $fit1.Rank; Want = 'service' }
        @{ T = 'the machine''s own level at hand'; P = $w26; Offer = @($fromFixed, $fromService); Closer = $fit0.Rank; Want = '' }
        @{ T = 'nothing offered'; P = $w26; Offer = @(); Want = '' }
    )) {
    $arguments = @{ Platform = $o.P; Offer = $o.Offer }
    if ($o.ContainsKey('Closer')) { $arguments['CloserThan'] = $o.Closer }
    $got = @(Get-MicrosoftItemOrder @arguments | ForEach-Object { $_.Name }) -join ', '
    if ($got -ne $o.Want) { $bad++; 'FAIL offers {0}: {1} <> {2}' -f $o.T, $got, $o.Want } else { 'ok   offers {0,-38} {1}' -f $o.T, $(if ($got) { $got } else { '(none)' }) }
}

# What the update service answers when it is asked for the Media Creation Tool's catalog
# (ConvertFrom-CatalogAnswer): where the catalog is, its size and its SHA256
$digest = [Convert]::ToBase64String([byte[]](0..31))
$hex = -join (0..31 | ForEach-Object { '{0:x2}' -f $_ })
$place = '{{"FileName":"products.cab","Size":43153,"Language":null,"Digest":"{0}","ContentType":"Metadata","Url":"{1}"}}'
$url = 'http://tlu.dl.delivery.mp.microsoft.com/filestreamingservice/files/3bfd2a80?P1=1797399777&P2=404'
foreach ($a in @(
        @{ T = 'the catalog'; Json = '[{"UpdateIds":["2e292d87"],"FileLocations":[' + ($place -f $digest, $url) + ']}]'; Want = "$url|43153|$hex" }
        @{ T = 'the second place when the first is no address'; Json = '[{"FileLocations":[' + ($place -f $digest, 'ftp://example.com/x') + ',' + ($place -f $digest, $url) + ']}]'; Want = "$url|43153|$hex" }
        @{ T = 'no catalog offered'; Json = '[]'; Want = '' }
        @{ T = 'an answer without a file'; Json = '[{"UpdateIds":["2e292d87"]}]'; Want = '' }
        @{ T = 'a hash that is not a SHA256'; Json = '[{"FileLocations":[' + ($place -f 'AAECAw==', $url) + ']}]'; Want = '' }
        @{ T = 'a hash that is not base64'; Json = '[{"FileLocations":[' + ($place -f '***', $url) + ']}]'; Want = '' }
        @{ T = 'not JSON'; Json = '<html>Service unavailable</html>'; Want = '' }
        @{ T = 'nothing'; Json = ''; Want = '' }
    )) {
    $where = ConvertFrom-CatalogAnswer -Json $a.Json
    $got = if ($where) { '{0}|{1}|{2}' -f $where.Url, $where.Size, $where.Sha256 } else { '' }
    if ($got -ne $a.Want) { $bad++; 'FAIL answer {0}: {1} <> {2}' -f $a.T, $got, $a.Want } else { 'ok   answer {0,-46} {1}' -f $a.T, $(if ($got) { 'address, size and hash' } else { 'no catalog' }) }
}

# Which file of a catalog is this machine's (Select-CatalogItem): architecture, edition and
# language, with the build and update level its name gives. The update service's catalog gives
# a SHA256 for each file, the catalogs at a fixed address a SHA1.
function Get-TestCatalog([string]$Hash, [object[]]$Rows) {
    $files = foreach ($r in $Rows) {
        '<File id=""><FileName>{0}</FileName><LanguageCode>{1}</LanguageCode><Edition>{2}</Edition><Architecture>{3}</Architecture><Size>{4}</Size><{5}>{6}</{5}><FilePath>http://dl.delivery.mp.microsoft.com/files/{0}</FilePath></File>' -f $r.N, $r.L, $r.E, $r.A, $r.S, $Hash, $r.H
    }
    [xml]('<MCT><Catalogs><Catalog version="2.1"><PublishedMedia id="" release=""><Files>{0}</Files></PublishedMedia></Catalog></Catalogs></MCT>' -f ($files -join ''))
}
$stem = '26300.10251.261209-2346.26h2_ge_release_svc_refresh_'
$current = Get-TestCatalog 'Sha256' @(
    @{ N = $stem + 'CLIENTCONSUMER_RET_x64FRE_de-de.esd'; L = 'de-de'; E = 'Professional'; A = 'x64'; S = 6500000001; H = 'DE' * 32 }
    @{ N = $stem + 'CLIENTCONSUMER_RET_A64FRE_en-us.esd'; L = 'en-us'; E = 'Professional'; A = 'ARM64'; S = 6439436127; H = 'A6' * 32 }
    @{ N = $stem + 'CLIENTCONSUMER_RET_x64FRE_en-us.esd'; L = 'en-us'; E = 'Core'; A = 'x64'; S = 6602654831; H = 'AB' * 32 }
    @{ N = $stem + 'CLIENTCONSUMER_RET_x64FRE_en-us.esd'; L = 'en-us'; E = 'Professional'; A = 'x64'; S = 6602654831; H = 'AB' * 32 }
    @{ N = $stem + 'CLIENTBUSINESS_VOL_x64FRE_en-us.esd'; L = 'en-us'; E = 'Enterprise'; A = 'x64'; S = 6462509973; H = 'EE' * 32 }
)
$frozen = Get-TestCatalog 'Sha1' @(
    @{ N = '26100.4349.250607-1500.ge_release_svc_refresh_CLIENTCONSUMER_RET_x64FRE_en-us.esd'; L = 'en-us'; E = 'Professional'; A = 'x64'; S = 4680320173; H = '8CEAB2838F8E90180AC7490E8752157FB05588CB' }
    @{ N = 'install_x64_en-us.esd'; L = 'en-us'; E = 'Professional'; A = 'x86'; S = 1; H = 'AA' * 20 }
)
function Get-TestMachine([string]$Edition = 'Professional', [string]$Architecture = 'AMD64', [string]$Language = 'en-us') {
    Resolve-PlatformProfile -Build 26300 -UBR 10251 -EditionID $Edition -Architecture $Architecture -Language $Language -BuildLabEx '26100.1.amd64fre.ge_release.240331-1435'
}
foreach ($s in @(
        @{ T = 'Pro x64 en-us'; Xml = $current; P = (Get-TestMachine); Want = 'CONSUMER_RET_x64FRE_en-us|26300.10251|sha256 ' + ('ab' * 32) + '|6602654831|' }
        @{ T = 'Home x64 en-us'; Xml = $current; P = (Get-TestMachine 'Core'); Want = 'CONSUMER_RET_x64FRE_en-us|26300.10251|sha256 ' + ('ab' * 32) + '|6602654831|' }
        @{ T = 'Pro ARM64 en-us'; Xml = $current; P = (Get-TestMachine 'Professional' 'ARM64'); Want = 'CONSUMER_RET_A64FRE_en-us|26300.10251|sha256 ' + ('a6' * 32) + '|6439436127|' }
        @{ T = 'Enterprise x64 en-us'; Xml = $current; P = (Get-TestMachine 'Enterprise'); Want = 'BUSINESS_VOL_x64FRE_en-us|26300.10251|sha256 ' + ('ee' * 32) + '|6462509973|' }
        @{ T = 'Pro x64 de-de'; Xml = $current; P = (Get-TestMachine 'Professional' 'AMD64' 'de-de'); Want = 'CONSUMER_RET_x64FRE_de-de|26300.10251|sha256 ' + ('de' * 32) + '|6500000001|' }
        @{ T = 'an edition it does not list'; Xml = $current; P = (Get-TestMachine 'EnterpriseS'); Want = 'CONSUMER_RET_x64FRE_en-us|26300.10251|sha256 ' + ('ab' * 32) + '|6602654831|Microsoft has no EnterpriseS en-us image; using Professional en-us.' }
        @{ T = 'a language it does not list'; Xml = $current; P = (Get-TestMachine 'Professional' 'AMD64' 'fr-fr'); Want = 'CONSUMER_RET_x64FRE_en-us|26300.10251|sha256 ' + ('ab' * 32) + '|6602654831|Microsoft has no Professional fr-fr image; using Professional en-us.' }
        @{ T = 'Enterprise in a language it does not list'; Xml = $current; P = (Get-TestMachine 'Enterprise' 'AMD64' 'fr-fr'); Want = 'BUSINESS_VOL_x64FRE_en-us|26300.10251|sha256 ' + ('ee' * 32) + '|6462509973|Microsoft has no Enterprise fr-fr image; using Enterprise en-us.' }
        @{ T = 'an architecture it does not list'; Xml = $current; P = (Get-TestMachine 'Professional' 'x86'); Want = '' }
        @{ T = 'the fixed catalog: a SHA1'; Xml = $frozen; P = (Get-TestMachine); Want = 'CONSUMER_RET_x64FRE_en-us|26100.4349|sha1 8ceab2838f8e90180ac7490e8752157fb05588cb|4680320173|' }
        @{ T = 'a name without a version'; Xml = $frozen; P = (Get-TestMachine 'Professional' 'x86'); Want = 'install_x64_en-us|0.-1|sha1 ' + ('aa' * 20) + '|1|' }
    )) {
    $item = Select-CatalogItem -Xml $s.Xml -Platform $s.P
    $got = ''
    if ($item) {
        $hash = if ($item.Sha256) { 'sha256 ' + $item.Sha256 } elseif ($item.Sha1) { 'sha1 ' + $item.Sha1 } else { 'no hash' }
        $got = '{0}|{1}.{2}|{3}|{4}|{5}' -f ($item.Name -replace '^.*(CONSUMER|BUSINESS)', '$1' -replace '\.esd$', ''), $item.Build, $item.Revision, $hash, $item.Size, $item.Note
        if ($item.Sha256 -and $item.Sha1) { $got += ' (two hashes)' }
        if ($item.Source -ne 'Microsoft' -or $item.DownloadUrl -notmatch '^http://dl\.delivery\.mp\.microsoft\.com/files/') { $got += ' (not a Microsoft item)' }
    }
    if ($got -ne $s.Want) { $bad++; 'FAIL catalog {0}: {1} <> {2}' -f $s.T, $got, $s.Want } else { 'ok   catalog {0,-42} {1}' -f $s.T, $(if ($item) { '{0} {1}.{2}' -f ($item.Name -replace '^.*_(RET|VOL)_', '' -replace '^install_', ''), $item.Build, $item.Revision } else { 'no image' }) }
}

# Whether DISM took the source it was given (Get-DismSourceRefusal). It does not fail when it
# did not: it notes a warning in its own log and repairs without a source. That is how an
# install.esd given as /Source:ESD:... was never read; DISM knows the prefix wim: only.
$dismLog = @(
    '2026-12-15 00:10:53, Info                  DISM   DISM.EXE: Executing command line: "C:\WINDOWS\system32\Dism.exe" /Online /Cleanup-Image /CheckHealth'
    '2026-12-15 00:10:58, Info                  DISM   DISM.EXE: Executing command line: "C:\WINDOWS\system32\Dism.exe" /Online /Cleanup-Image /RestoreHealth /Source:ESD:C:\Win-Maint\install.esd:6 /LimitAccess'
    '2026-12-15 00:10:58, Warning               DISM   DISM Package Manager: PID=5472 TID=11112 CBS AddSource failed with HRESULT=0x8007007B! - CDISMPackageManager::Internal_Finalize'
    '   a line that goes on from the one before it'
    '2026-12-15 00:11:31, Info                  DISM   DISM Package Manager: PID=5472 TID=11728  Error in operation: The repair content could not be found anywhere. (CBS HRESULT=0x800f0915) - CCbsConUIHandler::Error'
)
foreach ($r in @(
        @{ T = 'a source that was not taken'; Line = $dismLog; Since = [datetime]'2026-12-15 00:10:58'; Want = '0x8007007b' }
        @{ T = 'the same, asked a moment earlier'; Line = $dismLog; Since = [datetime]'2026-12-15 00:10:40'; Want = '0x8007007b' }
        @{ T = 'a refusal of an earlier run does not count'; Line = $dismLog; Since = [datetime]'2026-12-15 00:10:59'; Want = '' }
        @{ T = 'a run whose source was taken'; Line = @($dismLog[0, 1, 4]); Since = [datetime]'2026-12-15 00:10:58'; Want = '' }
        @{ T = 'an empty log'; Line = @(); Since = [datetime]'2026-12-15 00:10:58'; Want = '' }
    )) {
    $got = [string](Get-DismSourceRefusal -Line $r.Line -Since $r.Since)
    if ($got -ne $r.Want) { $bad++; 'FAIL refusal {0}: {1} <> {2}' -f $r.T, $got, $r.Want } else { 'ok   refusal {0,-44} {1}' -f $r.T, $(if ($got) { $got } else { 'none' }) }
}

# What a scan of the component store says (Get-ComponentStoreVerdict): only damage, or a scan
# without a verdict, makes the run look for a repair image. A healthy store needs none.
foreach ($v in @(
        @{ T = 'a healthy store'; Code = 0; State = 'Healthy'; Want = 'no image; known'; Says = 'healthy.*no repair image is needed' }
        @{ T = 'damage that can be repaired'; Code = 0; State = 'Repairable'; Want = 'repair; known'; Says = 'found damage.*can be repaired' }
        @{ T = 'damage Windows calls not repairable'; Code = 0; State = 'NonRepairable'; Want = 'repair; known'; Says = 'tried all the same' }
        @{ T = 'a scan that failed'; Code = -2146498529; State = 'Healthy'; Want = 'repair; not known'; Says = 'no verdict \(DISM ended with 0x800F081F\)' }
        @{ T = 'a state that cannot be read'; Code = 0; State = ''; Want = 'repair; not known'; Says = 'no verdict \(the state of the store could not be read\)' }
        @{ T = 'a state nobody knows'; Code = 0; State = 'Unsupported'; Want = 'repair; not known'; Says = 'the state reads "Unsupported"' }
    )) {
    $verdict = Get-ComponentStoreVerdict -ScanCode $v.Code -State $v.State
    $got = '{0}; {1}' -f $(if ($verdict.Damaged) { 'repair' } else { 'no image' }), $(if ($verdict.Known) { 'known' } else { 'not known' })
    if ($got -ne $v.Want -or $verdict.Text -notmatch $v.Says) { $bad++; 'FAIL verdict {0}: {1} <> {2}; {3}' -f $v.T, $got, $v.Want, $verdict.Text } else { 'ok   verdict {0,-38} {1}' -f $v.T, $got }
}

# Which image is removed from the work folder (Test-ImageReplaced): one of another release
# that the script downloaded itself, once the machine's own is there beside it. The image in
# use, an image of the machine's own release and an image somebody put there all stay.
foreach ($x in @(
        @{ T = 'the 24H2 image beside the machine''s own'; Fit = $fit2; Best = $fit0; From = 'Microsoft'; Want = $true }
        @{ T = 'the same, beside an older one of its release'; Fit = $fit2; Best = $fit1; From = 'Microsoft'; Want = $true }
        @{ T = 'the same, downloaded from the share'; Fit = $fit2; Best = $fit0; From = 'Share'; Want = $true }
        @{ T = 'the same, put there by hand'; Fit = $fit2; Best = $fit0; From = 'Local'; Want = $false }
        @{ T = 'the same, without a record'; Fit = $fit2; Best = $fit0; From = ''; Want = $false }
        @{ T = 'the 24H2 image beside a closer one of another release'; Fit = $fit2; Best = $fit2near; From = 'Microsoft'; Want = $false }
        @{ T = 'an older image of the machine''s release'; Fit = $fit1; Best = $fit0; From = 'Microsoft'; Want = $false }
        @{ T = 'the image in use'; Fit = $fit0; Best = $fit0; From = 'Microsoft'; Want = $false }
        @{ T = 'the only image there'; Fit = $fit2; Best = $null; From = 'Microsoft'; Want = $false }
    )) {
    $got = [bool](Test-ImageReplaced -Fit $x.Fit -BestFit $x.Best -Source $x.From)
    if ($got -ne $x.Want) { $bad++; 'FAIL replaced {0}: {1} <> {2}' -f $x.T, $got, $x.Want } else { 'ok   replaced {0,-52} {1}' -f $x.T, $(if ($got) { 'removed' } else { 'stays' }) }
}

# What the volume step does with each fixed volume: a full check by default (at restart for a
# volume in use), an online scan with -SkipBootCheck, and a reason for every volume left out
$volumes = @(
    [pscustomobject]@{ Letter = 'C'; FileSystem = 'NTFS' }, [pscustomobject]@{ Letter = 'E'; FileSystem = 'FAT32' },
    [pscustomobject]@{ Letter = 'F'; FileSystem = 'exFAT' }, [pscustomobject]@{ Letter = 'G'; FileSystem = 'ReFS' },
    [pscustomobject]@{ Letter = 'H'; FileSystem = '' }
)
foreach ($v in @(
        @{ T = 'default';                     A = @{ BootCheck = $true; Modern = $true };   Want = 'C=Full, E=Full, F=Full, G=Skip, H=Skip' }
        @{ T = 'default, before Windows 8';   A = @{ BootCheck = $true; Modern = $false };  Want = 'C=Full, E=Full, F=Full, G=Skip, H=Skip' }
        @{ T = '-SkipBootCheck';              A = @{ BootCheck = $false; Modern = $true };  Want = 'C=Scan, E=Skip, F=Skip, G=Skip, H=Skip' }
        @{ T = '-SkipBootCheck, before W8';   A = @{ BootCheck = $false; Modern = $false }; Want = 'C=Chkdsk, E=Skip, F=Skip, G=Skip, H=Skip' }
    )) {
    $arguments = $v.A
    $plan = @(Get-VolumeCheckPlan -Volumes $volumes @arguments)
    $got = @($plan | ForEach-Object { '{0}={1}' -f $_.Letter, $_.Action }) -join ', '
    if ($got -ne $v.Want) { $bad++; 'FAIL volume plan {0}: {1} <> {2}' -f $v.T, $got, $v.Want } else { 'ok   volume plan {0,-26} {1}' -f $v.T, $got }
    $silent = @($plan | Where-Object { $_.Action -eq 'Skip' -and -not $_.Reason })
    if ($silent) { $bad++; 'FAIL volume plan {0}: a volume is left out without a reason' -f $v.T }
}
if (@(Get-VolumeCheckPlan -Volumes @()).Count -ne 0) { $bad++; 'FAIL volume plan of no volumes is not empty' } else { 'ok   volume plan of no volumes is empty' }

# Windows Update error codes: which kind of trouble a code means. Only 'Agent' (Windows Update's
# own services and files) is what the repair resets, so only that kind starts it unasked.
foreach ($k in @(
        @(-2145107924, 'Network'), @('0x8024402C', 'Network'), @('0x80072EE2', 'Network'), @('0x80244022', 'Network'),
        @('0x80242014', 'Waiting'), @('0x80240016', 'Waiting'), @('0x800F081F', 'Servicing'), @('0x80073712', 'Servicing'),
        @('0x80070570', 'Servicing'), @('0x80070070', 'DiskSpace'), @('0x8024002E', 'Policy'), @('0x80070005', 'Access'),
        @('0x80070643', 'Installer'), @('0x80070422', 'Agent'), @('0x80248007', 'Agent'), @('0x8024200D', 'Agent'),
        @('0x80070002', 'Agent'), @('Exception from HRESULT: 0x80246007', 'Agent'), @('0x80004005', 'Other'), @('', 'Other'), @(0, 'Other'), @($null, 'Other')
    )) {
    $got = Get-UpdateErrorKind $k[0]
    if ($got -ne $k[1]) { $bad++; 'FAIL update error {0}: {1} <> {2}' -f $k[0], $got, $k[1] } else { 'ok   update error {0,-36} {1}' -f $k[0], $got }
}
foreach ($t in @(@(-2145107924, '0x8024402C'), @('-2147024891', '0x80070005'), @('code 0x8024a10a here', '0x8024A10A'), @(2149842976, '0x80240020'), @('nothing', ''), @(0, ''))) {
    $got = ConvertTo-ErrorCodeText $t[0]
    if ($got -ne $t[1]) { $bad++; 'FAIL error code text {0}: {1} <> {2}' -f $t[0], $got, $t[1] } else { 'ok   error code text {0,-22} {1}' -f $t[0], $got }
}

# When a search that came back counts as failed: it ended with errors and found nothing
foreach ($s in @(
        @{ T = 'succeeded, nothing found';        R = 2; N = 0; C = @(); Want = '' }
        @{ T = 'succeeded, 3 found';              R = 2; N = 3; C = @(); Want = '' }
        @{ T = 'with errors, nothing found';      R = 3; N = 0; C = @('0x80240438'); Want = '0x80240438' }
        @{ T = 'with errors, 2 codes, nothing';   R = 3; N = 0; C = @('', '0x8024402C', '0x80240438'); Want = '0x8024402C' }
        @{ T = 'with errors, but 2 found';        R = 3; N = 2; C = @('0x80240438'); Want = '' }
        @{ T = 'failed, no code';                 R = 4; N = 0; C = @(); Want = '0x80004005' }
    )) {
    $got = Get-UpdateSearchError -ResultCode $s.R -Count $s.N -Codes $s.C
    if ($got -ne $s.Want) { $bad++; 'FAIL update search {0}: {1} <> {2}' -f $s.T, $got, $s.Want } else { 'ok   update search {0,-34} {1}' -f $s.T, $(if ($got) { $got } else { 'fine' }) }
}

# When Windows Update counts as not working: a service it needs is disabled or missing, it does
# not answer, or its three newest installations all failed with errors of its own
$now = [datetime]'2026-12-04 12:00'
function New-TestService([string]$Name, [string]$Mode, [bool]$Exists = $true) { [pscustomobject]@{ Name = $Name; Exists = $Exists; StartMode = $Mode } }
function New-TestInstall([int]$DaysAgo, [int]$Result, [string]$Code, [int]$Operation = 1) {
    [pscustomobject]@{ Date = $now.AddDays(-$DaysAgo); Title = 'Update'; Operation = $Operation; Result = $Result; Code = $Code }
}
$healthy = @((New-TestService 'wuauserv' 'Manual'), (New-TestService 'bits' 'Manual'), (New-TestService 'cryptsvc' 'Auto'), (New-TestService 'TrustedInstaller' 'Manual'))
foreach ($r in @(
        @{ T = 'healthy, no history';            S = $healthy; H = @(); Want = '' }
        @{ T = 'does not answer';                S = $healthy; H = @(); A = '0x80080005'; Want = 'Windows Update does not answer (0x80080005)=True' }
        @{ T = 'does not answer, access denied'; S = $healthy; H = @(); A = '0x80070005'; Want = '' }
        @{ T = 'does not answer, network';       S = $healthy; H = @(); A = '0x8024402C'; Want = '' }
        @{ T = 'wuauserv disabled';              S = @((New-TestService 'wuauserv' 'Disabled'), (New-TestService 'bits' 'Manual')); H = @(); Want = 'the wuauserv service is disabled=True' }
        @{ T = 'bits missing';                   S = @((New-TestService 'wuauserv' 'Manual'), (New-TestService 'bits' '' $false)); H = @(); Want = 'the bits service is missing=False' }
        @{ T = 'last 3 failed, own errors';      S = $healthy; H = @((New-TestInstall 1 4 '0x80248007'), (New-TestInstall 2 4 '0x8024200D'), (New-TestInstall 3 4 '0x80248007'), (New-TestInstall 9 2 ''))
           Want = 'the last 3 update installations failed (0x80248007, 0x8024200D)=True' }
        @{ T = 'last 3 failed, network';         S = $healthy; H = @((New-TestInstall 1 4 '0x80072EE2'), (New-TestInstall 2 4 '0x80072EE2'), (New-TestInstall 3 4 '0x80072EE2')); Want = '' }
        @{ T = 'last 3 failed, installer';       S = $healthy; H = @((New-TestInstall 1 4 '0x80070643'), (New-TestInstall 2 4 '0x80070643'), (New-TestInstall 3 4 '0x80070643')); Want = '' }
        @{ T = 'a success among the last 3';     S = $healthy; H = @((New-TestInstall 1 4 '0x80248007'), (New-TestInstall 2 2 ''), (New-TestInstall 3 4 '0x80248007'), (New-TestInstall 4 4 '0x80248007')); Want = '' }
        @{ T = 'only 2 failures';                S = $healthy; H = @((New-TestInstall 1 4 '0x80248007'), (New-TestInstall 2 4 '0x80248007')); Want = '' }
        @{ T = '3 failures, but old';            S = $healthy; H = @((New-TestInstall 70 4 '0x80248007'), (New-TestInstall 80 4 '0x80248007'), (New-TestInstall 90 4 '0x80248007')); Want = '' }
        @{ T = 'uninstalls and unfinished skipped'; S = $healthy; H = @((New-TestInstall 1 4 '0x80248007' 2), (New-TestInstall 1 1 ''), (New-TestInstall 2 4 '0x80248007'), (New-TestInstall 3 4 '0x80248007'), (New-TestInstall 4 4 '0x80248007'))
           Want = 'the last 3 update installations failed (0x80248007)=True' }
    )) {
    $got = @(Get-UpdateRepairReason -Services $r.S -History $r.H -Now $now -AgentError ([string]$r.A) | ForEach-Object { '{0}={1}' -f $_.Text, $_.Repair }) -join '; '
    if ($got -ne $r.Want) { $bad++; 'FAIL update health {0}: {1} <> {2}' -f $r.T, $got, $r.Want } else { 'ok   update health {0,-34} {1}' -f $r.T, $(if ($got) { $got } else { 'healthy' }) }
}

# When Disk Cleanup counts as doing something between two looks at it. Its window, sitting
# idle, was seen to use 0.25 to 0.34 processor seconds in 20 to 30 seconds and to make no file
# operation (2026-12-05); counting that as work kept the guard from ever acting.
function New-TestLook([double]$Own, [double]$Io, [double]$Helpers = 0, [string]$Processes = '6452') {
    [pscustomobject]@{ Own = $Own; Io = $Io; Helpers = $Helpers; Processes = $Processes }
}
foreach ($b in @(
        @{ T = 'idle window, 30 s, as seen';         B = (New-TestLook 17.95 731); A = (New-TestLook 18.2 731); S = 30; Want = $false }
        @{ T = 'idle window, 20 s, as seen';         B = (New-TestLook 17.86 731); A = (New-TestLook 18.2 731); S = 20; Want = $false }
        @{ T = 'idle window, one 5 s look';          B = (New-TestLook 18.2 731); A = (New-TestLook 18.285 731); S = 5; Want = $false }
        @{ T = 'idle window on a slow processor';    B = (New-TestLook 40 731); A = (New-TestLook 40.6 731); S = 5; Want = $false }
        @{ T = 'one stray file operation';           B = (New-TestLook 18.2 731); A = (New-TestLook 18.25 732); S = 5; Want = $false }
        @{ T = 'deleting files';                     B = (New-TestLook 3 900); A = (New-TestLook 3.4 5200); S = 5; Want = $true }
        @{ T = 'a few file operations a second';     B = (New-TestLook 3 900); A = (New-TestLook 3.02 906); S = 5.2; Want = $true }
        @{ T = 'servicing at work';                  B = (New-TestLook 5 800 120 '880,6452'); A = (New-TestLook 5.04 800 124.5 '880,6452'); S = 5; Want = $true }
        @{ T = 'servicing there, but idle';          B = (New-TestLook 5 800 120 '880,6452'); A = (New-TestLook 5.04 800 120.01 '880,6452'); S = 5; Want = $false }
        @{ T = 'a servicing process started';        B = (New-TestLook 5 800); A = (New-TestLook 5.04 800 0.02 '880,6452'); S = 5; Want = $true }
        @{ T = 'a servicing process ended';          B = (New-TestLook 5 800 120 '880,6452'); A = (New-TestLook 5.04 800); S = 5; Want = $true }
        @{ T = 'much processor time of its own';     B = (New-TestLook 5 800); A = (New-TestLook 7.5 800); S = 5; Want = $true }
        @{ T = 'no file count: processor time';      B = (New-TestLook 18.2 -1); A = (New-TestLook 18.285 -1); S = 5; Want = $true }
        @{ T = 'no file count: nothing at all';      B = (New-TestLook 18.2 -1); A = (New-TestLook 18.2 -1); S = 5; Want = $false }
        @{ T = 'no file count in one look only';     B = (New-TestLook 18.2 731); A = (New-TestLook 18.2 -1); S = 5; Want = $false }
        @{ T = 'no time between the looks';          B = (New-TestLook 3 900); A = (New-TestLook 3.4 5200); S = 0; Want = $false }
        @{ T = 'no first look';                      B = $null; A = (New-TestLook 3.4 5200); S = 5; Want = $false }
    )) {
    $got = Test-CleanMgrBusy -Before $b.B -After $b.A -Seconds $b.S
    if ($got -isnot [bool] -or $got -ne $b.Want) { $bad++; 'FAIL disk cleanup {0}: {1} <> {2}' -f $b.T, $got, $b.Want } else { 'ok   disk cleanup {0,-34} {1}' -f $b.T, $(if ($got) { 'working' } else { 'idle' }) }
}

# The check for a newer version at the start of the script: what a kit list says, how two
# versions stand to each other, which addresses are asked, what is done and said, the
# signature of a kit list, and the command line the script starts itself again with
$hash = 'A1' * 32
function New-TestList([string]$Version, [string]$Name = 'Win-Maint.ps1', [string]$Sha = $hash, [string]$More = '') {
    '{{"name":"Win-Maint","version":"{0}","files":[{{"name":"{1}","size":892395,"sha256":"{2}"}}]{3}}}' -f $Version, $Name, $Sha, $More
}
foreach ($k in @(
        @{ T = 'a kit list';                  J = (New-TestList '2026.12.11.1'); Want = '2026.12.11.1|Win-Maint.ps1|892395|' + $hash.ToLower() + '|' }
        @{ T = 'the version as it is written'; J = (New-TestList '2026.12.05.4'); Want = '2026.12.05.4|Win-Maint.ps1|892395|' + $hash.ToLower() + '|' }
        @{ T = 'not JSON';                    J = '<html>Not found</html>'; Want = '||||the answer is not a kit list' }
        @{ T = 'empty';                       J = ''; Want = '||||the answer is not a kit list' }
        @{ T = 'no version';                  J = '{"files":[{"name":"Win-Maint.ps1","sha256":"' + $hash + '"}]}'; Want = '||||the kit list names no version' }
        @{ T = 'a version that is none';      J = (New-TestList 'newest'); Want = '||||the kit list names no version' }
        @{ T = 'a version and a line feed';   J = (New-TestList '2026.12.11.3\n'); Want = '||||the kit list names no version' }
        @{ T = 'a version after a space';     J = (New-TestList ' 2026.12.11.3'); Want = '||||the kit list names no version' }
        @{ T = 'a version with a sign';       J = (New-TestList '+2026.12.11.3'); Want = '||||the kit list names no version' }
        @{ T = 'a version and more text';     J = (New-TestList '2026.12.11.3 (run this)'); Want = '||||the kit list names no version' }
        @{ T = 'a path as a file name';       J = (New-TestList '2026.12.11.1' '..\\evil.ps1'); Want = '||||the kit list has an entry this script does not take: ..\evil.ps1' }
        @{ T = 'a file name and a line feed'; J = (New-TestList '2026.12.11.1' 'Win-Maint.ps1\n'); Want = '||||the kit list has an entry this script does not take: Win-Maint.ps1' }
        @{ T = 'a hash that is none';         J = (New-TestList '2026.12.11.1' 'Win-Maint.ps1' 'abc'); Want = '||||the kit list has an entry this script does not take: Win-Maint.ps1' }
        @{ T = 'a hash and a line feed';      J = (New-TestList '2026.12.11.1' 'Win-Maint.ps1' ($hash + '\n')); Want = '||||the kit list has an entry this script does not take: Win-Maint.ps1' }
        @{ T = 'without the script';          J = (New-TestList '2026.12.11.1' 'Other.ps1'); Want = '||||the kit list does not name Win-Maint.ps1' }
        @{ T = 'no files';                    J = '{"version":"2026.12.11.1","files":[]}'; Want = '||||the kit list does not name Win-Maint.ps1' }
    )) {
    $kit = ConvertFrom-KitList $k.J
    $first = @($kit.Files)[0]
    $got = '{0}|{1}|{2}|{3}|{4}' -f $kit.Version, $(if ($first) { $first.Name }), $(if ($first) { $first.Size }), $(if ($first) { $first.Sha256 }), $kit.Problem
    if ($got -ne $k.Want) { $bad++; 'FAIL kit list {0}: {1} <> {2}' -f $k.T, $got, $k.Want } else { 'ok   kit list {0,-34} {1}' -f $k.T, $(if ($kit.Problem) { $kit.Problem } else { $kit.Version }) }
}
# What is new, and the signature, as they are read out of a kit list
$long = 'x' * 200
$withNotes = ConvertFrom-KitList (New-TestList '2026.12.12.1' 'Win-Maint.ps1' $hash (',"notes":["first point","  two\nlines  and  spaces ","caf\u00e9 \u2014 dash","' + $long + '","","five","six","seven","eight"],"signature":"QUJD+/8="'))
foreach ($n in @(
        @{ T = 'how many are taken';          Got = [string]@($withNotes.Notes).Count; Want = [string]$UpdateNotesMax }
        @{ T = 'a plain line';                Got = $withNotes.Notes[0]; Want = 'first point' }
        @{ T = 'on one line';                 Got = $withNotes.Notes[1]; Want = 'two lines and spaces' }
        @{ T = 'ASCII only';                  Got = $withNotes.Notes[2]; Want = 'caf dash' }
        @{ T = 'not longer than the limit';   Got = [string]$withNotes.Notes[3].Length; Want = [string]$UpdateNoteLength }
        @{ T = 'a cut line says so';          Got = $withNotes.Notes[3].Substring($UpdateNoteLength - 3); Want = '...' }
        @{ T = 'an empty line is left out';   Got = $withNotes.Notes[4]; Want = 'five' }
        @{ T = 'a signature';                 Got = $withNotes.Signature; Want = 'QUJD+/8=' }
        @{ T = 'a signature that is none';    Got = (ConvertFrom-KitList (New-TestList '2026.12.12.1' 'Win-Maint.ps1' $hash ',"signature":"QUJD and more"')).Signature; Want = '' }
        @{ T = 'no notes, no signature';      Got = ('{0}|{1}' -f @((ConvertFrom-KitList (New-TestList '2026.12.12.1')).Notes).Count, (ConvertFrom-KitList (New-TestList '2026.12.12.1')).Signature); Want = '0|' }
    )) {
    if ($n.Got -cne $n.Want) { $bad++; 'FAIL kit notes {0}: {1} <> {2}' -f $n.T, $n.Got, $n.Want } else { 'ok   kit notes {0,-33} {1}' -f $n.T, $n.Got }
}
$sample = @{ Version = '2026.12.12.1'; Files = @(@{ Name = 'Win-Maint.ps1'; Size = 892395L; Sha256 = $hash.ToLower() }); Notes = @('first point', 'second point') }
$signingText = Get-KitSigningText $sample
$wantText = "Win-Maint kit`nversion 2026.12.12.1`nfile Win-Maint.ps1 892395 " + $hash.ToLower() + "`nnote first point`nnote second point`n"
if ($signingText -cne $wantText) { $bad++; 'FAIL signing text: {0}' -f ($signingText -replace "`n", '\n') } else { 'ok   signing text                        {0} lines' -f ($signingText -split "`n").Count }
# Two throwaway keys: a signature must fit the text and one of the keys it is checked with
$keyA = New-Object Security.Cryptography.RSACryptoServiceProvider(2048)
$keyB = New-Object Security.Cryptography.RSACryptoServiceProvider(2048)
$publicA = $keyA.ToXmlString($false)
$publicB = $keyB.ToXmlString($false)
$signed = [Convert]::ToBase64String($keyA.SignData([Text.Encoding]::UTF8.GetBytes($signingText), [Security.Cryptography.HashAlgorithmName]::SHA256, [Security.Cryptography.RSASignaturePadding]::Pkcs1))
$otherVersion = Get-KitSigningText @{ Version = '2026.12.12.2'; Files = $sample.Files; Notes = $sample.Notes }
$otherHash = Get-KitSigningText @{ Version = $sample.Version; Files = @(@{ Name = 'Win-Maint.ps1'; Size = 892395L; Sha256 = ('b2' * 32) }); Notes = $sample.Notes }
$otherNote = Get-KitSigningText @{ Version = $sample.Version; Files = $sample.Files; Notes = @('first point', 'another point') }
foreach ($s in @(
        @{ T = 'the right key';                Text = $signingText; Sig = $signed; Keys = @($publicA); Want = $true }
        @{ T = 'the second of two keys';       Text = $signingText; Sig = $signed; Keys = @($publicB, $publicA); Want = $true }
        @{ T = 'another key';                  Text = $signingText; Sig = $signed; Keys = @($publicB); Want = $false }
        @{ T = 'another version';              Text = $otherVersion; Sig = $signed; Keys = @($publicA); Want = $false }
        @{ T = 'another hash';                 Text = $otherHash; Sig = $signed; Keys = @($publicA); Want = $false }
        @{ T = 'another note';                 Text = $otherNote; Sig = $signed; Keys = @($publicA); Want = $false }
        @{ T = 'no signature';                 Text = $signingText; Sig = ''; Keys = @($publicA); Want = $false }
        @{ T = 'a signature that is none';     Text = $signingText; Sig = 'QUJD'; Keys = @($publicA); Want = $false }
        @{ T = 'not base64';                   Text = $signingText; Sig = '***'; Keys = @($publicA); Want = $false }
        @{ T = 'no key';                       Text = $signingText; Sig = $signed; Keys = @(); Want = $false }
        @{ T = 'a key that is none';           Text = $signingText; Sig = $signed; Keys = @('<RSAKeyValue>', $publicA); Want = $true }
        @{ T = 'not with the script''s keys';  Text = $signingText; Sig = $signed; Keys = $UpdateKeys; Want = $false }
    )) {
    $got = Test-KitSignature -Text $s.Text -Signature $s.Sig -Keys ([string[]]$s.Keys)
    if ($got -isnot [bool] -or $got -ne $s.Want) { $bad++; 'FAIL signature {0}: {1} <> {2}' -f $s.T, $got, $s.Want } else { 'ok   signature {0,-33} {1}' -f $s.T, $(if ($got) { 'taken' } else { 'refused' }) }
}
$keyA.Dispose()
$keyB.Dispose()
# The keys in the script itself: each one a public RSA key of a size worth having
if (@($UpdateKeys).Count -lt 1) { $bad++; 'FAIL the script holds no signing key' }
foreach ($key in @($UpdateKeys)) {
    $rsa = New-Object Security.Cryptography.RSACryptoServiceProvider
    try {
        $rsa.FromXmlString($key)
        # The private half must not be there: asking for it has to fail
        $private = $true
        try { $null = $rsa.ExportParameters($true) } catch { $private = $false }
        if ($rsa.KeySize -lt 3072 -or $private -or $key -match '<(P|Q|D|DP|DQ|InverseQ)>') { $bad++; 'FAIL signing key in the script: {0} bits, private half there: {1}' -f $rsa.KeySize, $private }
        else { 'ok   signing key in the script           {0} bits, the public half' -f $rsa.KeySize }
    }
    catch { $bad++; 'FAIL signing key in the script: {0}' -f $_.Exception.Message }
    finally { $rsa.Dispose() }
}
foreach ($v in @(
        @{ I = '2026.12.11.1'; P = '2026.12.11.2'; Want = 'Newer' }
        @{ I = '2026.12.11.1'; P = '2026.12.12.1'; Want = 'Newer' }
        @{ I = '2026.12.9.4';  P = '2026.12.11.1'; Want = 'Newer' }
        @{ I = '2026.12.11.1'; P = '2027.1.2.1';   Want = 'Newer' }
        @{ I = '2026.12.11.1'; P = '2026.12.11.1'; Want = 'Same' }
        @{ I = '2026.12.11.10'; P = '2026.12.11.9'; Want = 'Older' }
        @{ I = '2026.12.11.1'; P = '2026.12.05.4'; Want = 'Older' }
        @{ I = '2026.12.11.1'; P = '';             Want = 'Unknown' }
        @{ I = 'dev';          P = '2026.12.11.1'; Want = 'Unknown' }
    )) {
    $got = Compare-KitVersion -Installed $v.I -Published $v.P
    if ($got -ne $v.Want) { $bad++; 'FAIL version {0} against {1}: {2} <> {3}' -f $v.I, $v.P, $got, $v.Want } else { 'ok   version {0,-14} published {1,-14} {2}' -f $v.I, $v.P, $got }
}
foreach ($u in @(
        @{ T = 'nothing given: GitHub';        G = ''; Want = 'https://daviddandrews.github.io/win, https://raw.githubusercontent.com/DavidDAndrews/win/main / ' }
        @{ T = 'one address, with a slash';    G = 'https://kit.example.com/win/'; Want = 'https://kit.example.com/win / ' }
        @{ T = 'two addresses';                G = 'https://a.example.com/k | https://b.example.com/k'; Want = 'https://a.example.com/k, https://b.example.com/k / ' }
        @{ T = 'http on this machine';         G = 'http://localhost:18766/kit'; Want = 'http://localhost:18766/kit / ' }
        @{ T = 'http to another machine';      G = 'http://192.168.1.5/kit'; Want = ' / http://192.168.1.5/kit' }
        @{ T = 'one good, one refused';        G = 'http://kit.example.com|https://kit.example.com'; Want = 'https://kit.example.com / http://kit.example.com' }
        @{ T = 'not an address';               G = 'C:\kit'; Want = ' / C:\kit' }
    )) {
    $list = Get-UpdateSourceList -Given $u.G -BuiltIn $UpdateSources
    $got = '{0} / {1}' -f ($list.Good -join ', '), ($list.Bad -join ', ')
    if ($got -ne $u.Want) { $bad++; 'FAIL update source {0}: {1} <> {2}' -f $u.T, $got, $u.Want } else { 'ok   update source {0,-34} {1}' -f $u.T, $got }
}
$here = '2026.12.11.1'
function New-TestKit([string]$Version, [bool]$Ok = $true, [bool]$Reached = $true, [string[]]$Problems = @(), [string[]]$Notes = @()) {
    @{ Ok = $Ok; Reached = $Reached; Source = 'https://daviddandrews.github.io/win'; Version = $Version; Files = @(); Notes = $Notes; Problems = $Problems }
}
$tellNote = 'A newer version of Win-Maint is published: 2026.12.12.1. This run uses the installed version, 2026.12.11.1.'
foreach ($d in @(
        @{ T = 'the same version';                K = (New-TestKit $here); Ask = $true; Want = 'None'; Says = 'This is the newest published version of Win-Maint (2026.12.11.1).'; Short = 'the newest'; Note = '' }
        @{ T = 'installed is newer';              K = (New-TestKit '2026.12.05.4'); Ask = $true; Want = 'None'; Says = 'newer than the published one (2026.12.05.4)'; Short = 'newer than the published 2026.12.05.4'; Note = '' }
        @{ T = 'newer, a person is there';        K = (New-TestKit '2026.12.12.1'); Ask = $true; Want = 'Ask'; Says = 'A newer version of Win-Maint is published: 2026.12.12.1. Installed here: 2026.12.11.1.'; Not = 'What is new'; Short = 'version 2026.12.12.1 is published'; Note = '' }
        @{ T = 'newer, with what is new';         K = (New-TestKit '2026.12.12.1' $true $true @() @('first point', 'second point')); Ask = $true; Want = 'Ask'; Says = "What is new in 2026.12.12.1:`n  - first point`n  - second point"; Short = 'version 2026.12.12.1 is published'; Note = '' }
        @{ T = 'newer, unattended';               K = (New-TestKit '2026.12.12.1'); Ask = $false; Want = 'Tell'; Says = 'Nobody is asked in an unattended run'; Short = 'version 2026.12.12.1 is published'; Note = $tellNote }
        @{ T = 'newer, unattended: how to';       K = (New-TestKit '2026.12.12.1'); Ask = $false; Want = 'Tell'; Says = 'To update, start Win-Maint at a desktop, or start it with -AutoUpdate, or run:  irm daviddandrews.github.io/win | iex'; Short = 'version 2026.12.12.1 is published'; Note = $tellNote }
        @{ T = 'newer, -NoCountdown at a desktop'; K = (New-TestKit '2026.12.12.1'); Ask = $false; NotAsked = 'NoCountdown'; Want = 'Tell'; Says = 'A run that starts at once (-NoCountdown) asks nobody'; Not = 'unattended'; Short = 'version 2026.12.12.1 is published'; Note = $tellNote }
        @{ T = 'newer, a preview at the console'; K = (New-TestKit '2026.12.12.1'); Ask = $false; Preview = $true; Want = 'Tell'; Says = 'A preview changes nothing'; Short = 'version 2026.12.12.1 is published'; Note = $tellNote }
        @{ T = 'newer, own address, unattended';  K = (New-TestKit '2026.12.12.1'); Ask = $false; Custom = $true; Want = 'Tell'; Says = 'To update, start Win-Maint at a desktop'; Not = 'irm '; Short = 'version 2026.12.12.1 is published'; Note = $tellNote }
        @{ T = 'newer, -AutoUpdate, unattended';  K = (New-TestKit '2026.12.12.1'); Ask = $false; Auto = $true; Want = 'Install'; Says = 'It is installed now, without a question (-AutoUpdate).'; Short = 'version 2026.12.12.1 is published'; Note = '' }
        @{ T = 'newer, -AutoUpdate, a person';    K = (New-TestKit '2026.12.12.1'); Ask = $true; Auto = $true; Want = 'Install'; Says = 'It is installed now, without a question (-AutoUpdate).'; Short = 'version 2026.12.12.1 is published'; Note = '' }
        @{ T = '-AutoUpdate in a preview';        K = (New-TestKit '2026.12.12.1'); Ask = $false; Auto = $true; Preview = $true; Want = 'Tell'; Says = 'A preview changes nothing'; Not = 'It is installed now'; Short = 'version 2026.12.12.1 is published'; Note = $tellNote }
        @{ T = '-AutoUpdate, a preview, a window'; K = (New-TestKit '2026.12.12.1'); Ask = $true; Auto = $true; Preview = $true; Want = 'Ask'; Says = 'A newer version of Win-Maint is published'; Not = 'It is installed now'; Short = 'version 2026.12.12.1 is published'; Note = '' }
        @{ T = 'the skipped version';             K = (New-TestKit '2026.12.12.1'); Ask = $true; Skipped = '2026.12.12.1'; Want = 'Skipped'; Says = 'It was skipped on this machine, so it is not offered again'; Short = 'version 2026.12.12.1 is published and was skipped'; Note = '' }
        @{ T = 'newer than the skipped one';      K = (New-TestKit '2026.12.12.1'); Ask = $true; Skipped = '2026.12.11.5'; Want = 'Ask'; Says = 'A newer version of Win-Maint is published: 2026.12.12.1.'; Not = 'skipped'; Short = 'version 2026.12.12.1 is published'; Note = '' }
        @{ T = 'skipped, but -AutoUpdate';        K = (New-TestKit '2026.12.12.1'); Ask = $false; Auto = $true; Skipped = '2026.12.12.1'; Want = 'Install'; Says = 'It is installed now'; Short = 'version 2026.12.12.1 is published'; Note = '' }
        @{ T = 'a copy under another name';       K = (New-TestKit '2026.12.12.1'); Ask = $true; Renamed = 'Copy of Win-Maint.ps1'; Want = 'Tell'; Says = 'This copy is named Copy of Win-Maint.ps1, not Win-Maint.ps1, so it is not replaced'; Short = 'version 2026.12.12.1 is published'; Note = $tellNote }
        @{ T = 'another name and -AutoUpdate';    K = (New-TestKit '2026.12.12.1'); Ask = $false; Auto = $true; Renamed = 'wm.ps1'; Want = 'Tell'; Says = 'so it is not replaced'; Not = 'It is installed now'; Short = 'version 2026.12.12.1 is published'; Note = $tellNote }
        @{ T = 'another name, the same version';  K = (New-TestKit $here); Ask = $true; Renamed = 'wm.ps1'; Want = 'None'; Says = 'This is the newest published version'; Short = 'the newest'; Note = '' }
        @{ T = 'no connection';                   K = (New-TestKit '' $false $false @('daviddandrews.github.io: The remote name could not be resolved', 'raw.githubusercontent.com: no answer within 6 seconds')); Ask = $true; Want = 'Unreachable'
           Says = 'its repository on GitHub (daviddandrews.github.io/win) cannot be reached from this machine'; Short = 'newest version not checked'
           Note = 'Win-Maint could not check whether it is the newest version: its repository on GitHub (daviddandrews.github.io/win) cannot be reached from this machine. This run uses the installed version, 2026.12.11.1.' }
        @{ T = 'no connection: the reasons';      K = (New-TestKit '' $false $false @('daviddandrews.github.io: The remote name could not be resolved')); Ask = $true; Want = 'Unreachable'; Says = '  daviddandrews.github.io: The remote name could not be resolved'; Short = 'newest version not checked' }
        @{ T = 'no connection: it goes on';       K = (New-TestKit '' $false $false @('x: y')); Ask = $false; Want = 'Unreachable'; Says = 'The run goes on with the installed version, 2026.12.11.1.'; Short = 'newest version not checked' }
        @{ T = 'no connection and -AutoUpdate';   K = (New-TestKit '' $false $false @('x: y')); Ask = $false; Auto = $true; Want = 'Unreachable'; Says = 'The run goes on with the installed version, 2026.12.11.1.'; Short = 'newest version not checked' }
        @{ T = 'an answer that is no kit list';   K = (New-TestKit '' $false $true @('daviddandrews.github.io: the address answered 404 Not Found')); Ask = $true; Want = 'Unreachable'; Says = 'did not give a kit list this script takes'; Not = 'cannot be reached'; Short = 'newest version not checked' }
        @{ T = 'a kit list that is not signed';   K = (New-TestKit '' $false $true @('daviddandrews.github.io: the kit list is not signed')); Ask = $true; Want = 'Unreachable'; Says = '  daviddandrews.github.io: the kit list is not signed'; Short = 'newest version not checked' }
        @{ T = 'own address not reachable';       K = (New-TestKit '' $false $false @('localhost: refused')); Ask = $true; Custom = $true; Want = 'Unreachable'; Says = 'the address given with -UpdateSource cannot be reached from this machine'; Short = 'newest version not checked' }
        @{ T = 'only a refused address';          K = (New-TestKit '' $false $false); Ask = $true; Custom = $true; R = @('http://192.168.1.5/kit'); Want = 'Unreachable'; Says = 'Not asked for the published version: http://192.168.1.5/kit.'; Short = 'newest version not checked'
           Note = 'Win-Maint could not check whether it is the newest version: there is no address to ask. This run uses the installed version, 2026.12.11.1.' }
        @{ T = 'no kit at all';                   K = $null; Ask = $true; Want = 'Unreachable'; Says = 'there is no address to ask'; Short = 'newest version not checked' }
    )) {
    $refused = if ($d.R) { [string[]]$d.R } else { [string[]]@() }
    $decision = Get-UpdateDecision -Installed $here -Kit $d.K -CanAsk $d.Ask -Preview ([bool]$d.Preview) -Custom ([bool]$d.Custom) -Refused $refused -NotAsked ([string]$d.NotAsked) -Renamed ([string]$d.Renamed) -Auto ([bool]$d.Auto) -Skipped ([string]$d.Skipped)
    $said = @(foreach ($line in $decision.Lines) { $line.Text }) -join "`n"
    $yellow = @(foreach ($line in $decision.Lines) { if ($line.Color -eq 'Yellow') { 1 } }).Count
    $problem = ''
    if ($decision.Action -ne $d.Want) { $problem = 'action {0} <> {1}' -f $decision.Action, $d.Want }
    elseif (-not $said.Contains($d.Says)) { $problem = 'does not say "{0}": {1}' -f $d.Says, $said }
    elseif ($d.Not -and $said.Contains($d.Not)) { $problem = 'says "{0}"' -f $d.Not }
    elseif ($decision.Short -ne $d.Short) { $problem = 'short "{0}" <> "{1}"' -f $decision.Short, $d.Short }
    elseif ($d.ContainsKey('Note') -and $decision.Note -ne $d.Note) { $problem = 'note "{0}" <> "{1}"' -f $decision.Note, $d.Note }
    elseif ($d.Want -in 'None', 'Skipped' -and ($yellow -ne 0 -or $decision.Note)) { $problem = 'a version that is not offered must not be a notice' }
    elseif ($d.Want -notin 'None', 'Skipped' -and $yellow -eq 0) { $problem = 'nothing is said in yellow' }
    elseif ($d.Want -in 'Tell', 'Unreachable' -and -not $decision.Note) { $problem = 'no note for the log of the engine' }
    elseif ($said -match '[^\x20-\x7E\n]') { $problem = 'not plain ASCII' }
    if ($problem) { $bad++; 'FAIL update decision {0}: {1}' -f $d.T, $problem } else { 'ok   update decision {0,-34} {1}' -f $d.T, $decision.Action }
}
# What a copy says that was started right after it was installed
foreach ($n in @(
        @{ T = 'updated by the older copy';   From = '2026.12.11.2'; Says = 'Win-Maint was updated from 2026.12.11.2 to 2026.12.11.3 a moment ago, before this run.'; Short = 'updated from 2026.12.11.2'; Yellow = 1 }
        @{ T = 'first installed by the launcher'; From = '0'; Says = 'Win-Maint 2026.12.11.3 was installed a moment ago: the published version.'; Short = 'just installed'; Yellow = 0 }
        @{ T = 'found here by the launcher';  From = '2026.12.11.3'; Says = 'This is the published version of Win-Maint (2026.12.11.3): the launcher checked it a moment ago.'; Short = 'the newest'; Yellow = 0 }
    )) {
    $notice = Get-UpdatedNotice -From $n.From -Installed '2026.12.11.3'
    $said = @(foreach ($line in $notice.Lines) { $line.Text }) -join "`n"
    $yellow = @(foreach ($line in $notice.Lines) { if ($line.Color -eq 'Yellow') { 1 } }).Count
    $problem = ''
    if ($said -cne $n.Says) { $problem = 'says "{0}"' -f $said }
    elseif ($notice.Short -ne $n.Short) { $problem = 'short "{0}"' -f $notice.Short }
    elseif ($yellow -ne $n.Yellow) { $problem = '{0} yellow line(s)' -f $yellow }
    elseif ([bool]$notice.Note -ne [bool]$n.Yellow) { $problem = 'a note only where a version was replaced' }
    elseif ($notice.Restart -or $notice.Action -ne 'Updated') { $problem = 'not the state of a copy that just runs' }
    if ($problem) { $bad++; 'FAIL updated notice {0}: {1}' -f $n.T, $problem } else { 'ok   updated notice {0,-35} {1}' -f $n.T, $notice.Short }
}
# A new script must parse before it takes the place of the old one
foreach ($p in @(
        @{ T = 'a script';               Text = "param([switch]`$A)`r`nfunction Get-It { 'x' }`r`nGet-It"; Want = '' }
        @{ T = 'an empty file';          Text = ''; Want = '' }
        @{ T = 'a block left open';      Text = "function Get-It {`r`n 'x'"; Want = 'line 1: ' }
        @{ T = 'a string left open';     Text = "`$a = 1`r`n`$b = 'two"; Want = 'line 2: ' }
        @{ T = 'JSON in its place';      Text = '{"message":"Not Found"}'; Want = 'line 1: ' }
    )) {
    $got = Test-ScriptText $p.Text
    $fits = if ($p.Want) { $got.StartsWith($p.Want) } else { $got -eq '' }
    if (-not $fits) { $bad++; 'FAIL script text {0}: {1}' -f $p.T, $got } else { 'ok   script text {0,-38} {1}' -f $p.T, $(if ($got) { 'refused' } else { 'parses' }) }
}
# The command line the script starts itself again with: as administrator, and after an update
$script = 'C:\Win-Maint\Win-Maint.ps1'
$head = '-NoProfile -ExecutionPolicy Bypass -File "C:\Win-Maint\Win-Maint.ps1"'
$bound = @{ WhatIf = [switch]$true; NoRestart = [switch]$true; Silent = [switch]$false; WorkFolder = 'C:\Win Maint\work'; ProfileAge = 45; IsoShareUrl = ''; NoUpdateCheck = [switch]$true; AiModel = 'a "quoted" name' }
foreach ($r in @(
        @{ T = 'no parameters';          A = @{ Bound = @{} }; Want = $head }
        @{ T = 'none at all';            A = @{ Bound = $null }; Want = $head }
        @{ T = 'switches and values';    A = @{ Bound = $bound }
           Want = $head + ' -AiModel "a \"quoted\" name" -IsoShareUrl "" -NoRestart -NoUpdateCheck -ProfileAge "45" -WhatIf -WorkFolder "C:\Win Maint\work"' }
        @{ T = 'for a new version';      A = @{ Bound = $bound; Skip = @('NoUpdateCheck', 'UpdatedFrom'); After = @('-UpdatedFrom', '"2026.12.11.2"') }
           Want = $head + ' -AiModel "a \"quoted\" name" -IsoShareUrl "" -NoRestart -ProfileAge "45" -WhatIf -WorkFolder "C:\Win Maint\work" -UpdatedFrom "2026.12.11.2"' }
        @{ T = 'a window that stays open'; A = @{ Bound = @{ SetAiKey = [switch]$true }; Before = @('-NoExit') }; Want = '-NoExit ' + $head + ' -SetAiKey' }
        @{ T = 'relative paths';         A = @{ Bound = @{ IsoPath = 'images\W11.iso'; WorkFolder = '.\work' }; Location = 'D:\Tools' }; Want = $head + ' -IsoPath "D:\Tools\images\W11.iso" -WorkFolder "D:\Tools\work"' }
        @{ T = 'relative, a drive''s root'; A = @{ Bound = @{ IsoPath = 'W11.iso'; WorkFolder = '..\work' }; Location = 'D:\' }; Want = $head + ' -IsoPath "D:\W11.iso" -WorkFolder "D:\..\work"' }
        @{ T = 'paths that are whole';   A = @{ Bound = @{ IsoPath = '\\server\share\W11.iso'; WorkFolder = 'E:\work' }; Location = 'D:\Tools' }; Want = $head + ' -IsoPath "\\server\share\W11.iso" -WorkFolder "E:\work"' }
        @{ T = 'a path from the root';   A = @{ Bound = @{ WorkFolder = '\work' }; Location = 'D:\Tools' }; Want = $head + ' -WorkFolder "\work"' }
        @{ T = 'no folder known';        A = @{ Bound = @{ WorkFolder = 'work' } }; Want = $head + ' -WorkFolder "work"' }
        @{ T = 'other values stay';      A = @{ Bound = @{ AiModel = 'models\one'; UpdateSource = 'kit' }; Location = 'D:\Tools' }; Want = $head + ' -AiModel "models\one" -UpdateSource "kit"' }
        @{ T = 'a path that ends in \';  A = @{ Bound = @{ WorkFolder = 'C:\Work Folder\' } }; Want = $head + ' -WorkFolder "C:\Work Folder\\"' }
        @{ T = '-Confirm:$false';        A = @{ Bound = @{ Confirm = [switch]$false; NoRestart = [switch]$true } }; Want = $head + ' -NoRestart -NoGui' }
        @{ T = '-Confirm:$false, -NoGui'; A = @{ Bound = @{ Confirm = [switch]$false; NoGui = [switch]$true } }; Want = $head + ' -NoGui' }
        @{ T = '-Confirm';               A = @{ Bound = @{ Confirm = [switch]$true } }; Want = $head + ' -Confirm' }
        @{ T = '-WhatIf:$false';         A = @{ Bound = @{ WhatIf = [switch]$false } }; Want = $head }
    )) {
    $arguments = $r.A
    $got = Get-RelaunchArgument -Path $script @arguments
    if ($got -cne $r.Want) { $bad++; 'FAIL relaunch {0}: {1} <> {2}' -f $r.T, $got, $r.Want } else { 'ok   relaunch {0,-34} {1}' -f $r.T, $got }
}

# Who can change what is in a folder besides those who may (see "Folder protection")
$modify = 0x1301BF
$read = 0x1200A9
$full = 0x1F01FF
$user = 'S-1-5-21-1111-2222-3333-1001'
foreach ($w in @(
        @{ T = 'a folder in the root of C:';     R = @(@{ Sid = 'S-1-5-32-544'; Rights = $full; Allow = $true }, @{ Sid = 'S-1-5-18'; Rights = $full; Allow = $true }, @{ Sid = 'S-1-5-32-545'; Rights = $read; Allow = $true }, @{ Sid = 'S-1-5-11'; Rights = $modify; Allow = $true }); O = 'S-1-5-32-544'; Want = 'S-1-5-11' }
        @{ T = 'a protected folder';             R = @(@{ Sid = 'S-1-5-32-544'; Rights = $full; Allow = $true }, @{ Sid = 'S-1-5-18'; Rights = $full; Allow = $true }, @{ Sid = 'S-1-5-32-545'; Rights = $read; Allow = $true }); O = 'S-1-5-32-544'; Want = '' }
        @{ T = 'users may add files';            R = @(@{ Sid = 'S-1-5-32-545'; Rights = 0x4; Allow = $true }, @{ Sid = 'S-1-5-32-545'; Rights = 0x2; Allow = $true }); O = 'S-1-5-18'; Want = 'S-1-5-32-545' }
        @{ T = 'a rule that denies';             R = @(@{ Sid = 'S-1-1-0'; Rights = $modify; Allow = $false }); O = 'S-1-5-18'; Want = '' }
        @{ T = 'everyone, all rights';           R = @(@{ Sid = 'S-1-1-0'; Rights = 0x10000000; Allow = $true }); O = 'S-1-5-18'; Want = 'S-1-1-0' }
        @{ T = 'everyone, generic read';         R = @(@{ Sid = 'S-1-1-0'; Rights = -2147483648; Allow = $true }); O = 'S-1-5-18'; Want = '' }
        @{ T = 'may change the permissions';     R = @(@{ Sid = $user; Rights = ($read -bor 0x40000); Allow = $true }); O = 'S-1-5-18'; Want = $user }
        @{ T = 'an owner who is a user';         R = @(@{ Sid = 'S-1-5-32-544'; Rights = $full; Allow = $true }); O = $user; Want = $user }
        @{ T = 'the same one twice';             R = @(@{ Sid = $user; Rights = $modify; Allow = $true }, @{ Sid = $user; Rights = $full; Allow = $true }); O = $user; Want = $user }
        @{ T = 'the creator owner entry';        R = @(@{ Sid = 'S-1-3-0'; Rights = 0x10000000; Allow = $true }); O = 'S-1-5-32-544'; Want = '' }
        @{ T = 'the installer service';          R = @(@{ Sid = 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464'; Rights = $full; Allow = $true }); O = 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464'; Want = '' }
        @{ T = 'the built-in Administrator';     R = @(@{ Sid = 'S-1-5-21-1111-2222-3333-500'; Rights = $full; Allow = $true }); O = 'S-1-5-21-1111-2222-3333-500'; Want = '' }
        @{ T = 'a domain''s administrators';     R = @(@{ Sid = 'S-1-5-21-1111-2222-3333-512'; Rights = $full; Allow = $true }, @{ Sid = 'S-1-5-21-1111-2222-3333-519'; Rights = $full; Allow = $true }); O = 'S-1-5-32-544'; Want = '' }
        @{ T = 'a domain''s users';              R = @(@{ Sid = 'S-1-5-21-1111-2222-3333-513'; Rights = $modify; Allow = $true }); O = 'S-1-5-32-544'; Want = 'S-1-5-21-1111-2222-3333-513' }
        @{ T = 'the one who runs it';            R = @(@{ Sid = $user; Rights = $full; Allow = $true }); O = $user; Extra = $user; Want = '' }
        @{ T = 'no rules at all';                R = @(); O = ''; Want = '' }
    )) {
    $trusted = @($FolderTrustedSids)
    if ($w.Extra) { $trusted += $w.Extra }
    $got = @(Get-AccessWriter -Rules $w.R -Owner $w.O -Trusted $trusted) -join ', '
    if ($got -ne $w.Want) { $bad++; 'FAIL folder access {0}: {1} <> {2}' -f $w.T, $got, $w.Want } else { 'ok   folder access {0,-34} {1}' -f $w.T, $(if ($got) { $got } else { 'nobody else' }) }
}
foreach ($f in @(
        @{ T = 'its own folder';               Folder = 'C:\Win-Maint'; Want = 'Protect' }
        @{ T = 'its own folder, written otherwise'; Folder = 'c:\win-maint\'; Want = 'Protect' }
        @{ T = 'its own folder in a preview';  Folder = 'C:\Win-Maint'; Preview = $true; Want = 'Preview' }
        @{ T = 'another folder';               Folder = 'D:\Tools\Win-Maint'; Want = 'Tell' }
        @{ T = 'another folder in a preview';  Folder = 'D:\Tools'; Preview = $true; Want = 'Tell' }
        @{ T = 'a folder this run made';       Folder = 'D:\Tools\work'; New = $true; Want = 'Protect' }
        @{ T = 'made in a preview';            Folder = 'D:\Tools\work'; New = $true; Preview = $true; Want = 'Protect' }
        @{ T = 'a folder under its own';       Folder = 'C:\Win-Maint\work'; Want = 'Tell' }
    )) {
    $got = Get-FolderProtectionPlan -Folder $f.Folder -Default 'C:\Win-Maint' -IsNew ([bool]$f.New) -Preview ([bool]$f.Preview)
    if ($got -ne $f.Want) { $bad++; 'FAIL folder plan {0}: {1} <> {2}' -f $f.T, $got, $f.Want } else { 'ok   folder plan {0,-36} {1}' -f $f.T, $got }
}

# Windows Update: what is shown while an update is downloaded or installed
function Test-Update([string]$What, [string]$Want, [string]$Got) {
    if ($Got -ne $Want) { $script:bad++; 'FAIL update progress {0}: [{1}] <> [{2}]' -f $What, $Got, $Want } else { 'ok   update progress {0}' -f $What }
}
$long = '2026-12 Cumulative Update for Windows 11 Version 26H2 for arm64-based Systems (KB5143584)'
$view = Get-UpdateProgressText -Kind Download -Index 1 -Count 5 -Title $long -Percent 37.4 -Done (120MB) -Total (320MB) -Elapsed 75
Test-Update 'a download: which update' 'Windows Update: downloading update 2 of 5' $view.Activity
Test-Update 'a download: its own share and bytes' ($long + ' - 37% (120.0 MB of 320.0 MB)') $view.Status
Test-Update 'a download: the bar is the update''s own' '37.4' ([string]$view.Percent)
Test-Update 'a download: the line for the log' '37% (120.0 MB of 320.0 MB) after 1 min' $view.Line
$view = Get-UpdateProgressText -Kind Install -Index 0 -Count 1 -Title 'Update A' -Percent 20 -Elapsed 600 -Quiet 240 -Working 'Yes'
Test-Update 'an installation that stands still while Windows works' 'Update A - 20%, no change for 4 min: Windows is still working on it' $view.Status
Test-Update 'the same in the log' '20% after 10 min, no change for 4 min: Windows is still working on it' $view.Line
Test-Update 'an installation with no sign of work' 'Update A - 20%, no change for 4 min and no sign of work' (Get-UpdateProgressText -Kind Install -Index 0 -Count 1 -Title 'Update A' -Percent 20 -Elapsed 600 -Quiet 240 -Working 'No').Status
# At 100% an installation is handed to Windows' servicing, which gives no percentage. A log
# that said "100%" every two minutes read as if something were wrong (the owner, 2026-12-23)
$gap = ' (Windows gives no percentage for this part)'
Test-Update 'an installation at 100% is finishing: no percentage, a busy bar' ('Update A - finishing for 10 min: Windows is still working on it|14 min so far, finishing for 10 min: Windows is still working on it' + $gap + '|-1') ((Get-UpdateProgressText -Kind Install -Index 4 -Count 5 -Title 'Update A' -Percent 100 -Elapsed 840 -Quiet 600 -Working 'Yes') | ForEach-Object { $_.Status + '|' + $_.Line + '|' + $_.Percent })
Test-Update 'finishing with no sign of work' ('14 min so far, finishing for 10 min and no sign of work' + $gap) (Get-UpdateProgressText -Kind Install -Index 0 -Count 1 -Title 'Update A' -Percent 100 -Elapsed 840 -Quiet 600 -Working 'No').Line
Test-Update 'finishing since a moment ago' ('2 min so far, finishing' + $gap) (Get-UpdateProgressText -Kind Install -Index 0 -Count 1 -Title 'Update A' -Percent 100 -Elapsed 120 -Quiet 20 -Working 'Yes').Line
Test-Update 'a download at 100% keeps its percentage' 'Update A - 100% (10.0 MB of 10.0 MB), no change for 2 min|100' ((Get-UpdateProgressText -Kind Download -Index 0 -Count 1 -Title 'Update A' -Percent 100 -Done (10MB) -Total (10MB) -Quiet 120) | ForEach-Object { $_.Status + '|' + $_.Percent })
Test-Update 'standing still, not yet known whether at work' 'Update A - 20%, no change for 2 min' (Get-UpdateProgressText -Kind Install -Index 0 -Count 1 -Title 'Update A' -Percent 20 -Quiet 120).Status
Test-Update 'a short pause is not worth a word' 'Update A - 20%' (Get-UpdateProgressText -Kind Install -Index 0 -Count 1 -Title 'Update A' -Percent 20 -Quiet 30 -Working 'No').Status
Test-Update 'an installation shows no bytes' 'Windows Update: installing update 3 of 3|Update A - 60%' ((Get-UpdateProgressText -Kind Install -Index 2 -Count 3 -Title 'Update A' -Percent 60 -Done 5 -Total 10) | ForEach-Object { $_.Activity + '|' + $_.Status })
Test-Update 'a share above 100 or below 0' '100|0' ((Get-UpdateProgressText -Kind Download -Index 0 -Count 1 -Title 'x' -Percent 140).Percent, (Get-UpdateProgressText -Kind Install -Index 0 -Count 1 -Title 'x' -Percent -5).Percent -join '|')
Test-Update 'a download whose size is not known yet' 'x - 0%' (Get-UpdateProgressText -Kind Download -Index 0 -Count 1 -Title 'x' -Percent 0 -Done 0 -Total 0).Status
Test-Update 'a very long title is cut' '90' ([string](((Get-UpdateProgressText -Kind Install -Index 0 -Count 1 -Title ('T' * 200) -Percent 1).Status -replace ' - 1%$', '').Length))
# The size of an update is what its download really was (the owner, 2026-12-23: "Can you just
# show actual sizes for all?"). Windows names it only once the download runs; before that it
# names the most it can be (MaxDownloadSize), which is never shown: 21.83 GB for a cumulative
# update of which 904.9 MB were fetched, 247.7 MB for a .NET one of 123.8 MB.
Test-Update 'size: what the download really was' '904.9 MB' (Get-UpdateSizeText -Fetched (904.9MB))
Test-Update 'size: here before the run, so nobody says' 'already downloaded' (Get-UpdateSizeText -Here $true)
Test-Update 'size: through before it could be looked at' 'not given' (Get-UpdateSizeText)
$row = ConvertTo-UpdateRow ([pscustomobject]@{ KBArticleIDs = @('5143584'); Title = 'Cumulative'; MaxDownloadSize = 25.97GB; IsDownloaded = $false })
Test-Update 'size: a row of the list, before and after its download' 'KB5143584|Cumulative|not given|904.9 MB' ('{0}|{1}|{2}|{3}' -f $row.KB, $row.Title, $row.Size, $(& { $row.Fetched = 904.9MB; $row.Size }))
Test-Update 'work between two looks' 'True|False' ((Test-UpdateBusy -Before 10 -After 10.6), (Test-UpdateBusy -Before 10 -After 10.2) -join '|')

# Which programs count as working on an update: those named, the hosts of the update
# services and whatever those started; never this run itself
$t0 = [datetime]'2026-12-12 02:00:00'
function New-TestProcess([int]$Id, [int]$Parent, [string]$Name, [double]$Seconds, [int]$Minute) { [pscustomobject]@{ Id = $Id; Parent = $Parent; Name = $Name; Seconds = $Seconds; Started = $t0.AddMinutes($Minute) } }
$running = @(
    (New-TestProcess 4 0 'System' 900 -600), (New-TestProcess 700 4 'services' 5 -590),
    (New-TestProcess 1000 700 'svchost' 10 -580),        # the host of Windows Update
    (New-TestProcess 1100 1000 'MRT' 40 1),              # an installer it started, under a name of its own
    (New-TestProcess 1110 1100 'helper' 3 2),            # and what that started
    (New-TestProcess 2000 700 'svchost' 7 -570),         # another service's host
    (New-TestProcess 2100 2000 'backup' 500 -100),       # somebody else's work
    (New-TestProcess 3000 700 'TiWorker' 20 1),          # a worker known by name
    (New-TestProcess 5000 1000 'powershell' 60 0),       # this run, started from the same host
    (New-TestProcess 5100 5000 'powershell' 30 0),       # its engine: this process
    (New-TestProcess 5200 5100 'cmd' 9 1),               # something this process started
    (New-TestProcess 1200 1000 'old' 77 -900)            # older than the host: its number was used again
)
Test-Update 'workers: what the host started and the known names, without this run and what started it' '63' ([string](Get-UpdateWorkerTime -Process $running -HostId 1000 -Name 'TiWorker', 'msiexec' -Self 5100))
Test-Update 'workers: with no process of its own to leave out, everything under the host counts' '172' ([string](Get-UpdateWorkerTime -Process $running -HostId 1000 -Name 'TiWorker' -Self 0))
Test-Update 'workers: nothing listed, nothing counted' '0' ([string](Get-UpdateWorkerTime -Process @() -HostId 1000 -Name 'TiWorker' -Self 5100))
Test-Update 'workers: a host that is not running' '20' ([string](Get-UpdateWorkerTime -Process $running -HostId 4321 -Name 'TiWorker' -Self 5100))

# The loop that watches a download, with a stand-in for what Windows Update hands back
$script:shown = New-Object System.Collections.Generic.List[string]
$script:said = New-Object System.Collections.Generic.List[string]
function Test-LiveConsole { return $false }
function Write-ProgressLine { param([double]$Percent, [string]$Status, [switch]$Clear) }
function Set-UiProgress { param([string]$Activity, [string]$Status = '', [double]$Percent = -1, [switch]$Done) $script:shown.Add(('{0}|{1}|{2}' -f $Activity, $Status, $Percent)) }
function Write-Info { param([string]$Message, [string]$ForegroundColor = 'Gray') $script:said.Add($Message) }
function Get-UpdateActivity { return 0.0 }
$script:jobSteps = @(
    @{ I = 0; P = 0; D = 0; T = 100MB }, @{ I = 0; P = 50; D = 50MB; T = 100MB }, @{ I = 1; P = 10; D = 20MB; T = 200MB }, @{ I = 1; P = 100; D = 200MB; T = 200MB }
)
function New-TestJob {
    $job = [pscustomobject]@{ Step = 0 }
    Add-Member -InputObject $job -MemberType ScriptProperty -Name IsCompleted -Value { $this.Step -ge $script:jobSteps.Count }
    Add-Member -InputObject $job -MemberType ScriptMethod -Name GetProgress -Value {
        $s = $script:jobSteps[$this.Step]
        $this.Step++
        [pscustomobject]@{ CurrentUpdateIndex = $s.I; CurrentUpdatePercentComplete = $s.P; CurrentUpdateBytesDownloaded = $s.D; CurrentUpdateBytesToDownload = $s.T }
    }
    return $job
}
$rows = @([pscustomobject]@{ Title = 'First update'; Fetched = 0.0 }, [pscustomobject]@{ Title = 'Second update'; Fetched = 0.0 })
Wait-UpdateJob -Job (New-TestJob) -Kind Download -Row $rows
Test-Update 'the loop: each update keeps the size its download really had' '100.0 MB|200.0 MB' ((Format-Size $rows[0].Fetched), (Format-Size $rows[1].Fetched) -join '|')
Test-Update 'the loop: a line when each update begins' 'Downloading 1 of 2: First update;Downloading 2 of 2: Second update' ($script:said -join ';')
Test-Update 'the loop: the bar follows the update it is at' 'Windows Update: downloading update 1 of 2|First update - 0% (0 KB of 100.0 MB)|0;Windows Update: downloading update 1 of 2|First update - 50% (50.0 MB of 100.0 MB)|50;Windows Update: downloading update 2 of 2|Second update - 10% (20.0 MB of 200.0 MB)|10;Windows Update: downloading update 2 of 2|Second update - 100% (200.0 MB of 200.0 MB)|100' ($script:shown -join ';')
# Updates that are through between two looks, and after the last one, still get their line
$script:said.Clear(); $script:shown.Clear()
$script:jobSteps = @(@{ I = 1; P = 30; D = 3MB; T = 10MB }, @{ I = 3; P = 60; D = 6MB; T = 10MB })
Wait-UpdateJob -Job (New-TestJob) -Kind Download -Row @(1..6 | ForEach-Object { [pscustomobject]@{ Title = ('Update {0}' -f $_); Fetched = 0.0 } })
Test-Update 'the loop: every update has its line, seen or not' 'Downloading 1 of 6: Update 1;Downloading 2 of 6: Update 2;Downloading 3 of 6: Update 3;Downloading 4 of 6: Update 4;Downloading 5 of 6: Update 5;Downloading 6 of 6: Update 6' ($script:said -join ';')
Test-Update 'the loop: the bar shows the one it is at' 'Windows Update: downloading update 2 of 6|Update 2 - 30% (3.0 MB of 10.0 MB)|30;Windows Update: downloading update 4 of 6|Update 4 - 60% (6.0 MB of 10.0 MB)|60' ($script:shown -join ';')
$script:jobSteps = @(
    @{ I = 0; P = 0; D = 0; T = 100MB }, @{ I = 0; P = 50; D = 50MB; T = 100MB }, @{ I = 1; P = 10; D = 20MB; T = 200MB }, @{ I = 1; P = 100; D = 200MB; T = 200MB }
)
$script:said.Clear(); $script:shown.Clear()
$UpdateBeatSeconds = 0
Wait-UpdateJob -Job (New-TestJob) -Kind Install -Row $rows
Test-Update 'the loop: an installation, with a line for the log now and then' 'Installing 1 of 2: First update|  0% after 1 s|  50% after 1 s|Installing 2 of 2: Second update|  10% after 1 s|  1 s so far, finishing (Windows gives no percentage for this part)' ((@($script:said) -replace '\b\d+ s\b', '1 s') -join '|')

# The recycle bins. On a volume with permissions every account has a bin of its own: a
# folder named after the account's SID in the volume's bin folder. A volume without
# permissions (FAT, exFAT) keeps one bin for everybody, in the bin folder itself. What is
# emptied is what Windows put there: $I... (the note about a deleted item) and $R... (the
# item, a file or a folder). The accounts' folders, desktop.ini and whatever else is
# there are left. Up to 2026.12.15.2 only the bin of the account a run belongs to was
# emptied, so a run as SYSTEM left everybody's.
function Test-Bin([string]$What, [string]$Want, [string]$Got) {
    if ($Got -ne $Want) { $script:bad++; 'FAIL recycle bins {0}: [{1}] <> [{2}]' -f $What, $Got, $Want } else { 'ok   recycle bins {0}' -f $What }
}
# Windows' own way to empty a bin (Clear-RecycleBin) is not used. It empties the bin of
# the account that asks and nobody else's, and for an item it cannot delete it puts up a
# dialog and waits for an answer, behind the window of a run: on 2026-12-17 a run stood at
# "Recycle bins" for ten minutes over "Folder Access Denied".
$shellCalls = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Clear-RecycleBin' }, $true))
Test-Bin 'are not emptied through Windows'' own command, which can stop to ask' '0' ([string]$shellCalls.Count)
$binMissing = @('Test-RecycleBinAccount', 'Get-RecycleBinPlan', 'Get-RecycleBinResult' | Where-Object { -not (Get-Command -Name $_ -CommandType Function -ErrorAction SilentlyContinue) })
foreach ($name in $binMissing) { $bad++; 'FAIL recycle bins: the script has no function {0}' -f $name }
if (-not $binMissing) {
    $ada = 'S-1-5-21-1004336348-1177238915-682003330-1001'
    $ben = 'S-1-5-21-1004336348-1177238915-682003330-1002'
    function Get-TestBinEntry([string]$Bin, [string]$Name, [double]$Bytes = 0, [switch]$Folder, [switch]$Partial) {
        [pscustomobject]@{ Bin = $Bin; Name = $Name; Bytes = $Bytes; Folder = [bool]$Folder; Partial = [bool]$Partial }
    }
    # A plan in one line: the figures, the words for them, and what is removed (an
    # account's entries with the last four digits of its SID)
    function Get-TestBinPlan([object[]]$Entry) {
        $plan = Get-RecycleBinPlan -Entry $Entry
        $names = @($plan.Entries | ForEach-Object { $(if ($_.Bin) { $_.Bin.Substring($_.Bin.Length - 4) + '\' } else { '' }) + $_.Name }) -join ' '
        '{0} item(s), {1} account(s), {2} byte(s), [{3}]: {4}' -f $plan.Items, $plan.Accounts, $plan.Bytes, $plan.What, $names
    }
    Test-Bin 'an account''s bin is a folder named after its SID' 'True|True|True|False|False|False|False|False' ((@($ada, 'S-1-5-18', 's-1-5-18', 'S-1-5', 'Stuff', '$RAB12CD', '', ($ada + ' ')) | ForEach-Object { [string](Test-RecycleBinAccount -Name $_) }) -join '|')

    $folders = @((Get-TestBinEntry '' $ada -Folder), (Get-TestBinEntry '' $ben -Folder), (Get-TestBinEntry $ada 'desktop.ini' 129), (Get-TestBinEntry $ben 'desktop.ini' 129))
    $file = @((Get-TestBinEntry $ada '$IAB12CD.txt' 98), (Get-TestBinEntry $ada '$RAB12CD.txt' 2048))
    $tree = @((Get-TestBinEntry $ben '$I7XK2QP' 120), (Get-TestBinEntry $ben '$R7XK2QP' (5MB) -Folder))
    Test-Bin 'nothing there at all' '0 item(s), 0 account(s), 0 byte(s), []: ' (Get-TestBinPlan @())
    Test-Bin 'only the accounts'' folders and their desktop.ini: nothing to empty' '0 item(s), 0 account(s), 0 byte(s), []: ' (Get-TestBinPlan $folders)
    Test-Bin 'a deleted file: the item and the note about it are one item' '1 item(s), 1 account(s), 2146 byte(s), [1 item(s) of 1 account(s), 2 KB]: 1001\$IAB12CD.txt 1001\$RAB12CD.txt' (Get-TestBinPlan ($folders + $file))
    Test-Bin 'every account''s bin, not one; a deleted folder counts with what is in it' ('2 item(s), 2 account(s), {0} byte(s), [2 item(s) of 2 account(s), 5.0 MB]: 1001\$IAB12CD.txt 1001\$RAB12CD.txt 1002\$I7XK2QP 1002\$R7XK2QP' -f (2146 + 120 + 5MB)) (Get-TestBinPlan ($folders + $file + $tree))
    $loose = @((Get-TestBinEntry $ada '$IQQQQQQ.docx' 100), (Get-TestBinEntry $ada '$RZZZZZZ.docx' 900))
    Test-Bin 'a note without its item and an item without its note are two items' '2 item(s), 1 account(s), 1000 byte(s), [2 item(s) of 1 account(s), 1 KB]: 1001\$IQQQQQQ.docx 1001\$RZZZZZZ.docx' (Get-TestBinPlan ($folders + $loose))
    $same = @((Get-TestBinEntry $ada '$RAB12CD.txt' 10), (Get-TestBinEntry $ben '$RAB12CD.txt' 20))
    Test-Bin 'the same name in two accounts'' bins is two items' '2 item(s), 2 account(s), 30 byte(s), [2 item(s) of 2 account(s), 0 KB]: 1001\$RAB12CD.txt 1002\$RAB12CD.txt' (Get-TestBinPlan $same)
    $foreign = @(
        (Get-TestBinEntry $ada 'notes.txt' 500), (Get-TestBinEntry $ada '$Rshort.txt' 500), (Get-TestBinEntry $ada '$XAB12CD.txt' 500),
        (Get-TestBinEntry '' 'Stuff' -Folder), (Get-TestBinEntry 'Stuff' '$RAB12CD.txt' 500), (Get-TestBinEntry '' 'desktop.ini' 129)
    )
    Test-Bin 'what Windows did not put there is left' '1 item(s), 1 account(s), 2146 byte(s), [1 item(s) of 1 account(s), 2 KB]: 1001\$IAB12CD.txt 1001\$RAB12CD.txt' (Get-TestBinPlan ($folders + $foreign + $file))
    $flat = @((Get-TestBinEntry '' 'desktop.ini' 129), (Get-TestBinEntry '' '$IAB12CD.txt' 98), (Get-TestBinEntry '' '$RAB12CD.txt' 4000), (Get-TestBinEntry '' '$R7XK2QP' 8192 -Folder))
    Test-Bin 'a volume without permissions keeps one bin for everybody' '2 item(s), 0 account(s), 12290 byte(s), [2 item(s), 12 KB]: $IAB12CD.txt $RAB12CD.txt $R7XK2QP' (Get-TestBinPlan $flat)
    # An item and the note about it are deleted as a pair, the item first: when the item
    # cannot go, its note stays, and the owner still sees the item in the Recycle Bin
    function Get-TestBinPair([object[]]$Entry) {
        @((Get-RecycleBinPlan -Entry $Entry).Pairs | ForEach-Object { '{0}+{1}' -f $(if ($_.Item) { $_.Item.Name } else { '-' }), $(if ($_.Note) { $_.Note.Name } else { '-' }) }) -join ' '
    }
    Test-Bin 'an item and its note are a pair, whichever is listed first' '$RAB12CD.txt+$IAB12CD.txt $R7XK2QP+$I7XK2QP' (Get-TestBinPair ($folders + $file + $tree))
    Test-Bin 'a note without its item and an item without its note are pairs of one' '-+$IQQQQQQ.docx $RZZZZZZ.docx+-' (Get-TestBinPair $loose)
    Test-Bin 'the same name in two accounts'' bins is two pairs' '$RAB12CD.txt+- $RAB12CD.txt+-' (Get-TestBinPair $same)
    Test-Bin 'nothing there, no pairs' '' (Get-TestBinPair $folders)
    Test-Bin 'a folder that was not measured to its end gives a least size' '1 item(s) of 1 account(s), at least 5.0 MB' ([string](Get-RecycleBinPlan -Entry @((Get-TestBinEntry $ben '$R7XK2QP' (5MB) -Folder -Partial))).What)

    # What is said afterwards: what went, and what could not be deleted
    $found = Get-RecycleBinPlan -Entry @((Get-TestBinEntry $ada '$RAAAAAA.iso' (2MB)), (Get-TestBinEntry $ben '$RBBBBBB' (6MB) -Folder))
    $none = Get-RecycleBinPlan -Entry @()
    $said = Get-RecycleBinResult -Folder 'C:\$Recycle.Bin' -Found $found -Left $none
    Test-Bin 'emptied: one line says what went' 'C:\$Recycle.Bin: 2 item(s) of 2 account(s), 8.0 MB|' ($said.Line + '|' + $said.Kept)
    $said = Get-RecycleBinResult -Folder 'C:\$Recycle.Bin' -Found $found -Left (Get-RecycleBinPlan -Entry @((Get-TestBinEntry $ada '$RAAAAAA.iso' (2MB))))
    Test-Bin 'something stayed: the figures are what really went, and a line names the rest' 'C:\$Recycle.Bin: 1 of 2 item(s) of 2 account(s), 6.0 MB of 8.0 MB|Not deleted from C:\$Recycle.Bin: 1 item(s), 2.0 MB (in use, or protected).' ($said.Line + '|' + $said.Kept)
    $said = Get-RecycleBinResult -Folder 'C:\$Recycle.Bin' -Found $found -Left (Get-RecycleBinPlan -Entry @((Get-TestBinEntry $ben '$RBBBBBB' (1MB) -Folder -Partial)))
    Test-Bin 'what stayed could not be measured to its end (a folder the account may not open): a least size' 'Not deleted from C:\$Recycle.Bin: 1 item(s), at least 1.0 MB (in use, or protected).' $said.Kept
    $said = Get-RecycleBinResult -Folder 'C:\$Recycle.Bin' -Found $found -Left $found
    Test-Bin 'nothing could be deleted' 'C:\$Recycle.Bin: 0 of 2 item(s) of 2 account(s), 0 KB of 8.0 MB|Not deleted from C:\$Recycle.Bin: 2 item(s), 8.0 MB (in use, or protected).' ($said.Line + '|' + $said.Kept)
    $said = Get-RecycleBinResult -Folder 'E:\$RECYCLE.BIN' -Found (Get-RecycleBinPlan -Entry $flat) -Left $none
    Test-Bin 'the one bin of a volume without permissions names no accounts' 'E:\$RECYCLE.BIN: 2 item(s), 12 KB|' ($said.Line + '|' + $said.Kept)
    $said = Get-RecycleBinResult -Folder 'C:\$Recycle.Bin' -Found $none -Left $none
    Test-Bin 'nothing was there: nothing is said' '|' ($said.Line + '|' + $said.Kept)
}

# Disk Cleanup runs the handlers that are marked for Win-Maint's slot in the registry. The
# script marks the ones on its list, and takes the mark off every other handler a machine
# has: a version before 2026.12.05 had 'Recycle Bin' on the list, and the mark it left kept
# that handler running. It is Windows' own emptying, which for an item it cannot delete
# puts up a dialog and waits: on 2026-12-17 Disk Cleanup did nothing for 8 minutes over it.
if (-not (Get-Command -Name Get-CleanMgrHandlerPlan -CommandType Function -ErrorAction SilentlyContinue)) { $bad++; 'FAIL disk cleanup: the script has no function Get-CleanMgrHandlerPlan' }
else {
    function Test-Mark([string]$What, [string]$Want, [string]$Got) {
        if ($Got -ne $Want) { $script:bad++; 'FAIL disk cleanup marks {0}: [{1}] <> [{2}]' -f $What, $Got, $Want } else { 'ok   disk cleanup marks {0}' -f $What }
    }
    $there = @('Temporary Files', 'Recycle Bin', 'update cleanup', 'A Handler Of Tomorrow')
    $marks = Get-CleanMgrHandlerPlan -Present $there -Wanted $CleanMgrHandlers
    Test-Mark 'the handlers on the list are marked, whatever the case of a name' 'Temporary Files, update cleanup' (@($marks.On) -join ', ')
    Test-Mark 'every other handler loses its mark, Windows'' own emptying of the bin first of all' 'Recycle Bin, A Handler Of Tomorrow' (@($marks.Off) -join ', ')
    $marks = Get-CleanMgrHandlerPlan -Present @() -Wanted $CleanMgrHandlers
    Test-Mark 'a machine without handlers' '0|0' ('{0}|{1}' -f @($marks.On).Count, @($marks.Off).Count)
    Test-Mark 'the list does not name the recycle bin' 'False' ([string]($CleanMgrHandlers -contains 'Recycle Bin'))
}

# The download cache of Windows Update is emptied after the updates are installed. Up to
# 2026.12.23.1 the Cleanup step emptied it before the Windows Update step: an update that
# Windows had downloaded by itself was still marked as downloaded, its installation failed
# with 0x80246010, and the run reset Windows Update to get over what it had done itself.
# So the steps themselves are run here, with stand-ins for what they call, and nothing is
# deleted: the folder of Windows is a made-up one, and every question is answered with no.
function Test-Cache([string]$What, [string]$Want, [string]$Got) {
    if ($Got -ne $Want) { $script:bad++; 'FAIL the update cache {0}: [{1}] <> [{2}]' -f $What, $Got, $Want } else { 'ok   the update cache {0}' -f $What }
}
if (-not (Get-Command Get-UpdateCacheKeepReason -CommandType Function -ErrorAction SilentlyContinue)) {
    $bad++; 'FAIL the update cache is emptied without asking whether an update still needs it (no Get-UpdateCacheKeepReason)'
}
else {
    Test-Cache 'goes when nothing needs it' '' (Get-UpdateCacheKeepReason -Known $true)
    Test-Cache 'stays for an update that is downloaded and not installed' '1 update is downloaded and waits to be installed' (Get-UpdateCacheKeepReason -Known $true -Waiting 1)
    Test-Cache 'stays for several of them' '3 updates are downloaded and wait to be installed' (Get-UpdateCacheKeepReason -Known $true -Waiting 3)
    Test-Cache 'stays while a restart has to finish an update' 'Windows needs a restart first; a later run empties it' (Get-UpdateCacheKeepReason -Known $true -Restart $true)
    Test-Cache 'stays when Windows Update does not answer' 'Windows Update does not say whether an update still needs it' (Get-UpdateCacheKeepReason -Known $false)
}

# Windows' own update page (Settings, Windows Update) keeps the list of the last check that
# Windows made itself, over restarts too. What a run installs does not reach it: a server that
# was up to date went on showing four updates as "Pending install" (up to 2026.12.23.2).
function Test-Page([string]$What, [string]$Want, [string]$Got) {
    if ($Got -ne $Want) { $script:bad++; 'FAIL the update page {0}: [{1}] <> [{2}]' -f $What, $Got, $Want } else { 'ok   the update page {0}' -f $What }
}
if (-not (Get-Command Test-UpdatePageStale -CommandType Function -ErrorAction SilentlyContinue)) {
    $bad++; 'FAIL the update page is never brought up to date (no Test-UpdatePageStale)'
}
else {
    $checked = [datetime]'2026-12-23 17:34'
    Test-Page 'is old when a run installed something after the last check' 'True' (Test-UpdatePageStale -LastCheck $checked -LastInstall ([datetime]'2026-12-23 19:03'))
    Test-Page 'is not old when Windows has checked since' 'False' (Test-UpdatePageStale -LastCheck $checked -LastInstall ([datetime]'2026-12-23 12:00'))
    Test-Page 'is not old when no run installed anything' 'False' (Test-UpdatePageStale -LastCheck $checked -LastInstall $null)
    Test-Page 'is old after a repair, which takes the history with it' 'True' (Test-UpdatePageStale -LastCheck $checked -LastInstall $null -Repaired $true)
    Test-Page 'has no list where Windows never checked' 'False' (Test-UpdatePageStale -LastCheck $null -LastInstall $checked -Repaired $true)
    Test-Page 'has no list where Windows gives its empty date' 'False' (Test-UpdatePageStale -LastCheck ([datetime]'1899-12-30') -LastInstall $checked)
}

# Which entries of BootExecute are a disk check that somebody scheduled. Windows Server has
# "autocheck autochk /q /v *" there as it comes, which the report took for one.
if (-not (Get-Command Test-BootCheckScheduled -CommandType Function -ErrorAction SilentlyContinue)) {
    $bad++; 'FAIL a scheduled disk check is taken from any option of autochk (no Test-BootCheckScheduled)'
}
else {
    foreach ($case in @(
            @('Windows 10 and 11 as they come', 'False', @('autocheck autochk *')),
            @('Windows Server as it comes', 'False', @('autocheck autochk /q /v *')),
            @('volumes left out of the check at start-up', 'False', @('autocheck autochk /k:D *')),
            @('nothing there', 'False', @()),
            @('a check of C:', 'True', @('autocheck autochk /p \??\C:', 'autocheck autochk *')),
            @('a check of C: on Windows Server', 'True', @('autocheck autochk /p \??\C:', 'autocheck autochk /q /v *')),
            @('a check for bad sectors', 'True', @('autocheck autochk /r \??\D:', 'autocheck autochk *'))
        )) {
        $got = [string](Test-BootCheckScheduled -BootExecute $case[2])
        if ($got -ne $case[1]) { $bad++; 'FAIL disk check at the next start, {0}: {1}' -f $case[0], $got } else { 'ok   disk check at the next start, {0}: {1}' -f $case[0], $got }
    }
}
# Windows refuses its update interface's own answer about a restart (Microsoft.Update.SystemInfo)
# to a remote session, so a remote run would never empty the cache. The registry has it too
$stateOf = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-UpdateCacheState' }, $false) | Select-Object -First 1 -Wait
Test-Cache 'asks about a restart in a way that works in a remote session too' 'True|False' ('{0}|{1}' -f ([string]$stateOf).Contains('Test-PendingReboot'), ([string]$stateOf).Contains('Microsoft.Update.SystemInfo'))
$stepList = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$StepDefinitions' }, $false) | Select-Object -First 1 -Wait
$cacheFolder = Join-Path ([IO.Path]::GetTempPath()) ('win-maint-cache-test-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path (Join-Path (Join-Path $cacheFolder 'SoftwareDistribution') 'Download') -Force
$realWindir = $env:windir
$realProgramData = $env:ProgramData
$realSystemDrive = $env:SystemDrive
try {
    $env:windir = $cacheFolder; $env:ProgramData = $cacheFolder; $env:SystemDrive = $cacheFolder
    & {
        $calls = New-Object System.Collections.Generic.List[string]
        foreach ($f in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in 'Invoke-Cleanup', 'Clear-UpdateDownloadCache' }, $false)) { . ([scriptblock]::Create($f.Extent.Text)) }
        $emptyIt = ${function:Clear-UpdateDownloadCache}
        $told = New-Object System.Collections.Generic.List[string]
        function Write-Section { }
        function Write-Info { param([string]$Message, [string]$ForegroundColor) $told.Add($Message) }
        function Confirm-Action { param($Target, $Action) $calls.Add('asked'); return $script:cacheAnswer }
        function Remove-OldFiles { param($Path, $OlderThanDays, $Filter) if ($Path -like '*Download') { $calls.Add('emptied') } }
        function Remove-Folder { }
        function Add-PendingUndo { }
        function Remove-PendingUndo { }
        function Stop-Service { }
        function Start-Service { }
        function Get-UpdateCacheState { return $script:cacheState }
        function Invoke-WindowsUpdate { $calls.Add('updates'); if ($script:updatesFail) { throw 'no server' } }
        function Clear-UpdateDownloadCache { $calls.Add('cache') }
        function Sync-UpdatePage { $calls.Add('page') }
        $UsersRoot = $cacheFolder; $LeftoverFolders = @(); $UpdateBackupSuffix = '.bak'; $UpdateBackupAge = 7
        $DaysToDelete = 1; $IisLogAge = 30
        [switch]$SkipEventLogs = $true; [switch]$SkipBrowserCache = $true; [switch]$SkipRecycleBin = $true; [switch]$SkipProfileCleanup = $true
        $DeleteShadowCopies = $false; $SkipShadowCopies = $false
        $script:cacheAnswer = $false; $script:updatesFail = $false
        $steps = @(. ([scriptblock]::Create($stepList.Right.Extent.Text)))
        $order = {
            param([bool]$NoCleanup, [bool]$NoUpdate)
            $calls.Clear()
            $SkipCleanup = $NoCleanup; $SkipWindowsUpdate = $NoUpdate
            foreach ($step in $steps) {
                if (($step.Key -eq 'Cleanup' -and -not $NoCleanup) -or ($step.Key -eq 'Update' -and -not $NoUpdate)) {
                    try { & $step.Action $null } catch { $calls.Add('failed: ' + $_.Exception.Message) }
                }
            }
            return (@($calls | Where-Object { $_ -ne 'asked' }) -join ', ')
        }
        Test-Cache 'is emptied after the updates, not before them, and Windows checks last' 'updates, cache, page' (& $order $false $false)
        Test-Cache 'is emptied by the Cleanup step when no updates are looked for' 'cache' (& $order $false $true)
        Test-Cache 'is left alone without the Cleanup step' 'updates, page' (& $order $true $false)
        $script:updatesFail = $true
        Test-Cache 'is emptied after updates that failed too, and the step still fails' 'updates, cache, page, failed: no server' (& $order $false $false)

        $script:cacheAnswer = $true
        $emptied = {
            param($State, [hashtable]$With = @{}, [bool]$Preview = $false)
            $calls.Clear(); $told.Clear(); $script:cacheState = $State
            $WhatIfPreference = $Preview
            if ($Preview) { $script:cacheAnswer = $false } else { $script:cacheAnswer = $true }
            & $emptyIt @With
            return ('{0}|{1}' -f ($calls -join ', '), ($told -join '; '))
        }
        Test-Cache 'is not touched while a downloaded update waits' '|The update download cache stays: 1 update is downloaded and waits to be installed.' (& $emptied @{ Known = $true; Waiting = 1; Restart = $false })
        Test-Cache 'is deleted when nothing waits' 'asked, emptied|' (& $emptied @{ Known = $true; Waiting = 0; Restart = $false })
        $after = @{ AfterUpdates = $true }
        if (@($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.ParameterAst] -and $n.Name.Extent.Text -eq '$AfterUpdates' }, $true)).Count -eq 0) { $after = @{} }
        # A preview installs nothing, so what waits then would be installed by a real run
        Test-Cache 'in a preview after the updates is what a real run would empty' 'asked|' (& $emptied @{ Known = $true; Waiting = 1; Restart = $false } $after $true)
    }
}
finally {
    $env:windir = $realWindir; $env:ProgramData = $realProgramData; $env:SystemDrive = $realSystemDrive
    Remove-Item -LiteralPath $cacheFolder -Recurse -Force -ErrorAction SilentlyContinue
}

# The deletes of the Cleanup step do not go by paths. The step runs as an administrator or
# as the system and deletes, with everything in them, folders that an ordinary user can
# write to. A delete that goes by paths can be led to another place there: by a link that
# is on the way to a folder, or that takes a folder's place while the delete is under way.
# Up to 2026.12.17.1 the old files behind a profile's Temp folder were deleted wherever
# that folder led, when it was a link. What is deleted goes through the delete by handle
# (WinMaint.HandleDelete), which Test-Update.ps1 tries on Windows; here only that nothing
# has come back in that goes through a folder by its path.
function Test-Clean([string]$What, [string]$Want, [string]$Got) {
    if ($Got -ne $Want) { $script:bad++; 'FAIL the clean-up {0}: [{1}] <> [{2}]' -f $What, $Got, $Want } else { 'ok   the clean-up {0}' -f $What }
}
$cleaners = 'Remove-OldFiles', 'Remove-Folder', 'Clear-UpdateDownloadCache', 'Invoke-RecycleBinCleanup', 'Invoke-Cleanup'
$byPath = New-Object System.Collections.Generic.List[string]
$bodies = @{}
foreach ($f in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $false)) {
    if ($f.Name -notin $cleaners -and $f.Name -ne 'Remove-EntryTree') { continue }
    $bodies[$f.Name] = $f.Extent.Text
    if ($f.Name -notin $cleaners) { continue }
    foreach ($call in $f.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)) {
        $given = @($call.CommandElements | Where-Object { $_ -is [System.Management.Automation.Language.CommandParameterAst] } | ForEach-Object { $_.ParameterName })
        if ($call.GetCommandName() -in 'Remove-Item', 'Get-ChildItem' -and @($given | Where-Object { $_ -like 'Rec*' }).Count -gt 0) {
            $byPath.Add(('{0} in {1}' -f $call.GetCommandName(), $f.Name))
        }
    }
}
Test-Clean 'has its functions' ($cleaners -join ', ') (@($cleaners | Where-Object { $bodies.ContainsKey($_) }) -join ', ')
Test-Clean 'goes through no folder by its path' '' ($byPath -join '; ')
$through = @(
    ([string]$bodies['Remove-EntryTree']).Contains('[WinMaint.HandleDelete]::RemoveTree(')
    ([string]$bodies['Remove-OldFiles']).Contains('[WinMaint.HandleDelete]::RemoveOld(')
    ([string]$bodies['Remove-Folder']).Contains('Remove-EntryTree ')
)
Test-Clean 'deletes an entry, the old files of a folder and a whole folder by handle' 'True|True|True' ($through -join '|')
Test-Clean 'leaves the temporary folders of the sessions in the profiles' 'True' ([string]($bodies['Invoke-Cleanup'] -match "AppData\\Local\\Temp'\) .*-KeepSessionFolder"))

# The temporary folder of the process. In a remote desktop session it is a folder of that
# session alone; when it had gone, nothing could be compiled any more: the Windows Update
# step failed with "The system cannot find the path specified", the disk use by folder was
# missing, and Disk Cleanup was taken for standing still. So it is made again at the start
# and before every step.
if (-not (Get-Command Initialize-TempFolder -CommandType Function -ErrorAction SilentlyContinue)) {
    $bad++; 'FAIL the clean-up a temporary folder that has gone is not made again (no Initialize-TempFolder)'
}
else {
    $realTemp = $env:TEMP; $realTmp = $env:TMP
    $goneTemp = Join-Path ([IO.Path]::GetTempPath()) ('win-maint-temp-test-' + [guid]::NewGuid().ToString('N'))
    try {
        $env:TEMP = Join-Path $goneTemp '3'; $env:TMP = Join-Path $goneTemp '4'
        $WhatIfPreference = $true
        try { Initialize-TempFolder } finally { $WhatIfPreference = $false }
        Test-Clean 'a temporary folder that has gone is made again, in a preview too' 'True|True' ('{0}|{1}' -f (Test-Path -LiteralPath $env:TEMP), (Test-Path -LiteralPath $env:TMP))
        Initialize-TempFolder
        Test-Clean 'and one that is there is left as it is' 'True' ([string](Test-Path -LiteralPath $env:TEMP))
        $env:TEMP = ''; $env:TMP = ''
        $threw = ''
        try { Initialize-TempFolder } catch { $threw = $_.Exception.Message }
        Test-Clean 'nothing happens where none is set' '' $threw
    }
    finally {
        $env:TEMP = $realTemp; $env:TMP = $realTmp
        if (Test-Path -LiteralPath $goneTemp) { [IO.Directory]::Delete($goneTemp, $true) }
    }
}
$stepText = [string]($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-Step' }, $false) | Select-Object -First 1 -Wait)
$made = $stepText.IndexOf('Initialize-TempFolder'); $runs = $stepText.IndexOf('& $Action')
Test-Clean 'the temporary folder is looked at before every step' 'True' ([string]($made -gt 0 -and $made -lt $runs))

# The folders the Cleanup step removes outright are leftovers that nothing needs: what the
# installer of a driver or of a vendor's tool unpacked into the root of the system drive
# and left there (C:\Intel, C:\Dell), and C:\PerfLogs. The folder of Windows Installer,
# C:\Config.Msi, is not one of them and must not come back. The installer keeps in it
# what it needs to undo an installation that fails, makes it so that only the system and
# the administrators can write to it, and removes it itself. When a program with
# administrator rights deletes it, anybody can make the folder anew as their own, and
# what the installer then takes from it, it runs as the system (Zero Day Initiative,
# "Abusing Arbitrary File Deletes to Escalate Privilege and Other Great Tricks", 2022).
# Up to 2026.12.17.1 the step deleted the folder at every real run. So the list is checked
# as it stands, and no command of the script may name the folder.
$leftover = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$LeftoverFolders' }, $false) | Select-Object -First 1 -Wait
$quoted = { param($n) ($n -is [System.Management.Automation.Language.StringConstantExpressionAst] -and [string]$n.StringConstantType -ne 'BareWord') -or $n -is [System.Management.Automation.Language.ExpandableStringExpressionAst] }
$names = @()
if ($leftover) { $names = @($leftover.Right.FindAll($quoted, $true) | ForEach-Object { $_.Value }) }
Test-Clean 'removes these leftover folders outright, and not the folder of Windows Installer' 'Intel, Dell, PerfLogs' ($names -join ', ')
$named = @($ast.FindAll($quoted, $true) | Where-Object { [string]$_.Value -match 'Config\.Msi' })
Test-Clean 'has no command that names the folder of Windows Installer' '0' ([string]$named.Count)

# The launcher (Get-WinMaint.ps1, beside the script) takes away the version before Win-Maint
# where it finds it: the script PS-FixW11 and the batch file that started it, in C:\SVC, and
# the shortcuts to them. The folder itself it leaves, with whatever else is in it: on some
# machines other things are kept there, and shortcuts point at them (the owner, 2026-12-20).
# Up to 2026.12.18.1 it deleted the folder with everything in it, by its path, a folder that
# anybody may make in the root of the system drive where it is not there. So the launcher
# has no command that deletes a folder with what is in it. Of what else is in the folder it
# takes one thing: the Windows ISO of the old version (see below). Nothing is moved.
$launcherPath = Join-Path (Split-Path (Resolve-Path -LiteralPath $ScriptPath).Path -Parent) 'Get-WinMaint.ps1'
if (Test-Path -LiteralPath $launcherPath) {
    $launcher = [System.Management.Automation.Language.Parser]::ParseFile($launcherPath, [ref]$null, [ref]$null)
    $whole = @($launcher.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true) | Where-Object {
            $given = @($_.CommandElements | Where-Object { $_ -is [System.Management.Automation.Language.CommandParameterAst] } | ForEach-Object { $_.ParameterName })
            $_.GetCommandName() -eq 'Remove-Item' -and @($given | Where-Object { $_ -like 'Rec*' }).Count -gt 0
        })
    if ($whole.Count -gt 0) { $bad++; 'FAIL the launcher deletes a folder with what is in it: line {0}' -f (@($whole | ForEach-Object { $_.Extent.StartLineNumber }) -join ', ') }
    else { 'ok   the launcher deletes no folder with what is in it' }
    $texts = @($launcher.FindAll({ param($n) $n -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true))
    # The Windows image of the old version. The old script kept an ISO beside itself, under
    # a name of its own for each Windows (W11PRO-25H2.ISO, W10PRO-1809.ISO, W2022.ISO,
    # W2019-1809.ISO, ...), and Win-Maint never looks there: it works from an image that
    # fits the machine, and fetches that when a repair needs one. So the ISO goes with the
    # old version (the owner, 2026-12-20: "Let's not keep the ISO image that's inside of the
    # folder, as a WIM image is what's used or an ESD image catered to the operating system
    # that's running"). It is deleted, not moved: up to 2026.12.18.1 every .iso, .esd and
    # .wim of the folder was moved to Win-Maint's folder, which the owner does not want
    # ("dont move the windows image"). And it is known by its name: an image under another
    # name, an .esd or a .wim is not the old version's, and stays like everything else in
    # the folder.
    $isoPatterns = @($texts | ForEach-Object { [string]$_.Value } | Where-Object { $_ -like '*.iso' } | Select-Object -Unique)
    $oldImages = 'W11PRO-25H2.ISO', 'W11PRO-24H2.ISO', 'W11PRO-21H2.ISO', 'W11Pro-25H2.iso', 'W11Pro-25H2-Arm64.iso', 'W11-26H2.iso', 'W10PRO-1809.ISO', 'W2022.ISO', 'W2022SC.ISO', 'W2022DE.ISO', 'W2019-1809.ISO', 'W2016-1607.ISO'
    $otherImages = 'Win11_25H2_English_x64.iso', 'Windows.iso', 'SQLServer2022-x64-ENU.iso', 'Office.iso', 'WSUS.iso', 'VeeamRecoveryMedia_OFFICE-PC.iso', 'W11PRO-25H2.esd', 'W11PRO-25H2.iso.txt', 'install.wim', 'PS-FixW11.ps1'
    $missedImages = @($oldImages | Where-Object { $name = $_; @($isoPatterns | Where-Object { $name -like $_ }).Count -eq 0 })
    $takenImages = @($otherImages | Where-Object { $name = $_; @($isoPatterns | Where-Object { $name -like $_ }).Count -gt 0 })
    $otherKinds = @($texts | ForEach-Object { [string]$_.Value } | Where-Object { $_ -match '\.(esd|wim)$' } | Select-Object -Unique)
    if ($isoPatterns.Count -ne 1 -or $missedImages.Count -gt 0 -or $takenImages.Count -gt 0 -or $otherKinds.Count -gt 0) { $bad++; 'FAIL the launcher knows the Windows ISO of the old version by the names the old script gave it: not known [{0}], taken for one [{1}], patterns [{2}], other kinds of image named [{3}]' -f ($missedImages -join ', '), ($takenImages -join ', '), ($isoPatterns -join ', '), ($otherKinds -join ', ') }
    else { 'ok   the launcher knows the Windows ISO of the old version by the names the old script gave it, and no other image' }
    $moves = @($launcher.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true) | Where-Object { $_.GetCommandName() -eq 'Move-Item' })
    if ($moves.Count -ne 1) { $bad++; 'FAIL the launcher moves something besides a downloaded file into its place: {0} Move-Item commands' -f $moves.Count }
    else { 'ok   the launcher moves nothing out of the old version''s folder: the ISO is deleted' }
    # The old script was not called the same everywhere (the owner, 2026-12-20: "the FixW11
    # might have a different name for other versions of the Script like for servers"). The
    # owner's own copies of the old version, one kit for each Windows, were all looked at
    # on 2026-12-21: the script has a name for each Windows, PS-FixW11.ps1, PS-FixW10.ps1
    # and, for the servers, PS-FixW2012R2.ps1, PS-FixW2016.ps1, PS-FixW2019.ps1 and
    # PS-FixW2022.ps1, each with a batch file named the same way (Launch-FixW2019.cmd);
    # while it was being written it was PS-FixWindows.ps1, with a word or a date after it
    # in some copies, and one such copy was found on a server. The launcher knows the
    # script and the batch file that started it by the part of the name they share, and
    # nothing else in the folder by it. One more file is the old version's own: the batch
    # file that copied a kit from a share to C:\SVC and put the shortcut on the desktop,
    # CopyDownToC.cmd, which copied itself there with the rest. Only the kit for Windows 10
    # has it. It goes with the old version (the owner, 2026-12-21: "This should go too"),
    # by its whole name.
    $patterns = @($texts | ForEach-Object { [string]$_.Value } | Where-Object { $_ -match '^((PS|Launch)-Fix|CopyDown).*\.(ps1|cmd)$' } | Select-Object -Unique)
    $known = 'PS-FixW11.ps1', 'PS-FixW11-2023.ps1', 'PS-FixW10.ps1', 'PS-FixW2012R2.ps1', 'PS-FixW2016.ps1', 'PS-FixW2019.ps1', 'PS-FixW2022.ps1',
        'PS-FixWindows.ps1', 'PS-FixWindows-VersionCheckWorking.ps1', 'PS-FixWindows - Jan31-10pm.ps1', 'PS-FIXW2019.PS1',
        'Launch-FixW11.cmd', 'Launch-FixWindows.cmd', 'Launch-FixW10.cmd', 'Launch-FixW2012R2.cmd', 'Launch-FixW2016.cmd', 'Launch-FixW2019.cmd', 'Launch-FixW2022.cmd',
        'CopyDownToC.CMD', 'CopyDownToC.cmd'
    $other = 'PS-FixPrinters.ps1', 'PS-Other.ps1', 'Launch-Backup.cmd', 'notes.txt', 'W11-24H2.iso',
        'CopyDownToC.txt', 'CopyDownToC.cmd.bak', 'CopyDownToD.cmd', 'CopyDown.cmd', 'My-CopyDownToC.cmd', 'CopyUpToServer.cmd'
    $missed = @($known | Where-Object { $name = $_; @($patterns | Where-Object { $name -like $_ }).Count -eq 0 })
    $taken = @($other | Where-Object { $name = $_; @($patterns | Where-Object { $name -like $_ }).Count -gt 0 })
    if ($missed.Count -gt 0 -or $taken.Count -gt 0) { $bad++; 'FAIL the launcher knows the old script and its batch files by every name they have had: not known [{0}], taken for them [{1}], patterns [{2}]' -f ($missed -join ', '), ($taken -join ', '), ($patterns -join ', ') }
    else { 'ok   the launcher knows the old script and its batch files by every name they have had, and nothing else by it' }
    $pointer = @($texts | ForEach-Object { [string]$_.Value } | Where-Object { $_ -like '*\\SVC\\*' } | Select-Object -Unique)
    # The shortcut. Every old kit has a Maintenance.lnk, and what follows is what each of
    # them points at, read from the shortcut files themselves: the batch file of its
    # Windows, in C:\SVC. After them, other ways a shortcut can start the old version. The
    # old kits' second shortcut (Disk Cleanup with /sageset) is not one to the old version.
    $targets = @('C:\SVC\Launch-FixW10.cmd ', 'C:\SVC\Launch-FixW11.cmd ', 'C:\SVC\Launch-FixW2012R2.cmd ', 'C:\SVC\Launch-FixW2016.cmd ', 'C:\SVC\Launch-FixW2019.cmd ', 'C:\SVC\Launch-FixW2022.cmd ',
        'C:\SVC\Launch-FixWindows.cmd ', 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe -File C:\SVC\PS-FixWindows.ps1', 'C:\WINDOWS\system32\cmd.exe /c c:\svc\launch-fixw2019.cmd')
    $hits = @($targets | Where-Object { $target = $_; @($pointer | Where-Object { $target -match $_ }).Count -gt 0 })
    $strays = @('C:\SVC\Tools\tool.cmd ', 'C:\SVC\PS-FixPrinters.ps1 ', 'C:\Win-Maint\Win-Maint.ps1 ', 'C:\Windows\system32\cleanmgr.exe /sageset:100' | Where-Object { $target = $_; @($pointer | Where-Object { $target -match $_ }).Count -gt 0 })
    if ($pointer.Count -ne 1 -or $hits.Count -ne $targets.Count -or $strays.Count -ne 0) { $bad++; 'FAIL the launcher knows a shortcut to the old version by what it points at: {0} of {1} known, {2} others taken for one, pattern [{3}]' -f $hits.Count, $targets.Count, $strays.Count, ($pointer -join ' | ') }
    else { 'ok   the launcher knows a shortcut to the old version by what it points at, and no other shortcut' }
    # Where that shortcut is. The old kit keeps its Maintenance.lnk in the folder of the
    # script. The batch file that copied a kit to a machine moved the shortcut on to the
    # desktop of the person who ran it; only one kit has that batch file, and a kit copied
    # by hand leaves the shortcut in C:\SVC, beside the script. With the batch file gone it
    # points at nothing. So the launcher looks for a shortcut to the old version in the old
    # version's own folder as well as on the desktops: that folder is added to the places it
    # looks in.
    $inFolder = @($launcher.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] }, $true) | Where-Object {
            [string]$_.Operator -eq 'PlusEquals' -and $_.Right.Extent.Text -eq '$old' })
    if ($inFolder.Count -ne 1) { $bad++; 'FAIL the launcher looks for a shortcut to the old version on the desktops only, and not in the old version''s own folder, where the old kit keeps one' }
    else { 'ok   the launcher looks for a shortcut to the old version in its own folder too, where the old kit keeps one' }
}
else { 'note the launcher is not beside this script ({0}): not looked at' -f $launcherPath }

"$bad failure(s) in $($cases.Count) platform cases"
exit $bad
