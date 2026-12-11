<#
.SYNOPSIS
    Releases the kit that the web launcher (irm <address> | iex) downloads.
.DESCRIPTION
    Builds the released files in the root of the repository from the sources in src/:

      Win-Maint.ps1        a copy of src/Win-Maint.ps1
      Win-Maint.kit.json   the kit's list: version, the name, size and SHA256 of each file,
                           what is new (from src/News.txt) and the signature over all of it
      Get-WinMaint.ps1     the launcher, with -KitUrl written in
      index.html           the same launcher, so that a GitHub Pages address without a file
                           name serves it (irm daviddandrews.github.io/win | iex)

    It stops, and writes nothing, if a script does not parse, is not ASCII with CRLF, a
    share link is in anything it is about to write, src/News.txt is not about this version,
    or the list cannot be signed. GitHub Pages serves the root, so a pushed change to these
    files is a release; work in src/ reaches no machine until this has been run and its
    output pushed.

    The signature. An installed Win-Maint takes a kit list only when it is signed with a key
    whose public half is in the script ($UpdateKeys), so that nobody who can change what the
    address serves can hand a machine another script. The private half is a PEM file that is
    not in the repository and must never be: -KeyFile, or the environment variable
    WINMAINT_KIT_KEY, or ~/.config/win-maint/kit-signing-key.pem. Keep a copy of it somewhere
    safe: without it no installed copy accepts a new version from its own check (the
    launcher still installs one). Signing needs PowerShell 7 (pwsh), which reads PEM files;
    the rest also runs in Windows PowerShell. The list is signed over the text that
    Get-KitSigningText of the script gives, and the result is checked here with the script's
    own functions and keys before anything is written.

    src/News.txt says what is new: the version on its first line, then one short line for
    each point (at most six are used, plain ASCII). It goes into the list as "notes", and
    the script shows it where it offers the version.
.EXAMPLE
    pwsh -NoProfile -File tools/Build-Kit.ps1
.EXAMPLE
    pwsh -NoProfile -File tools/Build-Kit.ps1 -ShowPublicKey

    Prints the public half of the signing key in the form $UpdateKeys holds, and writes
    nothing.
#>
param(
    # Where the released files go; the root of the repository unless said otherwise
    [string]$OutFolder = '',
    # Where the kit will be read from; several addresses, tried in turn, separated by |
    [string]$KitUrl = 'https://daviddandrews.github.io/win|https://raw.githubusercontent.com/DavidDAndrews/win/main',
    # The private key the kit list is signed with (PEM); see the description
    [string]$KeyFile = '',
    # Print the public half of that key, for $UpdateKeys in the script, and write nothing
    [switch]$ShowPublicKey
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$source = Join-Path $root 'src'
if (-not $OutFolder) { $OutFolder = $root }
$ascii = New-Object Text.ASCIIEncoding

function Read-Checked([string]$Path) {
    $bytes = [IO.File]::ReadAllBytes($Path)
    if (@($bytes | Where-Object { $_ -gt 127 }).Count) { throw "$Path has non-ASCII bytes." }
    $text = $ascii.GetString($bytes)
    if ([regex]::Matches($text, '(?<!\r)\n').Count) { throw "$Path has lines without CRLF." }
    return $text
}
function Assert-Parses([string]$Text, [string]$Name) {
    $tokens = $null; $errors = $null
    $null = [System.Management.Automation.Language.Parser]::ParseInput($Text, [ref]$tokens, [ref]$errors)
    if ($errors.Count) { throw ('{0} does not parse: {1}' -f $Name, $errors[0].Message) }
}

function Get-SigningKey {
    # The private key, read from its file. Nothing of it is ever written or shown.
    if (-not $KeyFile) { $KeyFile = $env:WINMAINT_KIT_KEY }
    if (-not $KeyFile) { $KeyFile = Join-Path (Join-Path (Join-Path $HOME '.config') 'win-maint') 'kit-signing-key.pem' }
    if (-not (Test-Path -LiteralPath $KeyFile)) { throw "The signing key was not found: $KeyFile. See the description of this script." }
    $rsa = [Security.Cryptography.RSA]::Create()
    if (-not ($rsa | Get-Member -Name ImportFromPem)) { throw 'Signing needs PowerShell 7 (pwsh): this PowerShell cannot read a PEM key.' }
    $rsa.ImportFromPem([IO.File]::ReadAllText($KeyFile))
    return $rsa
}

if ($ShowPublicKey) {
    $key = Get-SigningKey
    try { $key.ToXmlString($false) } finally { $key.Dispose() }
    return
}

# The script
$script = Read-Checked (Join-Path $source 'Win-Maint.ps1')
Assert-Parses $script 'Win-Maint.ps1'
$version = [regex]::Match($script, "(?m)^\`$ScriptVersion = '([^']+)'").Groups[1].Value
if (-not $version) { throw 'No $ScriptVersion in Win-Maint.ps1.' }

# The script's own functions and settings for a kit list, taken from its syntax tree (the
# script itself throws on anything but Windows): what is signed here is built and checked
# with the code that will check it on the machines.
$tokens = $null; $errors = $null
$tree = [System.Management.Automation.Language.Parser]::ParseInput($script, [ref]$tokens, [ref]$errors)
foreach ($name in 'UpdateScriptName', 'UpdateNotesMax', 'UpdateNoteLength', 'UpdateKeys') {
    $found = @($tree.FindAll({ param($node) $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $node.Left.Extent.Text -eq ('$' + $name) }, $false))
    if ($found.Count -ne 1) { throw "`$$name was not found exactly once in Win-Maint.ps1." }
    . ([scriptblock]::Create($found[0].Extent.Text))
}
foreach ($name in 'ConvertTo-KitNote', 'ConvertFrom-KitList', 'Get-KitSigningText', 'Test-KitSignature') {
    $found = @($tree.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name }, $false))
    if ($found.Count -ne 1) { throw "The function $name was not found exactly once in Win-Maint.ps1." }
    . ([scriptblock]::Create($found[0].Extent.Text))
}

# What is new: the version on the first line, then one line for each point
$newsFile = Join-Path $source 'News.txt'
if (-not (Test-Path -LiteralPath $newsFile)) { throw 'src/News.txt is missing: it says what is new in this version.' }
$newsLines = @([IO.File]::ReadAllLines($newsFile) | ForEach-Object { $_.Trim() } | Where-Object { $_ })
if ($newsLines.Count -lt 2) { throw 'src/News.txt needs the version on its first line and at least one line that says what is new.' }
if ($newsLines[0] -ne $version) { throw ('src/News.txt is about version {0}; the script is {1}. Write what is new in {1}.' -f $newsLines[0], $version) }
$notes = @($newsLines | Select-Object -Skip 1 | ForEach-Object { $_ -replace '^[-*]\s+', '' })
if ($notes.Count -gt $UpdateNotesMax) { throw ('src/News.txt has {0} points; the script shows {1} at the most.' -f $notes.Count, $UpdateNotesMax) }
foreach ($note in $notes) {
    if ((ConvertTo-KitNote $note $UpdateNoteLength) -cne $note) { throw ('A line of src/News.txt is not plain ASCII of at most {0} characters: {1}' -f $UpdateNoteLength, $note) }
}

# The launcher
$launcher = Read-Checked (Join-Path $source 'Get-WinMaint.ps1')
$slot = [regex]::Matches($launcher, "(?m)^(\s*\`$kitUrl = )''")
if ($slot.Count -ne 1) { throw 'The empty $kitUrl line was not found exactly once in Get-WinMaint.ps1.' }
if ($KitUrl -match "'") { throw '-KitUrl may not hold a quote.' }
$launcher = $launcher.Remove($slot[0].Index, $slot[0].Length).Insert($slot[0].Index, $slot[0].Groups[1].Value + "'$KitUrl'")
Assert-Parses $launcher 'Get-WinMaint.ps1'
# For a browser that opens the address: <plaintext> makes it show the rest as it is
$page = "<# <plaintext> The Win-Maint launcher. In PowerShell: irm <this address> | iex #>`r`n" + $launcher
Assert-Parses $page 'index.html'

# The list
$sha = [Security.Cryptography.SHA256]::Create()
$scriptBytes = $ascii.GetBytes($script)
$hash = ([BitConverter]::ToString($sha.ComputeHash($scriptBytes)) -replace '-', '').ToLower()
$noteText = @($notes | ForEach-Object { '    "{0}"' -f ($_ -replace '\\', '\\' -replace '"', '\"') }) -join ",`r`n"
$listHead = "{`r`n  `"name`": `"Win-Maint`",`r`n  `"version`": `"$version`",`r`n  `"files`": [`r`n    { `"name`": `"Win-Maint.ps1`", `"size`": $($scriptBytes.Length), `"sha256`": `"$hash`" }`r`n  ],`r`n  `"notes`": [`r`n$noteText`r`n  ]"

# The signature: over what the script reads out of the list, made with the private key and
# checked with the public keys in the script
$unsigned = ConvertFrom-KitList ($listHead + "`r`n}`r`n")
if ($unsigned.Problem) { throw ('The kit list is not one the script takes: {0}' -f $unsigned.Problem) }
if (@($unsigned.Notes).Count -ne $notes.Count) { throw 'The script reads other notes out of the kit list than src/News.txt holds.' }
$key = Get-SigningKey
try {
    $signature = [Convert]::ToBase64String($key.SignData([Text.Encoding]::UTF8.GetBytes((Get-KitSigningText $unsigned)), [Security.Cryptography.HashAlgorithmName]::SHA256, [Security.Cryptography.RSASignaturePadding]::Pkcs1))
}
finally { $key.Dispose() }
$list = $listHead + ",`r`n  `"signature`": `"$signature`"`r`n}`r`n"
$signed = ConvertFrom-KitList $list
if ($signed.Problem -or -not (Test-KitSignature -Text (Get-KitSigningText $signed) -Signature $signed.Signature -Keys $UpdateKeys)) {
    throw 'The signature does not check with the keys in the script ($UpdateKeys): the key file is not the key the script trusts. Nothing was written.'
}

# Nothing private may be released: no share link in anything that is written
$files = [ordered]@{ 'Win-Maint.ps1' = $script; 'Win-Maint.kit.json' = $list; 'Get-WinMaint.ps1' = $launcher; 'index.html' = $page }
foreach ($name in $files.Keys) {
    if ($files[$name] -match '(?i)sharepoint\.com/:|1drv\.ms/|onedrive\.live\.com/') {
        throw "A share link is in $name; nothing was written."
    }
}
if (-not (Test-Path -LiteralPath $OutFolder)) { $null = New-Item -ItemType Directory -Path $OutFolder -Force }
$out = (Resolve-Path -LiteralPath $OutFolder).Path
foreach ($name in $files.Keys) { [IO.File]::WriteAllText((Join-Path $out $name), $files[$name], $ascii) }

'Kit {0} written to {1}' -f $version, $out
'  Win-Maint.ps1  {0:N0} bytes  sha256 {1}' -f $scriptBytes.Length, $hash
'  signed, and checked with the keys in the script; {0} note(s) on what is new' -f $notes.Count
'  kit address: {0}' -f $(if ($KitUrl) { $KitUrl } else { '(none: the launcher needs -Source)' })
