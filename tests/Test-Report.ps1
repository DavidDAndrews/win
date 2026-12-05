<#
.SYNOPSIS
    Unit tests for Win-Maint's HTML report: the catalog of labels and tooltips, the guides, the
    log clean-up, the problem list and the page itself.
.DESCRIPTION
    Runs anywhere PowerShell runs (Windows PowerShell 5.1, or pwsh on macOS and Linux). It loads
    the pure functions and the report's texts straight from the script's syntax tree, so the
    script itself never runs. It renders a page from made-up data, reads it back as XML and
    checks that every field and column carries its description.
    Exit code: the number of failures.
.PARAMETER OutFile
    Also write the sample page here, to look at in a browser.
.EXAMPLE
    pwsh -NoProfile -File tests/Test-Report.ps1
.EXAMPLE
    pwsh -NoProfile -File tests/Test-Report.ps1 -OutFile /tmp/sample.html
#>
param(
    [string]$ScriptPath = (Join-Path (Split-Path $PSScriptRoot -Parent) 'src/Win-Maint.ps1'),
    [string]$OutFile = ''
)
$ErrorActionPreference = 'Stop'
$ast = [System.Management.Automation.Language.Parser]::ParseFile($ScriptPath, [ref]$null, [ref]$null)
$wanted = 'Format-Size', 'ConvertTo-ErrorCodeText', 'Get-UpdateErrorKind', 'ConvertFrom-ReportCatalog', 'ConvertFrom-ReportGuide',
    'Get-EventGuide', 'ConvertTo-HtmlText', 'ConvertTo-JsString', 'Format-Invariant', 'Format-ReportDate', 'Format-ReportSpan',
    'Get-ReportIcon', 'Get-ReportLabel', 'ConvertFrom-ReportTone', 'Get-ReportTone', 'ConvertFrom-ReportNumber', 'ConvertTo-ReportValueHtml',
    'ConvertTo-ReportFieldHtml', 'ConvertTo-ReportTableHtml', 'ConvertTo-BarListHtml', 'ConvertTo-ReportPanelHtml', 'Get-PieSlice', 'ConvertTo-PieSvg',
    'Get-ChartScale', 'Get-TimelineBucket', 'ConvertTo-TimelineSvg', 'ConvertTo-ColumnSvg', 'ConvertFrom-RunTranscript', 'Get-ProblemGuideKey',
    'Get-MachineFinding', 'Get-ReportProblem', 'ConvertTo-ReportGuideHtml', 'Get-ReportGlyph', 'ConvertTo-ReportTileHtml', 'ConvertTo-ReportKeyHtml',
    'ConvertTo-ReportChartHtml', 'ConvertTo-MachineOverviewHtml', 'ConvertTo-ReportHtml', 'Format-FirmwareText', 'Format-Flag', 'ConvertTo-PrefixLength',
    'Get-DeviceProblemText'
$source = @{}
foreach ($f in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $false)) {
    if ($f.Name -in $wanted) { . ([scriptblock]::Create($f.Extent.Text)); $source[$f.Name] = $f.Extent.Text }
}
foreach ($name in '$UpdateErrorKinds', '$ReportCatalogText', '$ReportGuideText', '$ReportGroups', '$ReportToneText', '$ReportAssistants', '$ReportShells', '$ReportIcons', '$ReportStyle', '$ReportStyleDark', '$ReportScriptText') {
    $a = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq $name }, $false) | Select-Object -First 1
    . ([scriptblock]::Create($a.Extent.Text))
}

$script:failures = 0
$script:checks = 0
function Test-That {
    param([string]$What, [bool]$Ok, [string]$Detail = '')
    $script:checks++
    if (-not $Ok) { $script:failures++; 'FAIL  {0}  {1}' -f $What, $Detail }
}
function Test-Equal {
    param([string]$What, $Expected, $Actual)
    Test-That $What ([string]$Expected -ceq [string]$Actual) ('expected [{0}], got [{1}]' -f $Expected, $Actual)
}

# --- The loader found everything
foreach ($name in $wanted) { Test-That ('function {0} is in the script' -f $name) $source.ContainsKey($name) }

# --- Catalog: every group and field has a label and a description
$catalog = ConvertFrom-ReportCatalog $ReportCatalogText
Test-That 'catalog has its groups' ($catalog.Count -ge 40) ('{0} groups' -f $catalog.Count)
foreach ($group in $catalog.Values) {
    Test-That ('catalog [{0}] has a title and a description' -f $group.Name) ([bool]$group.Title -and $group.Tip.Length -gt 10)
    Test-That ('catalog [{0}] has fields' -f $group.Name) ($group.Keys.Count -gt 0)
    foreach ($key in $group.Keys) {
        $field = $group.Fields[$key]
        Test-That ('catalog {0}.{1} has a label and a description' -f $group.Name, $key) ([bool]$field.Label -and $field.Tip.Length -gt 10) ('[{0}] [{1}]' -f $field.Label, $field.Tip)
    }
}
Test-That 'the Machine section has its groups' ($ReportGroups.Count -ge 5) ('{0} groups' -f $ReportGroups.Count)
$placed = New-Object System.Collections.Generic.List[string]
foreach ($group in $ReportGroups) {
    Test-That ('group {0} has an id, a title and a description' -f $group.Id) ($group.Id -match '^[a-z]+$' -and [bool]$group.Title -and ([string]$group.Tip).Length -gt 20)
    Test-That ('group {0} has parts' -f $group.Id) (@($group.Sections).Count -gt 0)
    foreach ($name in $group.Sections) {
        Test-That ('section {0} is in the catalog' -f $name) $catalog.ContainsKey($name)
        Test-That ('section {0} is in one group only' -f $name) (-not $placed.Contains($name))
        $placed.Add($name)
    }
}

# --- Tones: which values are shown in colour
$tones = ConvertFrom-ReportTone $ReportToneText
Test-That 'tones are there' ($tones.Count -ge 30) ('{0} fields' -f $tones.Count)
foreach ($name in @($tones.Keys)) {
    $group, $key = $name.Split('.')
    Test-That ('tone {0}: the field is in the catalog' -f $name) ($catalog.ContainsKey($group) -and $catalog[$group].Fields.ContainsKey($key))
    Test-That ('tone {0} has rules' -f $name) (@($tones[$name]).Count -gt 0)
    foreach ($rule in $tones[$name]) {
        Test-That ('tone {0}: {1} is a known tone' -f $name, $rule.Tone) ($rule.Tone -in 'good', 'warn', 'bad', 'info', 'mute', 'free', 'used')
        $valid = $true
        try { [void][regex]::new($rule.Pattern) } catch { $valid = $false }
        Test-That ('tone {0}: the pattern of {1} is a regular expression' -f $name, $rule.Tone) ($valid -and $rule.Pattern.Length -gt 0) $rule.Pattern
    }
}
$toneCases = @(
    , @('Steps', 'Status', 'OK', 'good'), @('Steps', 'Status', 'Failed', 'bad'), @('Steps', 'Status', 'Skipped', 'mute')
    , @('Disks', 'Health', 'Healthy', 'good'), @('Disks', 'Health', 'Warning', 'warn'), @('Disks', 'Health', 'Unhealthy', 'bad')
    , @('Disks', 'Status', 'OK', 'good'), @('Disks', 'Status', 'Lost Communication', 'bad'), @('Disks', 'Status', 'Degraded', 'warn')
    , @('Disks', 'Predicted', 'Yes', 'bad'), @('Volumes', 'Dirty', 'No', 'good'), @('Volumes', 'BitLocker', 'Off', 'mute')
    , @('Security', 'Defender', 'On, real-time protection on', 'good'), @('Security', 'Defender', 'On, but real-time protection is off', 'warn')
    , @('Security', 'Defender', 'Passive: another antivirus is the active one', 'info'), @('Security', 'Defender', 'Not running or not installed', 'bad')
    , @('Security', 'Firewall', 'Domain on, Private on, Public on', 'good'), @('Security', 'Firewall', 'Domain on, Private on, Public off', 'bad')
    , @('Security', 'RemoteDesktop', 'Allowed, without NLA', 'warn'), @('Security', 'RemoteDesktop', 'Allowed, sign-in before the session opens (NLA)', 'info'), @('Security', 'RemoteDesktop', 'Not allowed', 'mute')
    , @('Security', 'Smb1', 'On', 'bad'), @('Security', 'AutoLogon', 'On, for kiosk', 'warn'), @('Security', 'Vbs', 'Running: memory integrity', 'good')
    , @('System', 'Tpm', '2.0, ready', 'good'), @('System', 'Tpm', '2.0, not ready', 'warn'), @('System', 'Tpm', 'None found', 'mute')
    , @('Windows', 'Activation', 'Activated, Retail licence', 'good'), @('Windows', 'Activation', 'Not activated (notification mode)', 'bad'), @('Windows', 'Activation', 'Grace period (not genuine)', 'warn')
    , @('Windows', 'PendingRestart', 'Yes: Windows Update', 'warn'), @('UpdateHistory', 'Result', 'Succeeded with errors', 'warn'), @('UpdateHistory', 'Result', 'Failed', 'bad')
    , @('Tasks', 'Result', '0x0', 'good'), @('Tasks', 'Result', '0x41303', 'info'), @('Tasks', 'Result', '0x80070002', 'warn')
    , @('ServicesOther', 'Start', 'Automatic', 'info'), @('Users', 'Enabled', 'No', 'mute'), @('Adapters', 'Status', 'Cable unplugged', 'mute')
    , @('Volumes', 'FreePercent', '40.5%', 'free'), @('Disks', 'Wear', '3%', 'used'), @('Software', 'Name', 'Anything', ''), @('Disks', 'Health', '', '')
)
foreach ($case in $toneCases) { Test-Equal ('tone of {0}.{1} = {2}' -f $case[0], $case[1], $case[2]) $case[3] (Get-ReportTone $tones $case[0] $case[1] $case[2]) }
Test-Equal 'tone: no rules, no tone' '' (Get-ReportTone $null 'Steps' 'Status' 'OK')
Test-Equal 'number: a size is a number of bytes' (16GB) (ConvertFrom-ReportNumber ('{0:N2} GB' -f 16))
Test-Equal 'number: a terabyte size' (2TB) (ConvertFrom-ReportNumber ('{0:N2} TB' -f 2))
Test-Equal 'number: a percentage' 41 (ConvertFrom-ReportNumber '41%')
Test-Equal 'number: grouped digits' 3104 (ConvertFrom-ReportNumber ('{0:N0}' -f 3104))
Test-Equal 'number: a fraction' 40.5 (ConvertFrom-ReportNumber ('{0:N1}%' -f 40.5))
Test-That 'number: text is not a number' ($null -eq (ConvertFrom-ReportNumber 'Healthy'))
Test-That 'number: nothing is not a number' ($null -eq (ConvertFrom-ReportNumber ''))
Test-Equal 'size: terabytes' ('{0:N2} TB' -f 1.5) (Format-Size 1.5TB)
Test-Equal 'size: gigabytes' ('{0:N2} GB' -f 512) (Format-Size 512GB)
$toned = @{ Tones = $tones }
Test-Equal 'value: a state becomes a label in its colour' '<span class="pill p-good">Healthy</span>' (ConvertTo-ReportValueHtml $toned 'Disks' 'Health' 'Healthy')
Test-Equal 'value: plain text stays plain' 'a &amp; b' (ConvertTo-ReportValueHtml $toned 'Software' 'Name' 'a & b')
Test-That 'value: free space gets a bar' ((ConvertTo-ReportValueHtml $toned 'Volumes' 'FreePercent' '40.5%') -match '^40\.5%<span class="barc"><span style="width:40\.5%"></span></span>$')
Test-That 'value: little free space is marked' ((ConvertTo-ReportValueHtml $toned 'Volumes' 'FreePercent' '7%') -match 'class="barc low"' -and (ConvertTo-ReportValueHtml $toned 'Volumes' 'FreePercent' '2%') -match 'class="barc full"')
Test-That 'value: a worn disk is marked' ((ConvertTo-ReportValueHtml $toned 'Disks' 'Wear' '96%') -match 'class="barc full"' -and (ConvertTo-ReportValueHtml $toned 'Disks' 'Wear' '3%') -match 'class="barc"')

# --- Bar lists
$bars = ConvertTo-BarListHtml -Item @(@{ Name = 'A & B'; Value = 30; Text = '30' }, @{ Name = 'C'; Value = 10; Text = '10'; Class = 'fo' }, @{ Name = 'None'; Value = 0; Text = '0' })
Test-Equal 'bars: one row per item' 3 ([regex]::Matches($bars, 'class="br"').Count)
Test-Equal 'bars: nothing drawn for zero' 2 ([regex]::Matches($bars, 'class="bf').Count)
Test-That 'bars: the biggest fills the row, the others in proportion' ($bars -match 'width:96%' -and $bars -match 'width:32%')
Test-That 'bars: a bar can have its own colour' ($bars -match 'class="bf fo"' -and $bars -match 'class="bf f1"')
Test-That 'bars: names are made safe' ($bars -match 'A &amp; B' -and $bars -notmatch 'A & B')
Test-That 'bars: one series has no legend' ($bars -notmatch 'class="key"')
$bars = ConvertTo-BarListHtml -Item @(@{ Name = 'X'; Value = @(2, 3, 5); Text = '10' }) -Series 'Critical', 'Errors', 'Warnings' -Class 'fe1', 'fe2', 'fe3'
Test-Equal 'bars: a stacked bar has its parts' 3 ([regex]::Matches($bars, 'class="bf fe\d"').Count)
Test-Equal 'bars: a legend entry per series' 3 ([regex]::Matches($bars, '<i class="sq ').Count)
$bars = ConvertTo-BarListHtml -Item @(@{ Name = 'C:'; Value = 97; Text = '3% free'; Tone = 'full' }, @{ Name = 'D:'; Value = 40; Text = '60% free' }) -Max 100 -Meter
Test-That 'bars: a meter is a share of the whole on a track' ($bars -match 'class="bt m full"' -and $bars -match 'width:97%' -and $bars -match 'width:40%')
Test-Equal 'bars: nothing to draw' '' (ConvertTo-BarListHtml -Item @())
Test-Equal 'panel: nothing to frame' '' (ConvertTo-ReportPanelHtml -Title 'T' -Tip 'A description' -Body '')
Test-That 'panel: title, description and caption' ((ConvertTo-ReportPanelHtml -Title 'T' -Tip 'A description' -Caption 'C' -Body '<b>x</b>' -Size 'w2') -eq '<div class="pan w2"><h4 title="A description">T</h4><p class="cap">C</p><b>x</b></div>')

# --- Guides: complete entries, known shells, and every key the code can ask for exists
$guides = ConvertFrom-ReportGuide $ReportGuideText
$entries = @($guides.Values | Sort-Object { $_.Key } -Unique)
Test-That 'guides are there' ($entries.Count -ge 100) ('{0} entries' -f $entries.Count)
foreach ($entry in $entries) {
    Test-That ('guide {0} has a title' -f $entry.Key) ($entry.Title.Length -gt 8)
    Test-That ('guide {0} has an explanation' -f $entry.Key) ($entry.Text.Length -gt 40) $entry.Text
    Test-That ('guide {0} has steps' -f $entry.Key) ($entry.Steps.Count -gt 0)
    Test-That ('guide {0} has a known flag' -f $entry.Key) ($entry.Flag -in '', 'promote', 'benign') $entry.Flag
    foreach ($step in $entry.Steps) {
        foreach ($command in $step.Commands) {
            Test-That ('guide {0}: shell {1} is known' -f $entry.Key, $command.Shell) $ReportShells.ContainsKey($command.Shell)
            Test-That ('guide {0}: a command is one line of plain text' -f $entry.Key) ($command.Text.Trim().Length -gt 2 -and $command.Text -notmatch '[\r\n]')
        }
    }
}
$asked = New-Object System.Collections.Generic.List[string]
foreach ($name in 'Get-ProblemGuideKey', 'Get-MachineFinding') {
    foreach ($m in [regex]::Matches($source[$name], "'(p:[a-z.]+)'")) { $asked.Add($m.Groups[1].Value) }
}
foreach ($kind in @($UpdateErrorKinds.Keys) + 'Servicing', 'Agent', 'Other') { $asked.Add('p:update.' + $kind.ToLower()) }
$asked.Add('p:generic'); $asked.Add('e:generic')
foreach ($key in ($asked | Sort-Object -Unique)) {
    if ($key -eq 'p:update.') { continue }
    Test-That ('guide {0} exists' -f $key) $guides.ContainsKey($key)
}
Test-That 'an id list in a key is one key per id' ((ConvertFrom-ReportGuide "@ E:Foo:1/2/3 | | A title here`nSome text.`n- Do it").Count -eq 3)
Test-Equal 'event guide by short provider name' 'e:microsoft-windows-kernel-power:41' (Get-EventGuide $guides 'Kernel-Power' 41).Key
Test-Equal 'event guide by full provider name' 'e:microsoft-windows-kernel-power:41' (Get-EventGuide $guides 'Microsoft-Windows-Kernel-Power' 41).Key
Test-That 'no guide for an unknown event' ($null -eq (Get-EventGuide $guides 'Nobody' 1))

# --- Text helpers
Test-Equal 'html: special characters' 'a &amp; b &lt;c&gt; &quot;d&quot;' (ConvertTo-HtmlText 'a & b <c> "d"')
Test-Equal 'html: control characters go' 'ab' (ConvertTo-HtmlText ('a' + [char]0 + [char]7 + [char]0x1B + 'b'))
Test-Equal 'html: a lone surrogate goes' 'ab' (ConvertTo-HtmlText ('a' + [char]0xD83D + 'b'))
Test-Equal 'html: a surrogate pair stays' 4 (ConvertTo-HtmlText ('a' + [char]0xD83D + [char]0xDE00 + 'b')).Length
Test-Equal 'html: null' '' (ConvertTo-HtmlText $null)
Test-Equal 'js string' '"a\\b\"c\u003c\u00e9"' (ConvertTo-JsString ('a\b"c<' + [char]0xE9))
Test-Equal 'invariant number' '12.5' (Format-Invariant 12.5)
Test-Equal 'date' '2026-12-04 20:57' (Format-ReportDate ([datetime]'2026-12-04T20:57:31'))
Test-Equal 'date: none' '' (Format-ReportDate $null)
Test-Equal 'span: days' '3 d 4 h' (Format-ReportSpan ([timespan]::FromHours(76.5)))
Test-Equal 'span: minutes' '12 min' (Format-ReportSpan ([timespan]::FromMinutes(12.9)))
Test-Equal 'firmware text: a placeholder' '' (Format-FirmwareText 'To be filled by O.E.M.')
Test-Equal 'firmware text: another placeholder' '' (Format-FirmwareText ' Default string ')
Test-Equal 'firmware text: zeros' '' (Format-FirmwareText '00000000')
Test-Equal 'firmware text: a serial number' 'PF3ABCDE' (Format-FirmwareText ' PF3ABCDE ')
Test-Equal 'firmware text: spaces' 'OptiPlex 7090' (Format-FirmwareText 'OptiPlex   7090')
Test-Equal 'firmware text: null' '' (Format-FirmwareText $null)
Test-Equal 'flag: true' 'Yes' (Format-Flag $true)
Test-Equal 'flag: false, own words' 'Off' (Format-Flag $false 'On' 'Off')
Test-Equal 'flag: unknown' '' (Format-Flag $null)
Test-Equal 'prefix length: 24' 24 (ConvertTo-PrefixLength '255.255.255.0')
Test-Equal 'prefix length: 20' 20 (ConvertTo-PrefixLength '255.255.240.0')
Test-Equal 'prefix length: 32' 32 (ConvertTo-PrefixLength '255.255.255.255')
Test-Equal 'prefix length: 0' 0 (ConvertTo-PrefixLength '0.0.0.0')
Test-Equal 'prefix length: not a mask' '' (ConvertTo-PrefixLength 'abc')
Test-Equal 'device problem: a known code' 'No driver is installed for it.' (Get-DeviceProblemText 28)
Test-Equal 'device problem: an unknown code' 'Device Manager problem code 99.' (Get-DeviceProblemText 99)

# --- Ring chart slices
$items = @(
    [pscustomobject]@{ Name = 'Windows'; Bytes = 30GB }, [pscustomobject]@{ Name = 'Users'; Bytes = 25GB }
    [pscustomobject]@{ Name = 'Program Files'; Bytes = 12GB }, [pscustomobject]@{ Name = 'ProgramData'; Bytes = 8GB }
    [pscustomobject]@{ Name = 'Program Files (x86)'; Bytes = 6GB }, [pscustomobject]@{ Name = 'Win-Maint'; Bytes = 5GB }
    [pscustomobject]@{ Name = 'Temp'; Bytes = 2GB }, [pscustomobject]@{ Name = 'inetpub'; Bytes = 1GB }
    [pscustomobject]@{ Name = 'Tiny'; Bytes = 1MB }
)
$slices = @(Get-PieSlice -Item $items -Whole 100GB)
Test-Equal 'pie: classes in fixed order' 's1 s2 s3 s4 s5 s6 so sn' (($slices | ForEach-Object { $_.Class }) -join ' ')
Test-Equal 'pie: biggest first' 'Windows' $slices[0].Name
$sum = 0.0; foreach ($slice in $slices) { $sum += $slice.Share }
Test-That 'pie: the shares add up to the whole' ([Math]::Abs($sum - 1) -lt 0.0001) $sum
Test-Equal 'pie: nothing to draw' 0 @(Get-PieSlice -Item @() -Whole 0).Count
Test-Equal 'pie: no rest when the items are the whole' 's1 s2' ((Get-PieSlice -Item $items[0..1] | ForEach-Object { $_.Class }) -join ' ')
$svg = ConvertTo-PieSvg -Slice $slices -Top 'Used' -Bottom '100 GB'
Test-Equal 'pie: one path per slice' $slices.Count ([regex]::Matches($svg, '<path ').Count)
Test-That 'pie: numbers use a point' ($svg -notmatch 'd="[^"]*\d,\d')
Test-That 'pie: one full slice still draws' ((ConvertTo-PieSvg -Slice @([pscustomobject]@{ Name = 'All'; Value = 5; Class = 's1'; Share = 1 })) -match '<path ')
Test-That 'pie: a slice of a size says its size' ((ConvertTo-PieSvg -Slice @([pscustomobject]@{ Name = 'All'; Value = 5GB; Class = 's1'; Share = 1 })) -match '<title>All: [\d.,]+ GB ')
Test-That 'pie: a slice of a count says how many' ((ConvertTo-PieSvg -Slice @([pscustomobject]@{ Name = 'Warning'; Value = 5; Class = 'e3'; Share = 1 }) -Count) -match '<title>Warning: 5 \(')

# --- Timeline: days, weeks or months
$days = @{}
for ($i = 0; $i -lt 40; $i++) { $days[([datetime]'2026-10-26').AddDays($i).ToString('yyyy-MM-dd')] = @([int]($i % 9 -eq 0), ($i % 5), ($i % 7)) }
$chart = ConvertTo-TimelineSvg -Days $days
Test-Equal 'timeline: one period per day' 40 ([regex]::Matches($chart, '<g>').Count)
Test-Equal 'timeline: three layers' 'a3 a2 a1' (([regex]::Matches($chart, '<path class="(a\d)"') | ForEach-Object { $_.Groups[1].Value }) -join ' ')
Test-That 'timeline: every layer has its outline' ($chart -match 'class="ln n1"' -and $chart -match 'class="ln n2"' -and $chart -match 'class="ln n3"')
Test-That 'timeline: numbers use a point' ($chart -notmatch 'd="[^"]*\d,\d')
$buckets = Get-TimelineBucket -Days $days
Test-Equal 'timeline: days for a short period' 'day' $buckets.Unit
Test-Equal 'timeline: no day is left out' 40 @($buckets.Buckets).Count
Test-Equal 'timeline: a day keeps its counts' '1 0 0' (@($buckets.Buckets)[0].Counts -join ' ')
$one = ConvertTo-TimelineSvg -Days @{ '2026-12-01' = @(0, 3, 0) }
Test-That 'timeline: one day still draws' ($one -match '<path class="a2"' -and $one -match '3 error')
Test-That 'timeline: a layer with nothing in it has no outline' ($one -notmatch 'class="ln n1"' -and $one -notmatch 'class="ln n3"')
$days['2026-03-01'] = @(1, 0, 0)
Test-That 'timeline: weeks for a long period' ((ConvertTo-TimelineSvg -Days $days) -match 'Week of 2026-02-23')
$days['2024-01-15'] = @(0, 2, 0)
Test-That 'timeline: months for a very long period' ((ConvertTo-TimelineSvg -Days $days) -match 'Month of 2024-01-01')
Test-Equal 'timeline: nothing to draw' '' (ConvertTo-TimelineSvg -Days @{})
Test-Equal 'timeline: weeks start on Monday' 'week 2026-02-23' ('{0} {1}' -f ($b = Get-TimelineBucket -Days @{ '2026-03-01' = @(1, 0, 0); '2026-12-01' = @(0, 1, 0) }).Unit, @($b.Buckets)[0].Start.ToString('yyyy-MM-dd'))
Test-That 'timeline: no buckets for no days' ($null -eq (Get-TimelineBucket -Days @{}))
foreach ($case in @(@(0, 1), @(1, 1), @(2, 2), @(3, 4), @(7, 8), @(10, 10), @(11, 20), @(37, 40), @(450, 600), @(1000, 1000), @(1001, 2000))) {
    Test-Equal ('chart scale for {0}' -f $case[0]) $case[1] (Get-ChartScale $case[0])
}

# --- Columns
$columns = ConvertTo-ColumnSvg -Label 'Jan', 'Feb', "Mar`n2026" -Value @(3, 1), @(0, 0), @(5, 0) -Series 'Installed', 'Failed' -Class 'f1', 'fe1' -Name 'Updates'
Test-Equal 'columns: one place per label' 3 ([regex]::Matches($columns, '<g>').Count)
Test-Equal 'columns: the top part of a column is rounded' 2 ([regex]::Matches($columns, '<path class="').Count)
Test-That 'columns: the part under it is square' ($columns -match '<rect class="f1"')
Test-That 'columns: a place says its numbers' ($columns -match '<title>Jan: 3 installed, 1 failed</title>' -and $columns -match '<title>Mar 2026: 5 installed, 0 failed</title>')
Test-That 'columns: a label can have two lines' ($columns -match '>Mar</text>' -and $columns -match '>2026</text>')
Test-That 'columns: numbers use a point' ($columns -notmatch 'd="[^"]*\d,\d')
Test-Equal 'columns: nothing to draw' '' (ConvertTo-ColumnSvg -Label 'Jan', 'Feb' -Value @(0), @(0))

# --- The log: a transcript becomes one part per step
$tl = [string][char]0x250C; $tr = [string][char]0x2510; $bl = [string][char]0x2514; $br = [string][char]0x2518
$hz = [string][char]0x2500; $vt = [string][char]0x2502; $ml = [string][char]0x251C; $mr = [string][char]0x2524
function New-TestBox {
    param([string]$Title, [string[]]$Messages = @())
    $width = $Title.Length
    foreach ($m in $Messages) { if ($m.Length -gt $width) { $width = $m.Length } }
    $pad = ' ' * 20
    $pad + $tl + ($hz * ($width + 2)) + $tr
    $pad + $vt + ' ' + $Title.PadRight($width) + ' ' + $vt
    if ($Messages.Count -gt 0) { $pad + $ml + ($hz * ($width + 2)) + $mr }
    foreach ($m in $Messages) { $pad + $vt + ' ' + $m.PadRight($width) + ' ' + $vt }
    $pad + $bl + ($hz * ($width + 2)) + $br
}
$stepNames = 'Component store repair', 'Volume check', 'Cleanup', 'Windows Update', 'Disk Cleanup', 'Report'
$stars = '*' * 22
$transcript = @(
    (([string][char]0xFEFF) + $stars), 'Windows PowerShell transcript start', 'Start time: 20261204205712', 'Username: LAB-PC\Dana', 'Machine: LAB-PC (Microsoft Windows NT 10.0.26300.0)', $stars
    'Transcript started, output file is C:\Win-Maint\Logs\2026-12-04_2057\Win-Maint.log'
    (New-TestBox 'WIN-MAINT' @('Version 2026.12.05.3'))
    (New-TestBox 'SYSTEM DETECTION' @('Machine: LAB-PC', 'System:  Windows 11 26H2, build 26300.7309, x64'))
    '', '', '', ''
    (New-TestBox 'COMPONENT STORE REPAIR')
    '  Repair image: C:\Win-Maint\W11-26H2.esd (from the work folder)'
    '  > DISM /Online /Cleanup-Image /RestoreHealth /Source:esd:C:\Win-Maint\W11-26H2.esd:6 /LimitAccess'
    'Deployment Image Servicing and Management tool', 'Version: 10.0.26100.5074', '', 'Error: 0x800f081f', '', 'The source files could not be found.'
    'PS>TerminatingError(): "Something internal"'
    (New-TestBox '! WARNING' @('DISM could not repair everything from the work folder (exit code 0x800F081F).'))
    '  Windows Resource Protection did not find any integrity violations.'
    (New-TestBox 'VOLUME CHECK')
    '  C: is in use: it will be checked at the next restart, before Windows starts.'
    'What if: Performing the operation "Check at restart" on target "C:".'
    (New-TestBox 'CLEANUP')
    '  Freed 1.84 GB'
    'WARNING: Some files were in use and stay.'
    (New-TestBox 'WINDOWS UPDATE')
    '  Installed: 2026-12 Cumulative Update for Windows 11 (KB5072033)'
    (New-TestBox 'X ERROR' @('Windows Update failed: The service did not answer.'))
    '  Disk Cleanup: switched off'
    (New-TestBox 'REPORT')
    '  Inventory: 31 groups'
    ''
    (New-TestBox 'JOB SUMMARY' @('Machine: LAB-PC', 'Run:     2026-12-04 20:57 to 21:41 (44 min)'))
    '  Component store repair     Warning   18.4 min  DISM could not repair everything'
    '  Volume check               OK         1.2 min  '
    '  Windows Update             Failed     9.5 min  The service did not answer.'
    '  Disk Cleanup               Skipped      0 min  switched off'
    ''
    '  Disk usage'
    '  C:     237.5 GB  free     96.3 GB (40.5%)  change +2.1 GB'
    (New-TestBox (([string][char]0x221A) + ' SUCCESS') @("DAVID'S SCRIPT HAS EXECUTED SUCCESSFULLY!"))
    $stars, 'Windows PowerShell transcript end', 'End time: 20261204214102', $stars
) | ForEach-Object { $_ }
$marks = @{
    'C: is in use: it will be checked at the next restart, before Windows starts.' = 'Yellow'
    'Disk Cleanup: switched off'                                                    = 'DarkGray'
    'Freed 1.84 GB'                                                                 = 'Green'
}
$log = @(ConvertFrom-RunTranscript -Line $transcript -StepName $stepNames -Mark $marks)
Test-Equal 'log: the parts' 'Start|Component store repair|Volume check|Cleanup|Windows Update|Report|Summary' (($log | ForEach-Object { $_.Title }) -join '|')
$all = ($log | ForEach-Object { $_.Lines } | ForEach-Object { $_.Text }) -join "`n"
Test-That 'log: the transcript header is gone' ($all -notmatch 'Username|transcript start|Start time|End time|\*{10}')
Test-That 'log: the title banner is gone' ($all -cnotmatch 'WIN-MAINT|Version 2026')
Test-That 'log: no box drawing characters are left' ($all -notmatch '[\u2500-\u257F]')
Test-That 'log: internal error lines are gone' ($all -notmatch 'TerminatingError')
$part = @{}; foreach ($section in $log) { $part[$section.Title] = $section }
Test-Equal 'log: a box keeps its lines' 'Machine: LAB-PC' ($part['Start'].Lines | Where-Object { $_.Text -eq 'SYSTEM DETECTION' }).Box[0]
Test-Equal 'log: a warning box is marked' 'warn' ($part['Component store repair'].Lines | Where-Object { $_.Text -eq '! WARNING' }).Class
Test-Equal 'log: an error box is marked' 'bad' ($part['Windows Update'].Lines | Where-Object { $_.Text -eq 'X ERROR' }).Class
Test-Equal 'log: a command line is dimmed' 'dim' ($part['Component store repair'].Lines | Where-Object { $_.Text -match '^\s+> DISM' }).Class
Test-Equal 'log: an Error: line is marked' 'bad' ($part['Component store repair'].Lines | Where-Object { $_.Text -eq 'Error: 0x800f081f' }).Class
Test-Equal 'log: a coloured line keeps its colour' 'warn' ($part['Volume check'].Lines | Where-Object { $_.Text -match 'is in use' }).Class
Test-Equal 'log: a What if line is marked' 'what' ($part['Volume check'].Lines | Where-Object { $_.Text -match '^What if' }).Class
Test-Equal 'log: a WARNING: line is marked' 'warn' ($part['Cleanup'].Lines | Where-Object { $_.Text -match '^WARNING' }).Class
Test-Equal 'log: summary lines take the colour of their status' 'warn|good|bad|dim' ((($part['Summary'].Lines | Where-Object { $_.Text -match ' min\b' -and $_.Text -notmatch '^Run' }) | ForEach-Object { $_.Class }) -join '|')
Test-That 'log: runs of blank lines are one' (-not ($all -match "`n`n`n"))
Test-Equal 'log: an empty transcript' 0 @(ConvertFrom-RunTranscript -Line @() -StepName @()).Count

# --- Which guide explains a problem
$keyCases = @(
    , @('Component store repair', 'DISM could not repair everything from the work folder (exit code 0x800F081F).', 'p:dism.sourcemissing')
    , @('Component store repair', 'DISM failed (exit code 0x800F0906).', 'p:dism.sourcedownload')
    , @('Component store repair', 'exit code 0x800F0954', 'p:dism.wsus')
    , @('Component store repair', 'exit code 0x80073712', 'p:dism.storecorrupt')
    , @('Component store repair', 'A restart is already pending; DISM may not be able to repair until after it.', 'p:repair.pending')
    , @('Component store repair', 'Not enough free space for W11.esd: need 4.2 GB, have 1.0 GB.', 'p:image.space')
    , @('Component store repair', 'W11-26H2.iso in the share does not fit this machine. Upload the right ISO under that name.', 'p:image.misfit')
    , @('Component store repair', 'The download failed: the connection was closed.', 'p:image.download')
    , @('Component store repair', 'SFC found files it could not repair', 'p:sfc.unrepaired')
    , @('Component store repair', 'Something else', 'p:step.repair')
    , @('Windows Update', 'Windows Update cannot work: the service wuauserv is missing', 'p:update.broken')
    , @('Windows Update', '1 failed (0x80072EE2)', 'p:update.network')
    , @('Windows Update', '1 failed (0x80070070)', 'p:update.diskspace')
    , @('Windows Update', '2 failed (0x80240022)', 'p:update.agent')
    , @('Windows Update', 'did not finish', 'p:step.update')
    , @('Volume check', 'E: could not be checked', 'p:volume.notchecked')
    , @('Volume check', 'F: has errors', 'p:volume.errors')
    , @('Volume check', 'something', 'p:step.volume')
    , @('Cleanup', 'x', 'p:step.cleanup')
    , @('Disk Cleanup', 'cleanmgr still running after 60 minutes; stopped', 'p:step.cleanmgr')
    , @('Report', 'x', 'p:step.report')
    , @('A new step', 'x', 'p:step.other')
)
foreach ($case in $keyCases) {
    $key = Get-ProblemGuideKey -Step $case[0] -Text $case[1]
    Test-Equal ('guide key: {0}: {1}' -f $case[0], $case[1]) $case[2] $key
    Test-That ('guide key {0} has a guide' -f $key) $guides.ContainsKey($key)
}

# --- Findings about the machine
$healthy = @{
    Volumes = @(@{ Drive = 'C:'; Size = 237GB; Free = 96GB; Dirty = $false }); Disks = @(@{ Name = 'NVMe'; Health = 'Healthy'; Predict = $false; Wear = 3; Temperature = 38; ReadErrors = 0; WriteErrors = 0 })
    PendingRestart = @(); ProblemDevices = @(); DefenderRealtime = $true; SignatureAgeDays = 1; OtherAntivirus = @(); FirewallOff = @(); Activated = $true
    UptimeDays = 2; MemoryPercent = 41; LastUpdateDays = 9; UacOn = $true; Smb1 = $false; AutoLogon = ''; SecureBoot = $true; Firmware = 'UEFI'
    StoppedServices = @(); Portable = $false; BitLockerSystem = $false; TimeSource = 'time.windows.com'
}
Test-Equal 'findings: a healthy machine has none' 0 @(Get-MachineFinding -Facts $healthy).Count
Test-Equal 'findings: no facts, no findings' 0 @(Get-MachineFinding -Facts $null).Count
$sick = @{
    Volumes = @(@{ Drive = 'C:'; Size = 237GB; Free = 6GB; Dirty = $true }, @{ Drive = 'D:'; Size = 500GB; Free = 40GB; Dirty = $false })
    Disks = @(@{ Name = 'Old SSD'; Health = 'Warning'; Predict = $true; Wear = 96; Temperature = 64; ReadErrors = 3; WriteErrors = 0 })
    PendingRestart = @('Windows Update'); ProblemDevices = @(@{ Name = 'Unknown USB device'; Code = 43; Meaning = 'The device reported a problem.' }, @{ Name = 'Disabled thing'; Code = 22; Meaning = 'Disabled' })
    DefenderRealtime = $false; OtherAntivirus = @(); FirewallOff = @('Public'); Activated = $false; ActivationText = 'Notification'
    UptimeDays = 63; MemoryPercent = 94; BatteryHealth = 41; LastUpdateDays = 120; UacOn = $false; Smb1 = $true; AutoLogon = 'kiosk'
    SecureBoot = $false; Firmware = 'UEFI'; StoppedServices = @('Spooler'); Portable = $true; BitLockerSystem = $false; TimeSource = 'Local CMOS Clock'
}
$findings = @(Get-MachineFinding -Facts $sick)
$found = ($findings | ForEach-Object { $_.Guide } | Sort-Object -Unique) -join ' '
foreach ($key in 'p:find.diskspace', 'p:find.dirty', 'p:find.diskhealth', 'p:find.restart', 'p:find.device', 'p:find.defender', 'p:find.firewall', 'p:find.activation',
    'p:find.uptime', 'p:find.memory', 'p:find.battery', 'p:find.updatesold', 'p:find.uac', 'p:find.smb1', 'p:find.autologon', 'p:find.secureboot', 'p:find.services', 'p:find.bitlocker', 'p:find.timesource') {
    Test-That ('findings: {0} is found' -f $key) ($found -match [regex]::Escape($key))
}
Test-Equal 'findings: an almost full drive is critical' 'Critical' ($findings | Where-Object { $_.Title -match 'C: is almost full' }).Severity
Test-Equal 'findings: a low drive is a warning' 'Warning' ($findings | Where-Object { $_.Title -match 'D: is low' }).Severity
Test-Equal 'findings: a disabled device is not a problem' 1 @($findings | Where-Object { $_.Guide -eq 'p:find.device' }).Count
Test-Equal 'findings: a restart that is about to happen is not reported' 0 @(Get-MachineFinding -Facts $sick -WillRestart $true | Where-Object { $_.Guide -in 'p:find.restart', 'p:find.uptime' }).Count
$other = $sick.Clone(); $other.OtherAntivirus = @('Some Antivirus')
Test-Equal 'findings: Defender off beside another antivirus is fine' 0 @(Get-MachineFinding -Facts $other | Where-Object { $_.Guide -eq 'p:find.defender' }).Count

# --- The problem list
$steps = @(
    [pscustomobject]@{ Step = 'Component store repair'; Status = 'Warning'; Minutes = 18.4; Note = 'DISM could not repair everything' }
    [pscustomobject]@{ Step = 'Volume check'; Status = 'OK'; Minutes = 1.2; Note = '' }
    [pscustomobject]@{ Step = 'Cleanup'; Status = 'OK'; Minutes = 3.1; Note = 'freed 1.84 GB' }
    [pscustomobject]@{ Step = 'Windows Update'; Status = 'Failed'; Minutes = 9.5; Note = 'The service did not answer.' }
    [pscustomobject]@{ Step = 'Disk Cleanup'; Status = 'Skipped'; Minutes = 0; Note = 'switched off' }
    [pscustomobject]@{ Step = 'Report'; Status = 'OK'; Minutes = 2.6; Note = '' }
)
$raised = @(
    [pscustomobject]@{ Severity = 'Warning'; Step = 'Component store repair'; Text = 'DISM could not repair everything from the work folder (exit code 0x800F081F).' }
    [pscustomobject]@{ Severity = 'Warning'; Step = 'Component store repair'; Text = 'DISM could not repair everything from the work folder (exit code 0x800F081F).' }
)
$now = [datetime]'2026-12-04T21:41:00'
$groups = @(
    [pscustomobject]@{ Provider = 'Microsoft-Windows-Kernel-Power'; Id = 41; Level = 1; Log = 'System'; Count = 3; First = $now.AddDays(-20); Last = $now.AddDays(-2); Message = 'The system has rebooted without cleanly shutting down first. This error could be caused if the system stopped responding, crashed, or lost power unexpectedly.' }
    [pscustomobject]@{ Provider = 'disk'; Id = 153; Level = 3; Log = 'System'; Count = 14; First = $now.AddDays(-40); Last = $now.AddDays(-1); Message = 'The IO operation at logical block address 0x1a2b3c for Disk 0 (PDO name: \Device\00000031) was retried.' }
    [pscustomobject]@{ Provider = 'Service Control Manager'; Id = 7031; Level = 2; Log = 'System'; Count = 6; First = $now.AddDays(-33); Last = $now.AddDays(-4); Message = 'The Print Spooler service terminated unexpectedly. It has done this 2 time(s). The following corrective action will be taken in 60000 milliseconds: Restart the service.' }
    [pscustomobject]@{ Provider = 'Microsoft-Windows-DistributedCOM'; Id = 10016; Level = 3; Log = 'System'; Count = 212; First = $now.AddDays(-44); Last = $now.AddHours(-3); Message = 'The application-specific permission settings do not grant Local Activation permission for the COM Server application with CLSID {2593F8B9-4EAF-457C-B68A-50F6B8EA6B54} to the user LAB-PC\Dana SID (S-1-5-21-1111111111-2222222222-3333333333-1001) from address LocalHost.' }
    [pscustomobject]@{ Provider = 'Application Error'; Id = 1000; Level = 2; Log = 'Application'; Count = 9; First = $now.AddDays(-30); Last = $now.AddDays(-6); Message = "Faulting application name: Contoso.Sync.exe, version: 4.2.1.0`nFaulting module name: KERNELBASE.dll`nException code: 0xe0434352`nFaulting application path: C:\Users\Dana\AppData\Local\Contoso\Contoso.Sync.exe" }
    [pscustomobject]@{ Provider = 'Contoso Agent'; Id = 5001; Level = 3; Log = 'Application'; Count = 2; First = $now.AddDays(-12); Last = $now.AddDays(-12); Message = 'The agent could not reach its server at 10.20.30.40.' }
    [pscustomobject]@{ Provider = 'Microsoft-Windows-Kernel-Power'; Id = 41; Level = 1; Log = 'Archive'; Count = 1; First = $now.AddDays(-90); Last = $now.AddDays(-90); Message = 'Old one' }
)
$problems = @(Get-ReportProblem -Steps $steps -Raised $raised -Findings $findings -EventGroups $groups -Guides $guides -Now $now)
$repair = @($problems | Where-Object { $_.Step -eq 'Component store repair' })
Test-Equal 'problems: one card for a step warning and the warning raised in it' 1 $repair.Count
Test-Equal 'problems: the card is about the cause' 'p:dism.sourcemissing' $repair[0].Guide
Test-Equal 'problems: the card says how the step ended' 'Step: Component store repair (warning)' $repair[0].Where
Test-Equal 'problems: the same text is listed once' 2 @($repair[0].Details).Count
$update = @($problems | Where-Object { $_.Step -eq 'Windows Update' })
Test-Equal 'problems: a failed step is an error' 'Error' $update[0].Severity
Test-Equal 'problems: a failed step is named' 'Windows Update failed' $update[0].Title
Test-Equal 'problems: most serious first' 'Critical' $problems[0].Severity
$rank = @{ Critical = 0; Error = 1; Warning = 2; Note = 3 }
$sorted = $true; for ($i = 1; $i -lt $problems.Count; $i++) { if ($rank[$problems[$i].Severity] -lt $rank[$problems[$i - 1].Severity]) { $sorted = $false } }
Test-That 'problems: sorted by severity' $sorted
Test-Equal 'problems: a serious event of the last 30 days is listed' 1 @($problems | Where-Object { $_.Where -match 'Kernel-Power 41' }).Count
Test-Equal 'problems: an event that is not marked serious is not' 0 @($problems | Where-Object { $_.Where -match 'DistributedCOM' }).Count
Test-Equal 'problems: none on a clean run' 0 @(Get-ReportProblem -Steps $steps[1, 2, 4, 5] -Guides $guides -Now $now).Count
$twins = @(
    [pscustomobject]@{ Provider = 'disk'; Id = 51; Level = 3; Log = 'System'; Count = 2; First = $now.AddDays(-3); Last = $now.AddDays(-1); Message = 'An error was detected on device \Device\Harddisk0\DR0 during a paging operation.' }
    [pscustomobject]@{ Provider = 'disk'; Id = 11; Level = 2; Log = 'System'; Count = 20; First = $now.AddDays(-3); Last = $now.AddDays(-2); Message = 'The driver detected a controller error on \Device\Harddisk0\DR0.' }
)
$shared = @(Get-ReportProblem -EventGroups $twins -Guides $guides -Now $now)
Test-Equal 'problems: two kinds of event with one explanation share a card' 1 $shared.Count
Test-Equal 'problems: the shared card takes the more serious level' 'Error' $shared[0].Severity
Test-That 'problems: the shared card names both events' ($shared[0].Where -match 'disk 51' -and $shared[0].Where -match 'disk 11') $shared[0].Where
Test-Equal 'problems: the shared card tells of both' 4 @($shared[0].Details).Count

# --- The page
function Get-SampleReport {
    $inventory = @{
        Fields = @{
            System   = [ordered]@{ Name = 'LAB-PC'; Membership = 'Workgroup WORKGROUP'; Manufacturer = 'Contoso'; Model = 'Workstation 5000'; Serial = 'ABC1234'; Firmware = 'UEFI'; SecureBoot = 'On'; Tpm = '2.0, ready' }
            Windows  = [ordered]@{ Caption = 'Windows 11 Pro'; Release = '26H2'; Build = '26300.7309'; Architecture = 'x64'; Installed = '2025-02-11 09:14'; LastBoot = '2026-12-02 07:30'; Uptime = '2 d 14 h'; Activation = 'Activated'; PendingRestart = 'No' }
            Memory   = [ordered]@{ Installed = '32.00 GB'; Free = '18.70 GB'; InUse = '41%'; Slots = '2 of 4 used'; Commit = '31.10 GB of 36.80 GB' }
            Network  = [ordered]@{ HostName = 'LAB-PC'; DnsDomain = 'lab.example'; Profiles = 'Ethernet: Private' }
            Security = [ordered]@{ Defender = 'On, real-time protection on'; Signatures = '2026-12-04 (0 days old)'; Tamper = 'On'; Firewall = 'Domain on, Private on, Public off'; Uac = 'On'; RemoteDesktop = 'Allowed, without NLA'; BitLocker = 'On'; Smb1 = 'Off'; AutoLogon = 'Off'; Admins = 'Administrator, Dana' }
            Updates  = [ordered]@{ Source = 'Windows Update'; LastInstall = '2026-11-26'; Hotfixes = '14'; Repaired = 'No' }
            Power    = [ordered]@{ Plan = 'Balanced'; Hibernate = 'On'; FastStartup = 'On' }
            Performance = [ordered]@{ Cpu = '7%'; Memory = '41%'; Processes = '212'; Threads = '3,104'; Handles = '98,221' }
            Services = [ordered]@{ Running = '118'; Stopped = '171'; AutoStopped = '3' }
        }
        Tables = @{
            Processors    = @([ordered]@{ Name = 'Contoso Core 9000'; Maker = 'Contoso'; Cores = '12'; Threads = '24'; Speed = '3,600 MHz'; Load = '7%' })
            MemoryModules = @([ordered]@{ Slot = 'DIMM A1'; Size = '16.00 GB'; Type = 'DDR5'; Speed = '5,600 MHz' }, [ordered]@{ Slot = 'DIMM B1'; Size = '16.00 GB'; Type = 'DDR5'; Speed = '5,600 MHz' })
            Disks         = @([ordered]@{ Number = '0'; Model = 'Contoso NVMe 256'; Media = 'SSD'; Bus = 'NVMe'; Size = '238.47 GB'; Health = 'Healthy'; Temperature = '38 C'; Wear = '3%' })
            Volumes       = @([ordered]@{ Drive = 'C:'; Label = 'Windows'; FileSystem = 'NTFS'; Size = '237.50 GB'; Used = '141.20 GB'; Free = '96.30 GB'; FreePercent = '40.5%'; BitLocker = 'On' })
            Adapters      = @([ordered]@{ Name = 'Ethernet'; Device = 'Contoso Gigabit'; Status = 'Up'; Speed = '1 Gbps'; Mac = '00-11-22-33-44-55'; IPv4 = '192.168.10.24/24'; Gateway = '192.168.10.1'; Dns = '192.168.10.1'; Dhcp = 'Yes' })
            Software      = @(1..30 | ForEach-Object { [ordered]@{ Name = ('Program {0:00}' -f $_); Version = ('{0}.0.{1}' -f ($_ % 5 + 1), $_ * 7); Publisher = $(if ($_ % 13 -eq 0) { '' } else { ('Contoso', 'Fabrikam', 'Northwind', 'Adatum', 'Litware', 'Tailspin', 'Wingtip', 'Proseware', 'Lucerne', 'Woodgrove', 'Fourth Coffee')[($_ * 7) % 11] }); Installed = '2026-0{0}-1{1}' -f ($_ % 9 + 1), ($_ % 9); Size = ('{0:N1} MB' -f ($_ * 13.7)) } })
            Hotfixes      = @([ordered]@{ Id = 'KB5072033'; Kind = 'Security Update'; Installed = '2026-11-26'; By = 'NT AUTHORITY\SYSTEM' })
            UpdateHistory = @(0..27 | ForEach-Object { [ordered]@{ Date = $now.AddDays(-13 * $_ - 3).ToString('yyyy-MM-dd HH:mm'); Title = ('2026 Cumulative Update {0:00} (KB50{1})' -f $_, (70000 + 37 * $_)); Result = $(if ($_ % 9 -eq 4) { 'Failed' } elseif ($_ % 11 -eq 7) { 'Succeeded with errors' } else { 'Succeeded' }); Code = $(if ($_ % 9 -eq 4) { '0x80240022' } else { '' }) } })
            Processes     = @(1..12 | ForEach-Object { [ordered]@{ Name = ('process{0:00}.exe' -f $_); Id = [string](1000 + 44 * $_); Memory = ('{0:N1} MB' -f (2100 / $_)); Cpu = ('{0:N0} s' -f (900 / $_)); Company = $(if ($_ % 2) { 'Contoso' } else { '' }) } })
            ServicesStopped = @([ordered]@{ Name = 'ContosoSync'; Title = 'Contoso Sync'; State = 'Stopped'; ExitCode = '1067'; Account = 'LocalSystem'; OnDemand = 'No' }, [ordered]@{ Name = 'edgeupdate'; Title = 'Edge Update'; State = 'Stopped'; ExitCode = '0'; Account = 'LocalSystem'; OnDemand = 'Yes' })
            ServicesOther = @(1..9 | ForEach-Object { [ordered]@{ Name = ('Svc{0}' -f $_); Title = ('Contoso service {0}' -f $_); State = ('Running', 'Stopped', 'Paused')[$_ % 3]; Start = ('Automatic', 'Manual', 'Disabled')[$_ % 3]; Account = 'LocalSystem'; Path = ('C:\Program Files\Contoso\svc{0}.exe' -f $_) } })
            Users         = @([ordered]@{ Name = 'Administrator'; Enabled = 'No'; LastLogon = '' }, [ordered]@{ Name = 'Dana'; Enabled = 'Yes'; LastLogon = '2026-12-04 07:31' })
            Tasks         = @(1..6 | ForEach-Object { [ordered]@{ Name = ('Contoso task {0}' -f $_); Path = '\Contoso\'; State = ('Ready', 'Disabled', 'Running')[$_ % 3]; LastRun = '2026-12-03 02:00'; Result = ('0x0', '0x1', '0x41303')[$_ % 3] } })
        }
    }
    $folders = @(
        [pscustomobject]@{ Name = 'Windows'; Bytes = 38.2GB; Files = 281440 }, [pscustomobject]@{ Name = 'Users'; Bytes = 52.9GB; Files = 190233 }
        [pscustomobject]@{ Name = 'Program Files'; Bytes = 19.4GB; Files = 88012 }, [pscustomobject]@{ Name = 'ProgramData'; Bytes = 9.1GB; Files = 21870 }
        [pscustomobject]@{ Name = 'Program Files (x86)'; Bytes = 6.6GB; Files = 30111 }, [pscustomobject]@{ Name = 'Win-Maint'; Bytes = 4.9GB; Files = 61 }
        [pscustomobject]@{ Name = 'Temp'; Bytes = 2.2GB; Files = 1404 }, [pscustomobject]@{ Name = 'inetpub'; Bytes = 0.6GB; Files = 310 }
        [pscustomobject]@{ Name = '(files in the root folder)'; Bytes = 5.2GB; Files = 4; Partial = $false }
    )
    $subfolders = @(
        [pscustomobject]@{ Path = 'C:\Users\Dana'; Bytes = 44.1GB; Files = 150210 }, [pscustomobject]@{ Path = 'C:\Windows\WinSxS'; Bytes = 14.3GB; Files = 120988 }
        [pscustomobject]@{ Path = 'C:\Windows\System32'; Bytes = 9.8GB; Files = 60114 }, [pscustomobject]@{ Path = 'C:\Program Files\Contoso'; Bytes = 8.7GB; Files = 30120 }
    )
    $profiles = @([pscustomobject]@{ Name = 'Dana'; Bytes = 44.1GB }, [pscustomobject]@{ Name = 'Administrator'; Bytes = 6.3GB }, [pscustomobject]@{ Name = 'Public'; Bytes = 2.5GB })
    $days = @{}
    for ($i = 0; $i -lt 45; $i++) { $days[$now.AddDays(-$i).ToString('yyyy-MM-dd')] = @([int](($i % 13) -eq 2), (($i * 7) % 5), (($i * 11) % 9)) }
    $missing = New-Object System.Collections.Generic.List[string]
    return @{
        Catalog = $catalog; Guides = $guides; Tones = $tones; Missing = $missing
        Computer = 'LAB-PC'; System = 'Windows 11 Pro 26H2, build 26300.7309, x64'
        Started = [datetime]'2026-12-04T20:57:12'; Ended = $now; Preview = $false; Interface = 'Window'; User = 'LAB-PC\Dana'
        Options = '-SkipCleanMgr'; Version = '2026.12.05.3'; WorkFolder = 'C:\Win-Maint'; LogFolder = 'C:\Win-Maint\Logs\2026-12-04_2057'
        WillRestart = $true; RestartText = 'In 30 seconds, by the window'
        Steps = $steps; Problems = $problems
        Notices = @([pscustomobject]@{ Step = 'Volume check'; Text = 'C: is in use: it will be checked at the next restart, before Windows starts.' })
        DiskBefore = @([pscustomobject]@{ Drive = 'C:'; SizeGB = 237.5; FreeGB = 94.2 }, [pscustomobject]@{ Drive = 'E:'; SizeGB = 500.0; FreeGB = 21.0 })
        DiskAfter = @([pscustomobject]@{ Drive = 'C:'; SizeGB = 237.5; FreeGB = 96.3 }, [pscustomobject]@{ Drive = 'E:'; SizeGB = 500.0; FreeGB = 21.0 })
        Files = @(@{ Name = 'dism.log'; Href = 'dism.log'; Size = '1.2 MB' }, @{ Name = 'EventLogs'; Href = 'EventLogs/'; Size = '96 files' })
        DiskUse = @(
            @{ Drive = 'C:'; Label = 'Windows'; FileSystem = 'NTFS'; Size = 237.5GB; Free = 96.3GB; Folders = $folders; Subfolders = $subfolders; Profiles = $profiles; Notes = @('3 folders could not be read.') }
            @{ Drive = 'E:'; Label = 'Data'; FileSystem = 'NTFS'; Size = 500GB; Free = 21GB; Folders = @([pscustomobject]@{ Name = 'Backups'; Bytes = 470GB; Files = 812; Partial = $true }); Subfolders = @(); Profiles = @(); Notes = @() }
        )
        Inventory = $inventory
        Events = @{
            Groups = $groups; Counts = @{ Critical = 4; Error = 15; Warning = 228 }; Days = $days; More = 12; FilesRead = 41
            First = $now.AddDays(-90); Last = $now.AddHours(-3)
            Sources = @([ordered]@{ Source = 'Live logs'; Files = '9'; Events = '61'; From = '2026-12-04'; To = '2026-12-04' }, [ordered]@{ Source = 'Win-Maint archive 2026-12-04_1807'; Files = '32'; Events = '186'; From = '2026-09-05'; To = '2026-12-04' })
            Notes = @('The Security log was read for failed sign-ins and lockouts only.')
        }
        Log = $log; Notes = @('Battery: this machine has none.')
        Scrub = @(@('LAB-PC', 'COMPUTER'), @('Dana', 'user'))
    }
}
function Read-Page {
    param([string]$Html)
    $settings = New-Object System.Xml.XmlReaderSettings
    $settings.DtdProcessing = [System.Xml.DtdProcessing]::Ignore
    $settings.XmlResolver = $null
    $reader = [System.Xml.XmlReader]::Create((New-Object System.IO.StringReader($Html)), $settings)
    $doc = New-Object System.Xml.XmlDocument
    $doc.PreserveWhitespace = $true
    try { $doc.Load($reader) } finally { $reader.Close() }
    return $doc
}
function Test-Page {
    param([string]$Name, [string]$Html, $Report, [switch]$Ascii)
    # The page goes to $script:page: what this function writes is the test's output
    $script:page = $null
    $doc = $null
    try { $doc = Read-Page $Html } catch { Test-That ('{0}: the page is well-formed' -f $Name) $false $_.Exception.Message; return }
    Test-That ('{0}: the page is well-formed' -f $Name) $true
    if ($Ascii) { Test-That ('{0}: the page itself is plain ASCII' -f $Name) ($Html -notmatch '[^\x09\x0A\x0D\x20-\x7E]') }
    Test-That ('{0}: no object printed by its type name' -f $Name) (($Html -replace '(?s)<code>.*?</code>', '') -notmatch 'System\.(Object|Collections|Management)|@\{')
    Test-Equal ('{0}: every field of the page is in the catalog' -f $Name) '' ($Report.Missing -join ', ')
    $bare = @($doc.SelectNodes('//dl[@class="f"]/div[not(@title) or string-length(@title) < 10]'))
    Test-Equal ('{0}: every field has its description' -f $Name) 0 $bare.Count
    $bare = @($doc.SelectNodes('//th[not(@title) or string-length(@title) < 10]'))
    Test-Equal ('{0}: every column has its description' -f $Name) 0 $bare.Count
    $bare = @($doc.SelectNodes('//div[contains(concat(" ",@class," ")," tile ")][not(@title) or string-length(@title) < 10]'))
    Test-Equal ('{0}: every tile has its description' -f $Name) 0 $bare.Count
    Test-That ('{0}: the tiles are there' -f $Name) (@($doc.SelectNodes('//div[contains(concat(" ",@class," ")," tile ")]')).Count -ge 6)
    $bare = @($doc.SelectNodes('//div[contains(concat(" ",@class," ")," pan ")]/h4[not(@title) or string-length(@title) < 10]')) + @($doc.SelectNodes('//div[@class="ck"][not(@title) or string-length(@title) < 10]')) + @($doc.SelectNodes('//div[@class="tabs"]/a[not(@title) or string-length(@title) < 10]'))
    Test-Equal ('{0}: every chart, every line of a list and every tab has its description' -f $Name) 0 $bare.Count
    $bare = @($doc.SelectNodes('//div[@class="evh"]/span[not(@title)]')) + @($doc.SelectNodes('//section[@id="machine"]//h3[not(@title)]')) + @($doc.SelectNodes('//section[@id="machine"]//summary[not(@title)]'))
    Test-Equal ('{0}: every heading of the machine and event lists has its description' -f $Name) 0 $bare.Count
    $bare = @($doc.SelectNodes('//h4[not(@title)]')) + @($doc.SelectNodes('//button[not(@title)]')) + @($doc.SelectNodes('//input[not(@title) and not(parent::label[@title])]')) + @($doc.SelectNodes('//select[not(@title)]')) + @($doc.SelectNodes('//span[@class="sh"][not(@title)]'))
    Test-Equal ('{0}: every card heading, button and box has its description' -f $Name) 0 $bare.Count
    $ids = @($doc.SelectNodes('//*[@id]') | ForEach-Object { $_.GetAttribute('id') })
    Test-Equal ('{0}: ids are unique' -f $Name) $ids.Count @($ids | Sort-Object -Unique).Count
    foreach ($id in 'summary', 'problems', 'disk', 'machine', 'history', 'log') { Test-That ('{0}: section {1}' -f $Name, $id) ($ids -contains $id) }
    foreach ($link in @($doc.SelectNodes('//nav//a'))) { Test-That ('{0}: {1} leads somewhere' -f $Name, $link.GetAttribute('href')) ($ids -contains $link.GetAttribute('href').TrimStart('#')) }
    foreach ($box in @($doc.SelectNodes('//input[@data-t]'))) { Test-That ('{0}: filter box {1} has its table' -f $Name, $box.GetAttribute('data-t')) ($ids -contains $box.GetAttribute('data-t')) }
    foreach ($bar in @($doc.SelectNodes('//div[@class="tb"]'))) { Test-That ('{0}: the bar {1} has its table' -f $Name, $bar.GetAttribute('id')) ($bar.GetAttribute('id') -like 'bar-*' -and $ids -contains $bar.GetAttribute('id').Substring(4)) }
    foreach ($tab in @($doc.SelectNodes('//div[@class="tabs"]/a[@data-tab != "all"]'))) { Test-That ('{0}: the tab {1} has its part' -f $Name, $tab.GetAttribute('data-tab')) (@($doc.SelectNodes('//div[@class="tabp"][@id="{0}"]' -f $tab.GetAttribute('data-tab'))).Count -eq 1) }
    Test-Equal ('{0}: every part of the Machine section has its tab' -f $Name) @($doc.SelectNodes('//section[@id="machine"]/div[@class="tabp"]')).Count @($doc.SelectNodes('//div[@class="tabs"]/a[@data-tab != "all"]')).Count
    foreach ($use in @($doc.SelectNodes('//*[local-name()="use"]'))) { Test-That ('{0}: the picture {1} is drawn' -f $Name, $use.GetAttribute('href', 'http://www.w3.org/1999/xlink')) ($ids -contains $use.GetAttribute('href', 'http://www.w3.org/1999/xlink').TrimStart('#')) }
    $classes = @($doc.SelectNodes('//*[@class]') | ForEach-Object { $_.GetAttribute('class').Split(' ') } | Where-Object { $_ } | Sort-Object -Unique)
    $styled = ($ReportStyle + $ReportScriptText)
    $unknown = @($classes | Where-Object { $styled -notmatch ('[.''"]' + [regex]::Escape($_) + '(?![A-Za-z0-9-])') })
    Test-Equal ('{0}: every class of the page is one the style or the script knows' -f $Name) '' ($unknown -join ' ')
    $script:page = $doc
}

$report = Get-SampleReport
$html = ConvertTo-ReportHtml -Report $report
Test-Page 'sample' $html $report
$doc = $script:page
if ($doc) {
    Test-Equal 'sample: one card per problem' $problems.Count @($doc.SelectNodes('//section[@id="problems"]/details[contains(@class,"pc")]')).Count
    Test-Equal 'sample: one row per event group' $groups.Count @($doc.SelectNodes('//details[contains(@class,"ev")]')).Count
    Test-That 'sample: commands are in copy boxes' (@($doc.SelectNodes('//div[@class="cmd"]/button[@class="copy"]')).Count -gt 20)
    Test-Equal 'sample: every Ask AI link carries its address' 0 @($doc.SelectNodes('//a[@class="aib"][not(@data-u)]')).Count
    Test-Equal 'sample: the question is not in the page until asked' 0 @($doc.SelectNodes('//a[@class="aib"][contains(@href,"q=")]')).Count
    Test-Equal 'sample: two ring charts for C: and one for E:' 3 @($doc.SelectNodes('//div[@class="ring"]/svg')).Count
    Test-Equal 'sample: the timeline is drawn' 1 @($doc.SelectNodes('//svg[@class="tl"]')).Count
    Test-Equal 'sample: one log part per step that ran, start and summary' 7 @($doc.SelectNodes('//section[@id="log"]/details')).Count
    Test-That 'sample: the result is in the header' ($doc.SelectSingleNode('//header//div[@class="badge b-crit"]').InnerText -eq 'Needs attention')
    # The width of the page and its light and dark button: David's rule for every HTML report
    # (90% of the window at every size, a button at the top right, light when it opens)
    Test-That 'style: the page is 90% of the window wide' ($ReportStyle -match '(?m)^\.wrap\{width:90%;margin:0 auto\}')
    Test-That 'style: the page has no fixed or maximum width' ($ReportStyle -notmatch '\.wrap\{[^}]*(max-width|px)')
    Test-That 'style: the colours do not follow the system setting' (($ReportStyle + $ReportStyleDark + $html) -notmatch 'prefers-color-scheme|name="color-scheme"')
    Test-Equal 'sample: the three parts of the page share the width' 3 @($doc.SelectNodes('//div[@class="wrap"]')).Count
    $darkSheet = $doc.SelectSingleNode('//head/style[@id="wm-dark"]')
    Test-That 'sample: the dark colours are a style sheet that is switched off' ($null -ne $darkSheet -and $darkSheet.GetAttribute('media') -eq 'not all')
    Test-That 'sample: the dark style sheet comes after the light one' ($null -ne $darkSheet -and $null -ne $darkSheet.PreviousSibling -and @($doc.SelectNodes('//head/style')).Count -eq 2 -and $doc.SelectNodes('//head/style')[1].GetAttribute('id') -eq 'wm-dark')
    $themeButton = $doc.SelectSingleNode('//header//button[@id="theme"]')
    Test-That 'sample: the light and dark button is in the header' ($null -ne $themeButton)
    if ($themeButton) {
        Test-Equal 'sample: the button names the mode it switches to' 'Dark mode' $themeButton.InnerText.Trim()
        Test-Equal 'sample: the button has its description' (Get-ReportLabel $report 'Page' 'Theme').Tip $themeButton.GetAttribute('title')
        Test-Equal 'sample: the button is the last thing in the header row' 'button' $doc.SelectSingleNode('//header//div[@class="rt"]/*[last()]').LocalName
    }
    Test-That 'script: the choice is kept under the name the other reports use' ($ReportScriptText -match "setItem\('hit-report-theme'" -and $html -match "getItem\('hit-report-theme'\)")
    Test-That 'style: a printed page hides the button and is not 90% wide' ($ReportStyle -match '(?s)@media print\{.*button.*display:none!important.*\.wrap\{width:auto\}')
    Test-That 'sample: a harmless event says so' ($html -match 'usually harmless')
    Test-That 'sample: a long table has a filter box' (@($doc.SelectNodes('//input[@data-t="tb-Software"]')).Count -eq 1)
    Test-That 'sample: a table of four rows or more has its bar' (@($doc.SelectNodes('//div[@id="bar-tb-Software"]')).Count -eq 1 -and @($doc.SelectNodes('//div[@id="bar-tb-ServicesOther"]')).Count -eq 1 -and @($doc.SelectNodes('//div[@id="bar-tb-Users"]')).Count -eq 0)
    $softHead = @($doc.SelectNodes('//table[@id="tb-Software"]/thead/tr/th'))
    $softVersion = @($softHead | Where-Object { $_.InnerText -eq 'Version' })
    $softSize = @($softHead | Where-Object { $_.InnerText -eq 'Size' })
    Test-That 'sample: a column of versions is not a column of numbers' ($softVersion.Count -eq 1 -and $softVersion[0].GetAttribute('class') -notmatch '\bnum\b') $softVersion.Count 1
    Test-That 'sample: a column of sizes is a column of numbers' ($softSize.Count -eq 1 -and $softSize[0].GetAttribute('class') -match '\bnum\b') $softSize.Count 1
    Test-Equal 'sample: the problems by severity are a ring' 1 @($doc.SelectNodes('//section[@id="summary"]//div[@class="ring sm"]/svg')).Count
    Test-Equal 'sample: the ring has a slice for each severity there is' @($problems | ForEach-Object { $_.Severity } | Sort-Object -Unique).Count @($doc.SelectNodes('//section[@id="summary"]//div[@class="ring sm"]/svg/*[local-name()="path"]')).Count
    Test-Equal 'sample: three charts in the summary' 3 @($doc.SelectNodes('//section[@id="summary"]/div[@class="grid"]/div')).Count
    Test-Equal 'sample: a bar for each step' $steps.Count @($doc.SelectNodes('//section[@id="summary"]/div[@class="grid"]/div[2]//div[@class="br"]')).Count
    Test-Equal 'sample: a meter for each drive' 2 @($doc.SelectNodes('//section[@id="summary"]/div[@class="grid"]/div[3]//div[@class="br"]')).Count
    Test-Equal 'sample: the drives side by side' 2 @($doc.SelectNodes('//section[@id="disk"]/div[@class="grid"]//div[@class="br"]')).Count
    Test-Equal 'sample: the Machine section has an overview and its six groups' 'm-overview m-hardware m-windows m-security m-network m-activity m-software' ((@($doc.SelectNodes('//section[@id="machine"]/div[@class="tabp"]')) | ForEach-Object { $_.GetAttribute('id') }) -join ' ')
    Test-Equal 'sample: six charts in the overview' 6 @($doc.SelectNodes('//div[@id="m-overview"]/div[@class="grid"]/div')).Count
    Test-Equal 'sample: the updates per month are columns' 1 @($doc.SelectNodes('//div[@id="m-overview"]//*[local-name()="svg"][@class="col"]')).Count
    Test-Equal 'sample: twelve months' 12 @($doc.SelectNodes('//div[@id="m-overview"]//*[local-name()="svg"][@class="col"]/*[local-name()="g"]')).Count
    Test-Equal 'sample: the biggest processes, eight of them' 8 @($doc.SelectNodes('//div[@id="m-overview"]//div[h4="Biggest processes"]//div[@class="br"]')).Count
    Test-Equal 'sample: the publishers, eight and the rest' 9 @($doc.SelectNodes('//div[@id="m-overview"]//div[h4="Programs by publisher"]//div[@class="br"]')).Count
    Test-That 'sample: the protection list shows states in colour' (@($doc.SelectNodes('//div[@id="m-overview"]//div[@class="ck"]/span/span[@class="pill p-good"]')).Count -ge 4 -and @($doc.SelectNodes('//div[@id="m-overview"]//div[@class="ck"]/span/span[@class="pill p-bad"]')).Count -eq 1)
    Test-That 'sample: states in the tables are in colour' (@($doc.SelectNodes('//table[@id="tb-ServicesOther"]//span[@class="pill p-good"]')).Count -eq 3 -and @($doc.SelectNodes('//table[@id="tb-UpdateHistory"]//span[@class="pill p-bad"]')).Count -ge 2)
    Test-That 'sample: free space in a table has its bar' (@($doc.SelectNodes('//table[@id="tb-Volumes"]//span[@class="barc"]')).Count -eq 1 -and @($doc.SelectNodes('//table[@id="tb-DiskChange"]//span[contains(@class,"barc")]')).Count -eq 2)
    Test-Equal 'sample: three charts of the events' 3 @($doc.SelectNodes('//section[@id="history"]/div[@class="grid"]/div')).Count
    Test-That 'sample: the numbers behind the timeline are a table' (@($doc.SelectNodes('//table[@id="tb-Timeline"]/tbody/tr')).Count -gt 20)
    Test-Equal 'sample: the events are in the list that can be ordered' $groups.Count @($doc.SelectNodes('//div[@id="evlist"]/details[@data-n and @data-d and @data-s]')).Count
    Test-Equal 'sample: the order of the events can be chosen' 4 @($doc.SelectNodes('//select[@id="evs"]/option')).Count
    Test-That 'sample: the script is told how numbers are written' ($html -match 'window\.WM=\{sys:"[^"]+",dec:"[.,]",scrub:\[')
}

# A run with nothing collected and nothing wrong still makes a page
$bare = @{
    Catalog = $catalog; Guides = $guides; Missing = (New-Object System.Collections.Generic.List[string])
    Computer = 'SRV<1>&"x"'; System = 'Windows Server 2012 R2'; Started = [datetime]'2026-12-04T08:00:00'; Ended = [datetime]'2026-12-04T08:03:00'
    Preview = $true; Interface = 'Console'; User = 'SRV\Administrator'; Options = ''; Version = '2026.12.05.3'; WorkFolder = 'C:\Win-Maint'; LogFolder = 'C:\Win-Maint\Logs\x'
    WillRestart = $false; RestartText = 'No: this was a preview'
    Steps = @([pscustomobject]@{ Step = 'Cleanup'; Status = 'OK'; Minutes = 0.4; Note = '' }, [pscustomobject]@{ Step = 'Report'; Status = 'Skipped'; Minutes = 0; Note = 'switched off' })
    Problems = @(); Notices = @(); DiskBefore = @(); DiskAfter = @(); Files = @(); DiskUse = @(); Inventory = $null; Events = $null; Log = @(); Notes = @(); Scrub = @()
}
$html2 = ConvertTo-ReportHtml -Report $bare
Test-Page 'empty' $html2 $bare -Ascii
$doc2 = $script:page
if ($doc2) {
    Test-That 'empty: says all is good' ($doc2.SelectSingleNode('//header//div[@class="badge b-ok"]').InnerText -eq 'All good (preview)')
    Test-Equal 'empty: no tabs without an inventory' 0 @($doc2.SelectNodes('//div[@class="tabs"]')).Count
    Test-That 'empty: says no problems were found' ($html2 -match 'No problems were found')
    Test-That 'empty: a name with special characters is safe' ($html2 -match 'SRV&lt;1&gt;&amp;&quot;x&quot;' -and $html2 -match 'sys:"Windows Server 2012 R2"')
}

# Events with nothing in them
$quiet = Get-SampleReport
$quiet.Events = @{ Groups = @(); Counts = @{ Critical = 0; Error = 0; Warning = 0 }; Days = @{}; More = 0; FilesRead = 3; First = $null; Last = $null; Sources = @(); Notes = @() }
$quiet.Problems = @()
Test-Page 'quiet' (ConvertTo-ReportHtml -Report $quiet) $quiet

if ($OutFile) {
    [IO.File]::WriteAllText($OutFile, $html, (New-Object Text.UTF8Encoding($true)))
    'sample page: {0} ({1:N0} KB)' -f $OutFile, ($html.Length / 1KB)
}
'{0} failure(s) in {1} checks' -f $script:failures, $script:checks
exit $script:failures
