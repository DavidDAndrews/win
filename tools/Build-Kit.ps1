<#
.SYNOPSIS
    Releases the kit that the web launcher (irm <address> | iex) downloads.
.DESCRIPTION
    Builds the released files in the root of the repository from the sources in src/:

      Win-Maint.ps1        a copy of src/Win-Maint.ps1
      Win-Maint.kit.json   the kit's list: version, and name, size and SHA256 of each file
      Get-WinMaint.ps1     the launcher, with -KitUrl written in
      index.html           the same launcher, so that a GitHub Pages address without a file
                           name serves it (irm daviddandrews.github.io/win | iex)

    It stops, and writes nothing, if a script does not parse, is not ASCII with CRLF, or a
    share link is in anything it is about to write. Runs in pwsh on the Mac and in Windows
    PowerShell. GitHub Pages serves the root, so a pushed change to these files is a release;
    work in src/ reaches no machine until this has been run and its output pushed.
.EXAMPLE
    pwsh -NoProfile -File tools/Build-Kit.ps1
#>
param(
    # Where the released files go; the root of the repository unless said otherwise
    [string]$OutFolder = '',
    # Where the kit will be read from; several addresses, tried in turn, separated by |
    [string]$KitUrl = 'https://daviddandrews.github.io/win|https://raw.githubusercontent.com/DavidDAndrews/win/main'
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

# The script
$script = Read-Checked (Join-Path $source 'Win-Maint.ps1')
Assert-Parses $script 'Win-Maint.ps1'
$version = [regex]::Match($script, "(?m)^\`$ScriptVersion = '([^']+)'").Groups[1].Value
if (-not $version) { throw 'No $ScriptVersion in Win-Maint.ps1.' }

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
$list = "{`r`n  `"name`": `"Win-Maint`",`r`n  `"version`": `"$version`",`r`n  `"files`": [`r`n    { `"name`": `"Win-Maint.ps1`", `"size`": $($scriptBytes.Length), `"sha256`": `"$hash`" }`r`n  ]`r`n}`r`n"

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
'  kit address: {0}' -f $(if ($KitUrl) { $KitUrl } else { '(none: the launcher needs -Source)' })
