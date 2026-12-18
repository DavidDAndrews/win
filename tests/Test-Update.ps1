<#
.SYNOPSIS
    Tests the network half of Win-Maint's check for a newer version: reading the published
    kit list, its signature, and putting a new kit in the place of the installed one.
.DESCRIPTION
    Runs anywhere PowerShell runs (Windows PowerShell 5.1, or pwsh on macOS and Linux). It
    loads the functions straight from the script's syntax tree, so the script itself never
    runs, serves stand-in kits from this machine with tests/Start-KitServer.ps1, and installs
    them into a folder of its own, which it deletes again. Nothing leaves the machine, and
    nothing of a real Win-Maint is touched. The kits are signed with a key that is made
    here and kept nowhere.

    What it checks: a signed kit is read; one that is unsigned, signed with another key or
    changed after signing is not; several addresses are asked at the same time, so one that
    hangs costs nothing while another answers, and all of them hanging costs the wait once;
    an answer that was passed on to an address a kit is not taken from is no answer; a new
    script is put in place only when its size and SHA256 fit and it parses; the old one is
    set aside and comes back when asked for; a second file that cannot be put in place puts
    the first one back; nothing is left over.

    It also holds, because it has a folder to try them in, the cases of the check the
    cleanup uses for "is this folder empty?" (Test-FolderEmpty), and those of what empties
    a recycle bin (Remove-EntryTree): a deleted file or folder goes with everything in it,
    a link in it goes as a link and what it points at stays, and what cannot be deleted is
    counted.

    The pure rules (what a kit list says, what is decided and said) are in Test-Platform.ps1.
    Exit code: the number of failures.
.EXAMPLE
    pwsh -NoProfile -File tests/Test-Update.ps1
#>
param(
    [string]$ScriptPath = (Join-Path (Split-Path $PSScriptRoot -Parent) 'src/Win-Maint.ps1'),
    # The folder in which this test makes a folder of its own, for the stand-in kits and for
    # what it installs; the temporary files unless given. Its own folder is deleted at the end.
    [string]$WorkFolder = ''
)
$ErrorActionPreference = 'Stop'
$ast = [System.Management.Automation.Language.Parser]::ParseFile($ScriptPath, [ref]$null, [ref]$null)
$wanted = 'ConvertTo-KitNote', 'ConvertFrom-KitList', 'Get-KitSigningText', 'Test-KitSignature', 'Compare-KitVersion', 'Test-AiEndpoint',
    'Get-Sha256Text', 'Test-ScriptText', 'Get-WebClient', 'ConvertFrom-WebTask', 'Get-WebContent', 'Get-PublishedKit',
    'Restore-InstalledKit', 'Clear-UpdateAside', 'Save-PublishedKit', 'Test-FolderEmpty', 'Remove-EntryTree'
$loaded = @{}
foreach ($f in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $false)) {
    if ($f.Name -in $wanted) { . ([scriptblock]::Create($f.Extent.Text)); $loaded[$f.Name] = $true }
}
foreach ($name in '$ScriptVersion', '$UpdateListName', '$UpdateScriptName', '$UpdateCheckSeconds', '$UpdateFileSeconds', '$UpdateNotesMax', '$UpdateNoteLength', '$UpdateKeys', '$UpdateAsideSuffix') {
    $a = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq $name }, $false) | Select-Object -First 1 -Wait
    if (-not $a) { throw "$name is not in the script." }
    . ([scriptblock]::Create($a.Extent.Text))
}

$script:failures = 0
$script:checks = 0
function Test-That {
    param([string]$What, [bool]$Ok, [string]$Detail = '')
    $script:checks++
    if ($Ok) { 'ok   {0}' -f $What } else { $script:failures++; 'FAIL {0}  {1}' -f $What, $Detail }
}
foreach ($name in $wanted) { if (-not $loaded.ContainsKey($name)) { Test-That ('function {0} is in the script' -f $name) $false } }

$ascii = New-Object Text.ASCIIEncoding
if (-not $WorkFolder) { $WorkFolder = [IO.Path]::GetTempPath() }
$WorkFolder = Join-Path $WorkFolder ('Win-Maint-update-test-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
$null = New-Item -ItemType Directory -Path $WorkFolder -Force
$WorkFolder = (Resolve-Path -LiteralPath $WorkFolder).Path
$web = Join-Path $WorkFolder 'web'
$null = New-Item -ItemType Directory -Path $web -Force

# The keys of the stand-in kits: made here, kept nowhere
$key = New-Object Security.Cryptography.RSACryptoServiceProvider(2048)
$stranger = New-Object Security.Cryptography.RSACryptoServiceProvider(2048)
$trusted = @($key.ToXmlString($false))

function Get-Hash([string]$Text) { Get-Sha256Text $ascii.GetBytes($Text) }

function New-Kit {
    # A stand-in kit under the web folder: its files and its list. -Sign: the key the list
    # is signed with, or nothing for a list without a signature. -ListFiles: what the list
    # says about the files, where that is to differ from what is served.
    param([string]$Name, [string]$Version, [System.Collections.Specialized.OrderedDictionary]$Files, [string[]]$Notes = @(), $Sign = $key, [hashtable]$Wrong = @{}, [string]$SignedVersion = '')
    $folder = Join-Path $web $Name
    $null = New-Item -ItemType Directory -Path $folder -Force
    $entries = New-Object System.Collections.Generic.List[string]
    foreach ($file in $Files.Keys) {
        [IO.File]::WriteAllText((Join-Path $folder $file), [string]$Files[$file], $ascii)
        $size = $ascii.GetByteCount([string]$Files[$file])
        $hash = Get-Hash ([string]$Files[$file])
        if ($Wrong.ContainsKey($file)) {
            if ($Wrong[$file] -eq 'Hash') { $hash = 'ab' * 32 }
            if ($Wrong[$file] -eq 'Size') { $size += 7 }
            if ($Wrong[$file] -eq 'Missing') { [IO.File]::Delete((Join-Path $folder $file)) }
        }
        $entries.Add(('{{ "name": "{0}", "size": {1}, "sha256": "{2}" }}' -f $file, $size, $hash))
    }
    $noteText = @($Notes | ForEach-Object { '"{0}"' -f $_ }) -join ', '
    $head = '{{ "name": "Win-Maint", "version": "{0}", "files": [ {1} ], "notes": [ {2} ]' -f $Version, ($entries.ToArray() -join ', '), $noteText
    $list = $head + ' }'
    if ($Sign) {
        # -SignedVersion: the signature is made for another version than the list then says
        $signedHead = if ($SignedVersion) { $head.Replace(('"version": "{0}"' -f $Version), ('"version": "{0}"' -f $SignedVersion)) } else { $head }
        $text = Get-KitSigningText (ConvertFrom-KitList ($signedHead + ' }'))
        $signature = [Convert]::ToBase64String($Sign.SignData([Text.Encoding]::UTF8.GetBytes($text), [Security.Cryptography.HashAlgorithmName]::SHA256, [Security.Cryptography.RSASignaturePadding]::Pkcs1))
        $list = $head + (', "signature": "{0}" }}' -f $signature)
    }
    [IO.File]::WriteAllText((Join-Path $folder $UpdateListName), $list, $ascii)
}

function New-Installed {
    # A folder with an installed "script" to update, and nothing else
    param([string]$Name, [string]$Text = $oldScript)
    $folder = Join-Path $WorkFolder $Name
    if (Test-Path -LiteralPath $folder) { Remove-Item -LiteralPath $folder -Recurse -Force }
    $null = New-Item -ItemType Directory -Path $folder -Force
    [IO.File]::WriteAllText((Join-Path $folder $UpdateScriptName), $Text, $ascii)
    return $folder
}
function Get-Leftover([string]$Folder) {
    @(Get-ChildItem -LiteralPath $Folder -Force | Where-Object { $_.Name -like '*.download' -or $_.Name -like ('*' + $UpdateAsideSuffix) } | ForEach-Object { $_.Name }) -join ', '
}

$oldScript = "`$ScriptVersion = '2026.1.1.1'`r`n'the installed version'`r`n"
$newScript = "`$ScriptVersion = '2026.1.2.1'`r`nfunction Get-It { 'the new version' }`r`nGet-It`r`n"
$one = New-Object System.Collections.Specialized.OrderedDictionary
$one[$UpdateScriptName] = $newScript
$two = New-Object System.Collections.Specialized.OrderedDictionary
$two[$UpdateScriptName] = $newScript
$two['Extra.txt'] = "a second file of the kit`r`n"
$broken = New-Object System.Collections.Specialized.OrderedDictionary
$broken[$UpdateScriptName] = "function Get-It {`r`n 'a block that is left open'`r`n"

New-Kit -Name 'good' -Version '2026.1.2.1' -Files $one -Notes @('first point', 'second point')
New-Kit -Name 'older' -Version '2025.1.1.1' -Files $one
New-Kit -Name 'unsigned' -Version '2026.1.2.1' -Files $one -Sign $null
New-Kit -Name 'stranger' -Version '2026.1.2.1' -Files $one -Sign $stranger
New-Kit -Name 'resigned' -Version '2026.9.9.9' -Files $one -SignedVersion '2026.1.2.1'
New-Kit -Name 'badhash' -Version '2026.1.2.1' -Files $one -Wrong @{ $UpdateScriptName = 'Hash' }
New-Kit -Name 'badsize' -Version '2026.1.2.1' -Files $one -Wrong @{ $UpdateScriptName = 'Size' }
New-Kit -Name 'missing' -Version '2026.1.2.1' -Files $one -Wrong @{ $UpdateScriptName = 'Missing' }
New-Kit -Name 'noparse' -Version '2026.1.2.1' -Files $broken
New-Kit -Name 'two' -Version '2026.1.2.1' -Files $two
New-Kit -Name 'twomissing' -Version '2026.1.2.1' -Files $two -Wrong @{ 'Extra.txt' = 'Missing' }
[IO.File]::WriteAllText((Join-Path $web 'page.html'), '<html><body>Sign in to the network</body></html>', $ascii)
$null = New-Item -ItemType Directory -Path (Join-Path $web 'nolist') -Force
[IO.File]::WriteAllText((Join-Path (Join-Path $web 'nolist') $UpdateListName), '<html><body>Sign in to the network</body></html>', $ascii)

# A port nobody uses, for the server; and one that stays unused, for an address nothing answers at
function Get-FreePort {
    $probe = New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback, 0)
    $probe.Start()
    try { return $probe.LocalEndpoint.Port } finally { $probe.Stop() }
}
$port = Get-FreePort
$dead = Get-FreePort
$base = 'http://localhost:{0}' -f $port
$state = [hashtable]::Synchronized(@{ Stop = $false; Ready = $false; Error = ''; Requests = [Collections.ArrayList]::Synchronized((New-Object Collections.ArrayList)) })
$server = [powershell]::Create()
[void]$server.AddCommand((Join-Path $PSScriptRoot 'Start-KitServer.ps1')).AddParameter('Folder', $web).AddParameter('Port', $port).AddParameter('State', $state)
$running = $server.BeginInvoke()
try {
    $until = (Get-Date).AddSeconds(15)
    while (-not $state.Ready -and -not $running.IsCompleted -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 50 }
    if (-not $state.Ready) { throw ('The stand-in server did not start: {0}' -f $state.Error) }

    # --- Reading the published kit
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $kit = Get-PublishedKit -Source @("$base/good") -Seconds 6 -Keys $trusted
    Test-That 'a signed kit is read' ($kit.Ok -and $kit.Version -eq '2026.1.2.1' -and $kit.Source -eq "$base/good") ('{0} {1}' -f $kit.Version, ($kit.Problems -join '; '))
    Test-That 'with what is new' ((@($kit.Notes) -join '|') -eq 'first point|second point') (@($kit.Notes) -join '|')
    Test-That 'and its files' (@($kit.Files).Count -eq 1 -and $kit.Files[0].Name -eq $UpdateScriptName -and $kit.Files[0].Sha256 -eq (Get-Hash $newScript))
    Test-That 'in well under the wait' ($watch.Elapsed.TotalSeconds -lt 4) ('{0:N1} s' -f $watch.Elapsed.TotalSeconds)
    Test-That 'it is newer than what is installed' ((Compare-KitVersion -Installed '2026.1.1.1' -Published $kit.Version) -eq 'Newer')

    foreach ($case in @(
            @{ T = 'a kit list without a signature'; Name = 'unsigned'; Says = 'the kit list is not signed' }
            @{ T = 'a kit list signed with another key'; Name = 'stranger'; Says = 'the kit list is not signed with the key of Win-Maint' }
            @{ T = 'a kit list changed after it was signed'; Name = 'resigned'; Says = 'the kit list is not signed with the key of Win-Maint' }
            @{ T = 'a page in the place of the kit list'; Name = 'nolist'; Says = 'the answer is not a kit list' }
            @{ T = 'an address without a kit list'; Name = 'nothing-here'; Says = 'the address answered 404' }
        )) {
        $got = Get-PublishedKit -Source @("$base/$($case.Name)") -Seconds 6 -Keys $trusted
        Test-That ('{0} is not used' -f $case.T) (-not $got.Ok -and -not $got.Version -and $got.Reached -and (@($got.Problems) -join '; ').Contains($case.Says)) (@($got.Problems) -join '; ')
    }
    $got = Get-PublishedKit -Source @("$base/good") -Seconds 6 -Keys $UpdateKeys
    Test-That 'a stand-in kit is not taken by the keys in the script' (-not $got.Ok -and (@($got.Problems) -join '; ').Contains('not signed with the key of Win-Maint')) (@($got.Problems) -join '; ')
    $got = Get-PublishedKit -Source @("$base/good") -Seconds 6 -Keys @()
    Test-That 'without a key nothing is taken' (-not $got.Ok)

    # --- Several addresses, asked at the same time
    $watch.Restart()
    $got = Get-PublishedKit -Source @("http://localhost:$dead/kit", "$base/good") -Seconds 6 -Keys $trusted
    # Whether the first one's refusal is named depends on which came first: Windows takes a
    # second or two to say that nothing listens
    Test-That 'the first address does not answer, the second does' ($got.Ok -and $got.Source -eq "$base/good" -and @($got.Problems).Count -le 1 -and $watch.Elapsed.TotalSeconds -lt 5) ('{0:N1} s: {1}' -f $watch.Elapsed.TotalSeconds, (@($got.Problems) -join '; '))
    $watch.Restart()
    $got = Get-PublishedKit -Source @("$base/_slow/kit", "$base/good") -Seconds 6 -Keys $trusted
    Test-That 'an address that hangs costs nothing while another answers' ($got.Ok -and $got.Source -eq "$base/good" -and $watch.Elapsed.TotalSeconds -lt 3) ('{0:N1} s' -f $watch.Elapsed.TotalSeconds)
    $watch.Restart()
    $got = Get-PublishedKit -Source @("$base/_delay/700/good", "$base/older") -Seconds 6 -Keys $trusted
    Test-That 'of two that answer, the one that has answered is used' ($got.Ok -and $got.Version -eq '2025.1.1.1' -and $watch.Elapsed.TotalSeconds -lt 3) ('{0} after {1:N1} s' -f $got.Version, $watch.Elapsed.TotalSeconds)
    $watch.Restart()
    $got = Get-PublishedKit -Source @("$base/unsigned", "$base/_delay/400/good") -Seconds 6 -Keys $trusted
    Test-That 'a list that is not taken does not end the wait for one that is' ($got.Ok -and $got.Source -eq "$base/_delay/400/good" -and @($got.Problems).Count -eq 1) (@($got.Problems) -join '; ')
    $watch.Restart()
    $got = Get-PublishedKit -Source @("$base/_slow/one", "$base/_slow/two") -Seconds 2 -Keys $trusted
    $took = $watch.Elapsed.TotalSeconds
    Test-That 'two addresses that hang cost the wait once' (-not $got.Ok -and -not $got.Reached -and $took -ge 1.8 -and $took -lt 3.5) ('{0:N1} s' -f $took)
    Test-That 'and each one is named with its reason' (@($got.Problems).Count -eq 2 -and @($got.Problems | Where-Object { $_ -eq 'localhost: no answer within 2 seconds' }).Count -eq 2) (@($got.Problems) -join '; ')
    $watch.Restart()
    $got = Get-PublishedKit -Source @("http://localhost:$dead/kit") -Seconds 6 -Keys $trusted
    Test-That 'nothing listens: said at once, and not as an answer' (-not $got.Ok -and -not $got.Reached -and @($got.Problems).Count -eq 1 -and $watch.Elapsed.TotalSeconds -lt 5) ('{0:N1} s: {1}' -f $watch.Elapsed.TotalSeconds, (@($got.Problems) -join '; '))
    $got = Get-PublishedKit -Source @() -Seconds 2 -Keys $trusted
    Test-That 'no address: no kit, and no error' (-not $got.Ok -and @($got.Problems).Count -eq 0)

    # --- One request
    $got = Get-WebContent -Url "$base/good/$UpdateListName" -Seconds 6
    Test-That 'a request gives the text' ($got.Status -eq 200 -and -not $got.Problem -and $got.Text -like '*"version": "2026.1.2.1"*')
    $got = Get-WebContent -Url "$base/good/$UpdateScriptName" -Seconds 6 -Bytes
    Test-That 'or the bytes' ($got.Status -eq 200 -and (Get-Sha256Text $got.Bytes) -eq (Get-Hash $newScript))
    $watch.Restart()
    $got = Get-WebContent -Url "$base/_slow/x" -Seconds 2
    Test-That 'a request that is not answered ends after its wait' ($got.Problem -eq 'no answer within 2 seconds' -and $watch.Elapsed.TotalSeconds -lt 3.5) ('{0} after {1:N1} s' -f $got.Problem, $watch.Elapsed.TotalSeconds)
    # An answer that came from another address than a kit is taken from (it was passed on)
    $passedOn = New-Object Net.Http.HttpResponseMessage([Net.HttpStatusCode]::OK)
    $passedOn.RequestMessage = New-Object Net.Http.HttpRequestMessage([Net.Http.HttpMethod]::Get, 'http://192.0.2.7/kit/Win-Maint.kit.json')
    $passedOn.Content = New-Object Net.Http.StringContent('{"version":"2026.9.9.9"}')
    $got = ConvertFrom-WebTask -Task ([Threading.Tasks.Task]::FromResult($passedOn)) -Seconds 6
    Test-That 'an answer passed on to plain http elsewhere is no answer' ($got.Problem -eq 'the address passes the request on to 192.0.2.7, where a kit is not taken from' -and -not $got.Text) $got.Problem
    $passedOn = New-Object Net.Http.HttpResponseMessage([Net.HttpStatusCode]::OK)
    $passedOn.RequestMessage = New-Object Net.Http.HttpRequestMessage([Net.Http.HttpMethod]::Get, 'https://objects.example.com/kit/Win-Maint.kit.json')
    $passedOn.Content = New-Object Net.Http.StringContent('{"version":"2026.9.9.9"}')
    $got = ConvertFrom-WebTask -Task ([Threading.Tasks.Task]::FromResult($passedOn)) -Seconds 6
    Test-That 'an answer passed on to https is one' (-not $got.Problem -and $got.Text -eq '{"version":"2026.9.9.9"}') $got.Problem

    # --- Putting the new kit in place
    $kit = Get-PublishedKit -Source @("$base/good") -Seconds 6 -Keys $trusted
    $folder = New-Installed 'install'
    $target = Join-Path $folder $UpdateScriptName
    $saved = Save-PublishedKit -Kit $kit -Folder $folder
    Test-That 'the new script is installed' ($saved.Ok -and -not $saved.Problem -and [IO.File]::ReadAllText($target) -eq $newScript) $saved.Problem
    Test-That 'what it says it did' ($saved.Script -eq $target -and $saved.Downloaded -eq 1 -and (@($saved.Replaced) -join '|') -eq $target -and @($saved.Added).Count -eq 0)
    Test-That 'the old script is set aside, not deleted' ([IO.File]::Exists($target + $UpdateAsideSuffix) -and [IO.File]::ReadAllText($target + $UpdateAsideSuffix) -eq $oldScript)
    Test-That 'nothing half downloaded is left' ((Get-Leftover $folder) -eq ($UpdateScriptName + $UpdateAsideSuffix)) (Get-Leftover $folder)
    Clear-UpdateAside -Path $saved.Replaced
    Test-That 'the copy that was set aside goes once the new version runs' ((Get-Leftover $folder) -eq '') (Get-Leftover $folder)
    $again = Save-PublishedKit -Kit $kit -Folder $folder
    Test-That 'a second installation downloads nothing' ($again.Ok -and $again.Downloaded -eq 0 -and @($again.Replaced).Count -eq 0 -and (Get-Leftover $folder) -eq '')

    # The old script comes back when the new one does not start
    $folder = New-Installed 'putback'
    $target = Join-Path $folder $UpdateScriptName
    $saved = Save-PublishedKit -Kit $kit -Folder $folder
    $undone = Restore-InstalledKit -Replaced $saved.Replaced -Added $saved.Added
    Test-That 'the old script is put back' ($saved.Ok -and $undone -eq '' -and [IO.File]::ReadAllText($target) -eq $oldScript -and (Get-Leftover $folder) -eq '') ('{0} {1}' -f $undone, (Get-Leftover $folder))
    Test-That 'putting back twice does no harm' ((Restore-InstalledKit -Replaced $saved.Replaced -Added $saved.Added) -eq '' -and [IO.File]::ReadAllText($target) -eq $oldScript)

    # A script that is marked read-only, and a copy left from an earlier update that is too
    $folder = New-Installed 'readonly'
    $target = Join-Path $folder $UpdateScriptName
    [IO.File]::WriteAllText($target + $UpdateAsideSuffix, 'left from an earlier update', $ascii)
    [IO.File]::SetAttributes($target, [IO.FileAttributes]::ReadOnly)
    [IO.File]::SetAttributes($target + $UpdateAsideSuffix, [IO.FileAttributes]::ReadOnly)
    $saved = Save-PublishedKit -Kit $kit -Folder $folder
    Test-That 'a read-only script is replaced' ($saved.Ok -and [IO.File]::ReadAllText($target) -eq $newScript -and [IO.File]::ReadAllText($target + $UpdateAsideSuffix) -eq $oldScript) $saved.Problem
    Clear-UpdateAside -Path $saved.Replaced
    Test-That 'and its copy can be deleted afterwards' ((Get-Leftover $folder) -eq '') (Get-Leftover $folder)

    # Kits that must not be installed: the installed script stays as it is
    foreach ($case in @(
            @{ T = 'a script that does not match its SHA256'; Name = 'badhash'; Says = 'does not match its SHA256 in the kit list' }
            @{ T = 'a script of another size than the list says'; Name = 'badsize'; Says = 'the kit list says' }
            @{ T = 'a script that is not there'; Name = 'missing'; Says = 'the address answered 404' }
            @{ T = 'a script that does not parse'; Name = 'noparse'; Says = 'is not a script that can run here (line ' }
            @{ T = 'a kit whose second file is not there'; Name = 'twomissing'; Says = 'Extra.txt: the address answered 404' }
        )) {
        $bad = Get-PublishedKit -Source @("$base/$($case.Name)") -Seconds 6 -Keys $trusted
        $folder = New-Installed ('refuse-' + $case.Name)
        $target = Join-Path $folder $UpdateScriptName
        $saved = Save-PublishedKit -Kit $bad -Folder $folder
        $names = @(Get-ChildItem -LiteralPath $folder -Force | ForEach-Object { $_.Name }) -join ', '
        Test-That ('{0} is not installed' -f $case.T) ($bad.Ok -and -not $saved.Ok -and $saved.Problem.Contains($case.Says) -and [IO.File]::ReadAllText($target) -eq $oldScript -and $names -eq $UpdateScriptName) ('{0} | {1}' -f $saved.Problem, $names)
    }

    # A kit of two files
    $pair = Get-PublishedKit -Source @("$base/two") -Seconds 6 -Keys $trusted
    $folder = New-Installed 'two'
    $target = Join-Path $folder $UpdateScriptName
    $saved = Save-PublishedKit -Kit $pair -Folder $folder
    Test-That 'a kit of two files: one replaced, one new' ($saved.Ok -and $saved.Downloaded -eq 2 -and (@($saved.Replaced) -join '|') -eq $target -and (@($saved.Added) -join '|') -eq (Join-Path $folder 'Extra.txt') -and [IO.File]::Exists((Join-Path $folder 'Extra.txt'))) $saved.Problem
    $undone = Restore-InstalledKit -Replaced $saved.Replaced -Added $saved.Added
    $names = @(Get-ChildItem -LiteralPath $folder -Force | ForEach-Object { $_.Name }) -join ', '
    Test-That 'putting back takes the new file away too' ($undone -eq '' -and [IO.File]::ReadAllText($target) -eq $oldScript -and $names -eq $UpdateScriptName) ('{0} | {1}' -f $undone, $names)
    # The second file cannot take its place (a folder of that name is in the way): the
    # first one, already replaced, goes back
    $folder = New-Installed 'halfway'
    $target = Join-Path $folder $UpdateScriptName
    $null = New-Item -ItemType Directory -Path (Join-Path $folder 'Extra.txt')
    $saved = Save-PublishedKit -Kit $pair -Folder $folder
    $names = @(Get-ChildItem -LiteralPath $folder -Force | Sort-Object Name | ForEach-Object { $_.Name }) -join ', '
    Test-That 'a swap that fails halfway leaves the installed script' (-not $saved.Ok -and [bool]$saved.Problem -and [IO.File]::ReadAllText($target) -eq $oldScript -and $names -eq ('Extra.txt, ' + $UpdateScriptName)) ('{0} | {1}' -f $saved.Problem, $names)

    Test-That 'every request went to this machine''s own server' ($state.Requests.Count -gt 20) ('{0} requests' -f $state.Requests.Count)

    # The cleanup's question "is this folder empty?", asked without a pipeline that is cut short
    $hollow = Join-Path $WorkFolder 'hollow'
    $null = New-Item -ItemType Directory -Path $hollow
    Test-That 'a folder with nothing in it is empty' (Test-FolderEmpty $hollow)
    $null = New-Item -ItemType Directory -Path (Join-Path $hollow 'inner')
    $withFolder = Test-FolderEmpty $hollow
    [IO.File]::WriteAllText((Join-Path (Join-Path $hollow 'inner') 'file.txt'), 'x')
    Test-That 'a folder that holds a folder or a file is not' (-not $withFolder -and -not (Test-FolderEmpty (Join-Path $hollow 'inner')))
    Test-That 'a folder that is not there does not count as empty' (-not (Test-FolderEmpty (Join-Path $WorkFolder 'no such folder')))

    # What empties a recycle bin: a deleted file, or a deleted folder with everything in
    # it, and never what a link in it points at
    if ($loaded.ContainsKey('Remove-EntryTree')) {
        $onWindows = [IO.Path]::DirectorySeparatorChar -eq '\'
        $bin = Join-Path $WorkFolder 'bin'
        $null = New-Item -ItemType Directory -Path $bin
        $single = Join-Path $bin '$RAB12CD.txt'
        [IO.File]::WriteAllText($single, 'x')
        $left = Remove-EntryTree -Path $single
        Test-That 'a deleted file goes' ($left -eq 0 -and -not [IO.File]::Exists($single)) ('{0} left' -f $left)

        $tree = Join-Path $bin '$R7XK2QP'
        $deep = Join-Path (Join-Path $tree 'a') 'b'
        $null = New-Item -ItemType Directory -Path $deep
        $null = New-Item -ItemType Directory -Path (Join-Path $tree 'nothing in it')
        [IO.File]::WriteAllText((Join-Path $tree 'top.txt'), 'x')
        [IO.File]::WriteAllText((Join-Path $deep 'plain.txt'), 'x')
        $marked = Join-Path $deep 'read-only.txt'
        [IO.File]::WriteAllText($marked, 'x')
        [IO.File]::SetAttributes($marked, [IO.FileAttributes]::ReadOnly)
        $unseen = Join-Path $deep '.hidden.txt'
        [IO.File]::WriteAllText($unseen, 'x')
        if ($onWindows) { [IO.File]::SetAttributes($unseen, ([IO.FileAttributes]::Hidden -bor [IO.FileAttributes]::System)) }
        # A folder marked read-only, with a file in it: Windows deletes neither as it stands
        $shut = Join-Path $tree 'read-only folder'
        $null = New-Item -ItemType Directory -Path $shut
        [IO.File]::WriteAllText((Join-Path $shut 'inside.txt'), 'x')
        [IO.File]::SetAttributes($shut, ([IO.FileAttributes]::ReadOnly -bor [IO.FileAttributes]::Directory))
        $left = Remove-EntryTree -Path $tree
        Test-That 'a deleted folder goes with everything in it, read-only and hidden files and folders too' ($left -eq 0 -and -not [IO.Directory]::Exists($tree)) ('{0} left' -f $left)
        Test-That 'what is not there leaves nothing' ((Remove-EntryTree -Path (Join-Path $bin 'no such entry')) -eq 0)

        # A link in a deleted folder (a junction on Windows, which needs no special right;
        # a symbolic link elsewhere): the link goes, what it points at stays
        $kept = Join-Path $WorkFolder 'kept'
        $null = New-Item -ItemType Directory -Path (Join-Path $kept 'inside')
        $witness = Join-Path (Join-Path $kept 'inside') 'still here.txt'
        [IO.File]::WriteAllText($witness, 'x')
        function Add-TestLink([string]$At, [string]$To) {
            if ($onWindows) { $null = & cmd.exe /c mklink /J $At $To 2>&1 } else { $null = New-Item -ItemType SymbolicLink -Path $At -Target $To }
        }
        $tree = Join-Path $bin '$RLINKED'
        $null = New-Item -ItemType Directory -Path (Join-Path $tree 'inner')
        $link = Join-Path (Join-Path $tree 'inner') 'link'
        Add-TestLink $link $kept
        $through = [IO.File]::Exists((Join-Path (Join-Path $link 'inside') 'still here.txt'))
        $left = Remove-EntryTree -Path $tree
        Test-That 'a link in a deleted folder goes as a link: what it points at stays' ($through -and $left -eq 0 -and -not [IO.Directory]::Exists($tree) -and [IO.File]::Exists($witness)) ('link made: {0}; {1} left; target there: {2}' -f $through, $left, [IO.File]::Exists($witness))
        $link = Join-Path $bin '$RJUNCTN'
        Add-TestLink $link $kept
        $through = [IO.File]::Exists((Join-Path (Join-Path $link 'inside') 'still here.txt'))
        $left = Remove-EntryTree -Path $link
        Test-That 'a deleted link goes, and what it points at stays' ($through -and $left -eq 0 -and -not [IO.Directory]::Exists($link) -and [IO.File]::Exists($witness)) ('link made: {0}; {1} left; target there: {2}' -f $through, $left, [IO.File]::Exists($witness))

        # What cannot be deleted is counted, and the rest still goes. On Windows a file
        # that a program holds open; on macOS a file marked as not to be changed (tried
        # nowhere else: there only root could make a file that cannot be deleted)
        $canHold = $onWindows -or ((Get-Variable -Name IsMacOS -ValueOnly -ErrorAction SilentlyContinue) -eq $true)
        if ($canHold) {
            $tree = Join-Path $bin '$RHELD00'
            $firm = Join-Path $tree 'firm'
            $null = New-Item -ItemType Directory -Path $firm
            $stays = Join-Path $firm 'stays.txt'
            [IO.File]::WriteAllText($stays, 'x')
            $goes = Join-Path $tree 'goes.txt'
            [IO.File]::WriteAllText($goes, 'x')
            $hold = $null
            try {
                if ($onWindows) { $hold = [IO.File]::Open($stays, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None) } else { $null = & chflags uchg $stays }
                $left = Remove-EntryTree -Path $tree
                Test-That 'what cannot be deleted is counted, and the rest goes' ($left -ge 1 -and [IO.File]::Exists($stays) -and -not [IO.File]::Exists($goes)) ('{0} left; held file there: {1}; free file there: {2}' -f $left, [IO.File]::Exists($stays), [IO.File]::Exists($goes))
            }
            finally {
                if ($hold) { $hold.Dispose() }
                if (-not $onWindows) { $null = & chflags nouchg $stays }
            }
            $left = Remove-EntryTree -Path $tree
            Test-That 'and it goes once nothing holds it' ($left -eq 0 -and -not [IO.Directory]::Exists($tree)) ('{0} left' -f $left)
        }
    }
}
finally {
    $state.Stop = $true
    try { [void]$server.EndInvoke($running) } catch { 'The stand-in server ended with: {0}' -f $_.Exception.Message }
    $server.Dispose()
    $key.Dispose()
    $stranger.Dispose()
    foreach ($item in @(Get-ChildItem -LiteralPath $WorkFolder -Recurse -Force -File -ErrorAction SilentlyContinue)) {
        try { [IO.File]::SetAttributes($item.FullName, [IO.FileAttributes]::Normal) } catch { Write-Verbose 'An attribute could not be cleared.' }
    }
    Remove-Item -LiteralPath $WorkFolder -Recurse -Force -ErrorAction SilentlyContinue
}
'{0} failure(s) in {1} checks' -f $script:failures, $script:checks
exit $script:failures
