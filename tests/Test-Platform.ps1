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
    if ($f.Name -in 'Resolve-PlatformProfile', 'Get-IsoNamePattern', 'Format-IsoNamePattern', 'Get-MicrosoftSource', 'Get-EditionFamily', 'Get-RepairSourceOrder', 'Get-LocalImageOrder', 'Get-VolumeCheckPlan', 'ConvertTo-ErrorCodeText', 'Get-UpdateErrorKind', 'Get-UpdateRepairReason', 'Get-UpdateSearchError', 'Test-CleanMgrBusy', 'ConvertFrom-KitList', 'Compare-KitVersion', 'Get-UpdateSourceList', 'Get-UpdateDecision', 'Get-RelaunchArgument', 'ConvertTo-ArgumentText', 'Test-AiEndpoint') { . ([scriptblock]::Create($f.Extent.Text)) }
}
foreach ($name in '$MicrosoftSources', '$UpdateErrorKinds', '$CleanMgrBusy', '$UpdateSources', '$UpdateScriptName') {
    $a = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq $name }, $false) | Select-Object -First 1
    . ([scriptblock]::Create($a.Extent.Text))
}

$cases = @(
    @{ T = 'W11 26H2 ARM64 Pro';      F = @{ Build = 26300; ProductType = 1; EditionID = 'Professional'; Architecture = 'ARM64'; Release = '26H2'; BuildLabEx = '26100.1.arm64fre.ge_release.240331-1435' }
       Family = 'Windows 11'; Base = 26100; Max = 26999; Iso = 'W11-26H2-Arm64.iso'; Src = 'Catalog 26100' }
    @{ T = 'W11 25H2 x64 Home';       F = @{ Build = 26200; ProductType = 1; EditionID = 'Core'; Release = '25H2'; BuildLabEx = '26100.1.amd64fre.ge_release.240331-1435' }
       Family = 'Windows 11'; Base = 26100; Max = 26999; Iso = 'W11-25H2.iso'; Src = 'Catalog 26100' }
    @{ T = 'W11 24H2 x64 Ent';        F = @{ Build = 26100; ProductType = 1; EditionID = 'Enterprise'; Release = '24H2'; BuildLabEx = '26100.1.amd64fre.ge_release.240331-1435' }
       Family = 'Windows 11'; Base = 26100; Max = 26999; Iso = 'W11-24H2.iso'; Src = 'Catalog 26100' }
    @{ T = 'W11 23H2 x64 Pro';        F = @{ Build = 22631; ProductType = 1; EditionID = 'Professional'; Release = '23H2'; BuildLabEx = '22621.1.amd64fre.ni_release.220506-1250' }
       Family = 'Windows 11'; Base = 22621; Max = 22635; Iso = 'W11-23H2.iso'; Src = 'Catalog 22631, Catalog 22621' }
    @{ T = 'W11 22H2 x64 Pro';        F = @{ Build = 22621; ProductType = 1; EditionID = 'Professional'; Release = '22H2'; BuildLabEx = '22621.1.amd64fre.ni_release.220506-1250' }
       Family = 'Windows 11'; Base = 22621; Max = 22635; Iso = 'W11-22H2.iso'; Src = 'Catalog 22631, Catalog 22621' }
    @{ T = 'W11 21H2 x64 Pro';        F = @{ Build = 22000; ProductType = 1; EditionID = 'Professional'; Release = '21H2'; BuildLabEx = '22000.1.amd64fre.co_release.210604-1628' }
       Family = 'Windows 11'; Base = 22000; Max = 22000; Iso = 'W11-21H2.iso'; Src = 'Catalog 22000' }
    @{ T = 'W11 LTSC 2024 x64';       F = @{ Build = 26100; ProductType = 1; EditionID = 'EnterpriseS'; Release = '24H2'; BuildLabEx = '26100.1.amd64fre.ge_release.240331-1435' }
       Family = 'Windows 11'; Base = 26100; Max = 26999; Iso = 'W11-LTSC2024*.iso or W11-24H2.iso'; Src = 'Iso 26100 LTSC, Iso 26100 LTSC IoT, Catalog 26100'; Variants = 'LTSC 2024' }
    @{ T = 'W11 IoT LTSC 2024 ARM64'; F = @{ Build = 26100; ProductType = 1; EditionID = 'IoTEnterpriseS'; Architecture = 'ARM64'; Release = '24H2'; BuildLabEx = '26100.1.arm64fre.ge_release.240331-1435' }
       Family = 'Windows 11'; Base = 26100; Max = 26999; Iso = 'W11-LTSC2024*-Arm64.iso or W11-24H2-Arm64.iso'; Src = 'Catalog 26100'; Variants = 'LTSC 2024, IoT' }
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
# versions stand to each other, which addresses are asked, what is done and said, and the
# command line a newly installed script is started with
$hash = 'A1' * 32
function New-TestList([string]$Version, [string]$Name = 'Win-Maint.ps1', [string]$Sha = $hash) {
    '{{"name":"Win-Maint","version":"{0}","files":[{{"name":"{1}","size":892395,"sha256":"{2}"}}]}}' -f $Version, $Name, $Sha
}
foreach ($k in @(
        @{ T = 'a kit list';                  J = (New-TestList '2026.12.11.1'); Want = '2026.12.11.1|Win-Maint.ps1|892395|' + $hash.ToLower() + '|' }
        @{ T = 'not JSON';                    J = '<html>Not found</html>'; Want = '||||the answer is not a kit list' }
        @{ T = 'empty';                       J = ''; Want = '||||the answer is not a kit list' }
        @{ T = 'no version';                  J = '{"files":[{"name":"Win-Maint.ps1","sha256":"' + $hash + '"}]}'; Want = '||||the kit list names no version' }
        @{ T = 'a version that is none';      J = (New-TestList 'newest'); Want = '||||the kit list names no version' }
        @{ T = 'a path as a file name';       J = (New-TestList '2026.12.11.1' '..\\evil.ps1'); Want = '||||the kit list has an entry this script does not take: ..\evil.ps1' }
        @{ T = 'a hash that is none';         J = (New-TestList '2026.12.11.1' 'Win-Maint.ps1' 'abc'); Want = '||||the kit list has an entry this script does not take: Win-Maint.ps1' }
        @{ T = 'without the script';          J = (New-TestList '2026.12.11.1' 'Other.ps1'); Want = '||||the kit list does not name Win-Maint.ps1' }
        @{ T = 'no files';                    J = '{"version":"2026.12.11.1","files":[]}'; Want = '||||the kit list does not name Win-Maint.ps1' }
    )) {
    $kit = ConvertFrom-KitList $k.J
    $first = @($kit.Files)[0]
    $got = '{0}|{1}|{2}|{3}|{4}' -f $kit.Version, $(if ($first) { $first.Name }), $(if ($first) { $first.Size }), $(if ($first) { $first.Sha256 }), $kit.Problem
    if ($got -ne $k.Want) { $bad++; 'FAIL kit list {0}: {1} <> {2}' -f $k.T, $got, $k.Want } else { 'ok   kit list {0,-34} {1}' -f $k.T, $(if ($kit.Problem) { $kit.Problem } else { $kit.Version }) }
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
function New-TestKit([string]$Version, [bool]$Ok = $true, [bool]$Reached = $true, [string[]]$Problems = @()) {
    @{ Ok = $Ok; Reached = $Reached; Source = 'https://daviddandrews.github.io/win'; Version = $Version; Files = @(); Problems = $Problems }
}
foreach ($d in @(
        @{ T = 'the same version';                K = (New-TestKit $here); Ask = $true; Want = 'None'; Says = 'This is the newest published version of Win-Maint (2026.12.11.1).'; Short = 'the newest'; Note = '' }
        @{ T = 'installed is newer';              K = (New-TestKit '2026.12.05.4'); Ask = $true; Want = 'None'; Says = 'newer than the published one (2026.12.05.4)'; Short = 'newer than the published 2026.12.05.4'; Note = '' }
        @{ T = 'newer, a person is there';        K = (New-TestKit '2026.12.12.1'); Ask = $true; Want = 'Ask'; Says = 'A newer version of Win-Maint is published: 2026.12.12.1. Installed here: 2026.12.11.1.'; Short = 'version 2026.12.12.1 is published'; Note = '' }
        @{ T = 'newer, unattended';               K = (New-TestKit '2026.12.12.1'); Ask = $false; Want = 'Tell'; Says = 'Nobody is asked in an unattended run'; Short = 'version 2026.12.12.1 is published'; Note = 'A newer version of Win-Maint is published: 2026.12.12.1. This run uses the installed version, 2026.12.11.1.' }
        @{ T = 'newer, unattended: the launcher'; K = (New-TestKit '2026.12.12.1'); Ask = $false; Want = 'Tell'; Says = 'irm daviddandrews.github.io/win | iex'; Short = 'version 2026.12.12.1 is published'; Note = 'A newer version of Win-Maint is published: 2026.12.12.1. This run uses the installed version, 2026.12.11.1.' }
        @{ T = 'newer, a preview at the console'; K = (New-TestKit '2026.12.12.1'); Ask = $false; Preview = $true; Want = 'Tell'; Says = 'A preview changes nothing'; Short = 'version 2026.12.12.1 is published'; Note = 'A newer version of Win-Maint is published: 2026.12.12.1. This run uses the installed version, 2026.12.11.1.' }
        @{ T = 'newer, own address, unattended';  K = (New-TestKit '2026.12.12.1'); Ask = $false; Custom = $true; Want = 'Tell'; Says = 'To update, start Win-Maint at a desktop'; Not = 'irm '; Short = 'version 2026.12.12.1 is published'; Note = 'A newer version of Win-Maint is published: 2026.12.12.1. This run uses the installed version, 2026.12.11.1.' }
        @{ T = 'no connection';                   K = (New-TestKit '' $false $false @('daviddandrews.github.io: The remote name could not be resolved', 'raw.githubusercontent.com: no answer within 6 seconds')); Ask = $true; Want = 'Unreachable'
           Says = 'its repository on GitHub (daviddandrews.github.io/win) cannot be reached from this machine'; Short = 'newest version not checked'
           Note = 'Win-Maint could not check whether it is the newest version: its repository on GitHub (daviddandrews.github.io/win) cannot be reached from this machine. This run uses the installed version, 2026.12.11.1.' }
        @{ T = 'no connection: the reasons';      K = (New-TestKit '' $false $false @('daviddandrews.github.io: The remote name could not be resolved')); Ask = $true; Want = 'Unreachable'; Says = '  daviddandrews.github.io: The remote name could not be resolved'; Short = 'newest version not checked' }
        @{ T = 'no connection: it goes on';       K = (New-TestKit '' $false $false @('x: y')); Ask = $false; Want = 'Unreachable'; Says = 'The run goes on with the installed version, 2026.12.11.1.'; Short = 'newest version not checked' }
        @{ T = 'an answer that is no kit list';   K = (New-TestKit '' $false $true @('daviddandrews.github.io: the address answered 404 Not Found')); Ask = $true; Want = 'Unreachable'; Says = 'answered, but not with a kit list'; Short = 'newest version not checked' }
        @{ T = 'own address not reachable';       K = (New-TestKit '' $false $false @('localhost: refused')); Ask = $true; Custom = $true; Want = 'Unreachable'; Says = 'the address given with -UpdateSource cannot be reached from this machine'; Short = 'newest version not checked' }
        @{ T = 'only a refused address';          K = (New-TestKit '' $false $false); Ask = $true; Custom = $true; R = @('http://192.168.1.5/kit'); Want = 'Unreachable'; Says = 'Not asked for the published version: http://192.168.1.5/kit.'; Short = 'newest version not checked'
           Note = 'Win-Maint could not check whether it is the newest version: there is no address to ask. This run uses the installed version, 2026.12.11.1.' }
        @{ T = 'no kit at all';                   K = $null; Ask = $true; Want = 'Unreachable'; Says = 'there is no address to ask'; Short = 'newest version not checked' }
    )) {
    $refused = if ($d.R) { [string[]]$d.R } else { [string[]]@() }
    $decision = Get-UpdateDecision -Installed $here -Kit $d.K -CanAsk $d.Ask -Preview ([bool]$d.Preview) -Custom ([bool]$d.Custom) -Refused $refused
    $said = @(foreach ($line in $decision.Lines) { $line.Text }) -join "`n"
    $yellow = @(foreach ($line in $decision.Lines) { if ($line.Color -eq 'Yellow') { 1 } }).Count
    $problem = ''
    if ($decision.Action -ne $d.Want) { $problem = 'action {0} <> {1}' -f $decision.Action, $d.Want }
    elseif (-not $said.Contains($d.Says)) { $problem = 'does not say "{0}": {1}' -f $d.Says, $said }
    elseif ($d.Not -and $said.Contains($d.Not)) { $problem = 'says "{0}"' -f $d.Not }
    elseif ($decision.Short -ne $d.Short) { $problem = 'short "{0}" <> "{1}"' -f $decision.Short, $d.Short }
    elseif ($d.ContainsKey('Note') -and $decision.Note -ne $d.Note) { $problem = 'note "{0}" <> "{1}"' -f $decision.Note, $d.Note }
    elseif ($d.Want -eq 'None' -and ($yellow -ne 0 -or $decision.Note)) { $problem = 'a current version must not be a notice' }
    elseif ($d.Want -ne 'None' -and $yellow -eq 0) { $problem = 'nothing is said in yellow' }
    elseif ($d.Want -in 'Tell', 'Unreachable' -and -not $decision.Note) { $problem = 'no note for the log of the engine' }
    if ($problem) { $bad++; 'FAIL update decision {0}: {1}' -f $d.T, $problem } else { 'ok   update decision {0,-34} {1}' -f $d.T, $decision.Action }
}
$bound = @{ WhatIf = [switch]$true; NoRestart = [switch]$true; Silent = [switch]$false; WorkFolder = 'C:\Win Maint\work'; ProfileAge = 45; IsoShareUrl = ''; NoUpdateCheck = [switch]$true; AiModel = 'a "quoted" name' }
foreach ($r in @(
        @{ T = 'no parameters';     B = @{}; Want = '-NoProfile -ExecutionPolicy Bypass -File "C:\Win-Maint\Win-Maint.ps1" -NoUpdateCheck' }
        @{ T = 'none at all';       B = $null; Want = '-NoProfile -ExecutionPolicy Bypass -File "C:\Win-Maint\Win-Maint.ps1" -NoUpdateCheck' }
        @{ T = 'switches and values'; B = $bound
           Want = '-NoProfile -ExecutionPolicy Bypass -File "C:\Win-Maint\Win-Maint.ps1" -AiModel "a \"quoted\" name" -IsoShareUrl "" -NoRestart -ProfileAge "45" -WhatIf -WorkFolder "C:\Win Maint\work" -NoUpdateCheck' }
    )) {
    $got = Get-RelaunchArgument -Path 'C:\Win-Maint\Win-Maint.ps1' -Bound $r.B
    if ($got -ne $r.Want) { $bad++; 'FAIL relaunch {0}: {1} <> {2}' -f $r.T, $got, $r.Want } else { 'ok   relaunch {0,-34} {1}' -f $r.T, $got }
}

"$bad failure(s) in $($cases.Count) platform cases"
exit $bad
