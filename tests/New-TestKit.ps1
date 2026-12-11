<#
.SYNOPSIS
    Makes a stand-in kit for tests of Win-Maint's update: a copy of the script to start, and
    a folder to serve that holds a newer copy and its signed kit list.
.DESCRIPTION
    Win-Maint takes a kit list only when it is signed with a key whose public half is in the
    script, and the private half of the real key is not for tests. So this makes a key of
    its own, uses it once and writes it nowhere, signs the stand-in kit with it, and writes
    its public half into both copies of the script in place of the real one. What it makes
    can update nothing but its own copies, and no released script takes its kit.

      <OutFolder>\installed\Win-Maint.ps1   the copy to start; it says it is -InstalledVersion
      <OutFolder>\kit\Win-Maint.ps1         the copy it is offered; it says it is -KitVersion
      <OutFolder>\kit\Win-Maint.kit.json    the kit list, signed

    Serve <OutFolder> with tests/Start-KitServer.ps1 and start the installed copy with
    -UpdateSource http://localhost:<port>/kit. Copy it to a folder of its own first: "Update
    now" replaces the script that runs. -Break makes a kit that has to be refused, or a
    version that does not start:

      Hash        the script was changed after the list was made
      Size        the list names another size than the script has
      Parse       the script does not parse
      Unsigned    the list has no signature
      Signature   the list is signed with another key than the one in the installed copy
      Start       the script is what the list says, but it stops with an error before it runs

    Runs in Windows PowerShell 5.1 and in pwsh.
.EXAMPLE
    pwsh -NoProfile -File tests/New-TestKit.ps1 -OutFolder /tmp/kit-test
.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File New-TestKit.ps1 -OutFolder C:\Win-Maint-test\web -ScriptPath C:\Win-Maint-test\src\Win-Maint.ps1 -Break Start
#>
param(
    [Parameter(Mandatory = $true)][string]$OutFolder,
    [string]$ScriptPath = (Join-Path (Split-Path $PSScriptRoot -Parent) 'src/Win-Maint.ps1'),
    # The version the copy to start says it is; the script's own unless given
    [ValidatePattern('^([0-9]+(\.[0-9]+){1,3})?$')][string]$InstalledVersion = '',
    # The version of the copy in the kit; one above the installed one unless given
    [ValidatePattern('^([0-9]+(\.[0-9]+){1,3})?$')][string]$KitVersion = '',
    # What is new, as the kit list says it
    [string[]]$Notes = @('A stand-in kit for a test of the update.', 'Nothing in it is released.'),
    [ValidateSet('None', 'Hash', 'Size', 'Parse', 'Unsigned', 'Signature', 'Start')][string]$Break = 'None'
)
$ErrorActionPreference = 'Stop'
$ascii = New-Object Text.ASCIIEncoding
$source = $ascii.GetString([IO.File]::ReadAllBytes($ScriptPath))

# The script's own functions for a kit list, from its syntax tree: the script itself never runs
$tokens = $null; $errors = $null
$tree = [System.Management.Automation.Language.Parser]::ParseInput($source, [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw ('{0} does not parse: {1}' -f $ScriptPath, $errors[0].Message) }
foreach ($name in 'UpdateScriptName', 'UpdateNotesMax', 'UpdateNoteLength') {
    $found = @($tree.FindAll({ param($node) $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $node.Left.Extent.Text -eq ('$' + $name) }, $false))
    if ($found.Count -ne 1) { throw "`$$name was not found exactly once in the script." }
    . ([scriptblock]::Create($found[0].Extent.Text))
}
foreach ($name in 'ConvertTo-KitNote', 'ConvertFrom-KitList', 'Get-KitSigningText', 'Test-KitSignature') {
    $found = @($tree.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name }, $false))
    if ($found.Count -ne 1) { throw "The function $name was not found exactly once in the script." }
    . ([scriptblock]::Create($found[0].Extent.Text))
}
$keySlot = @($tree.FindAll({ param($node) $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $node.Left.Extent.Text -eq '$UpdateKeys' }, $false))
if ($keySlot.Count -ne 1) { throw '$UpdateKeys was not found exactly once in the script.' }
$versionSlot = [regex]::Match($source, "(?m)^\`$ScriptVersion = '([0-9.]+)'")
if (-not $versionSlot.Success) { throw 'No $ScriptVersion in the script.' }

if (-not $InstalledVersion) { $InstalledVersion = $versionSlot.Groups[1].Value }
if (-not $KitVersion) {
    $parts = @($InstalledVersion -split '\.')
    $parts[$parts.Count - 1] = [string]([int]$parts[$parts.Count - 1] + 1)
    $KitVersion = $parts -join '.'
}

# The key of this kit: made here, used here, kept nowhere
$key = New-Object Security.Cryptography.RSACryptoServiceProvider(3072)
$other = New-Object Security.Cryptography.RSACryptoServiceProvider(3072)
try {
    $public = $key.ToXmlString($false)

    function Get-StampedScript {
        # The script with another version and with the stand-in key as the only one it trusts.
        # The key first: it stands after the version, so the version's place does not move.
        param([string]$Version)
        $text = $source.Remove($keySlot[0].Extent.StartOffset, $keySlot[0].Extent.Text.Length).Insert($keySlot[0].Extent.StartOffset, ('$UpdateKeys = @(' + "'" + $public + "'" + ')'))
        return $text.Remove($versionSlot.Index, $versionSlot.Length).Insert($versionSlot.Index, ('$ScriptVersion = ' + "'" + $Version + "'"))
    }
    if ($keySlot[0].Extent.StartOffset -lt $versionSlot.Index) { throw '$UpdateKeys stands before $ScriptVersion in the script; this tool expects it after.' }

    $installed = Get-StampedScript $InstalledVersion
    $offered = Get-StampedScript $KitVersion
    if ($Break -eq 'Parse') { $offered += "`r`nfunction Get-StandIn {`r`n    'a block that is left open'`r`n" }
    if ($Break -eq 'Start') {
        $place = $offered.IndexOf("#region Settings")
        if ($place -lt 0) { throw 'The script has no "#region Settings" to put the error before.' }
        $offered = $offered.Insert($place, "throw 'A stand-in version that does not start.'`r`n")
    }

    $bytes = $ascii.GetBytes($offered)
    $sha = New-Object Security.Cryptography.SHA256CryptoServiceProvider
    try { $hash = ([BitConverter]::ToString($sha.ComputeHash($bytes)) -replace '-', '').ToLowerInvariant() } finally { $sha.Dispose() }
    $size = $bytes.Length
    if ($Break -eq 'Size') { $size++ }
    $noteText = @($Notes | ForEach-Object { '    "{0}"' -f ((ConvertTo-KitNote $_ $UpdateNoteLength) -replace '\\', '\\' -replace '"', '\"') }) -join ",`r`n"
    $head = "{`r`n  `"name`": `"Win-Maint`",`r`n  `"version`": `"$KitVersion`",`r`n  `"files`": [`r`n    { `"name`": `"$UpdateScriptName`", `"size`": $size, `"sha256`": `"$hash`" }`r`n  ],`r`n  `"notes`": [`r`n$noteText`r`n  ]"
    $read = ConvertFrom-KitList ($head + "`r`n}`r`n")
    if ($read.Problem) { throw ('The stand-in list is not one the script takes: {0}' -f $read.Problem) }
    $signer = if ($Break -eq 'Signature') { $other } else { $key }
    $signature = [Convert]::ToBase64String($signer.SignData([Text.Encoding]::UTF8.GetBytes((Get-KitSigningText $read)), [Security.Cryptography.HashAlgorithmName]::SHA256, [Security.Cryptography.RSASignaturePadding]::Pkcs1))
    $list = if ($Break -eq 'Unsigned') { $head + "`r`n}`r`n" } else { $head + ",`r`n  `"signature`": `"$signature`"`r`n}`r`n" }
    $taken = Test-KitSignature -Text (Get-KitSigningText (ConvertFrom-KitList $list)) -Signature (ConvertFrom-KitList $list).Signature -Keys @($public)
    if ($taken -ne ($Break -notin 'Unsigned', 'Signature')) { throw 'The stand-in list does not check the way it was meant to.' }
    # Changed after the list was made, and still the size the list names
    if ($Break -eq 'Hash') { $offered = $offered.Replace('#region Run', '#region RUN') }

    foreach ($folder in (Join-Path $OutFolder 'installed'), (Join-Path $OutFolder 'kit')) {
        if (-not (Test-Path -LiteralPath $folder)) { $null = New-Item -ItemType Directory -Path $folder -Force }
    }
    [IO.File]::WriteAllText((Join-Path (Join-Path $OutFolder 'installed') $UpdateScriptName), $installed, $ascii)
    [IO.File]::WriteAllText((Join-Path (Join-Path $OutFolder 'kit') $UpdateScriptName), $offered, $ascii)
    [IO.File]::WriteAllText((Join-Path (Join-Path $OutFolder 'kit') 'Win-Maint.kit.json'), $list, $ascii)
}
finally {
    $key.Dispose()
    $other.Dispose()
}
'Stand-in kit in {0}' -f (Resolve-Path -LiteralPath $OutFolder).Path
'  installed\{0}   version {1}' -f $UpdateScriptName, $InstalledVersion
'  kit\{0}         version {1}, {2:N0} bytes{3}' -f $UpdateScriptName, $KitVersion, $bytes.Length, $(if ($Break -ne 'None') { '   (broken on purpose: {0})' -f $Break } else { '' })
'  kit\Win-Maint.kit.json    {0}' -f $(if ($Break -eq 'Unsigned') { 'not signed' } elseif ($Break -eq 'Signature') { 'signed with another key' } else { 'signed with a key made for this kit only' })
