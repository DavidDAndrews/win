<#
.SYNOPSIS
    Static checks for Win-Maint.ps1: parse errors, calls to commands that exist nowhere, and
    PSScriptAnalyzer (if installed). Also fails on non-ASCII characters and on LF-only lines,
    because Windows PowerShell 5.1 reads the file as ANSI.
.EXAMPLE
    pwsh -NoProfile -File tests/Test-Syntax.ps1
#>
param([string]$Path = (Join-Path (Split-Path $PSScriptRoot -Parent) 'src/Win-Maint.ps1'))
$bytes = [IO.File]::ReadAllBytes($Path)
$nonAscii = @($bytes | Where-Object { $_ -gt 127 }).Count
$text = [Text.Encoding]::ASCII.GetString($bytes)
$bareLf = [regex]::Matches($text, '(?<!\r)\n').Count
"non-ASCII bytes: $nonAscii"
"lines without CRLF: $bareLf"
$tokens = $null; $errors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
"parse errors: $($errors.Count)"
$errors | ForEach-Object { '{0}:{1} {2}' -f $_.Extent.StartLineNumber, $_.Extent.StartColumnNumber, $_.Message }
$funcs = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)
"functions: $($funcs.Count)"
# commands called that are not defined in the file and not known cmdlets (catches typos)
$defined = $funcs | ForEach-Object { $_.Name }
$calls = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() } | Where-Object { $_ } | Sort-Object -Unique
$unknown = $calls | Where-Object { $_ -notin $defined -and -not (Get-Command $_ -ErrorAction SilentlyContinue) }
"not resolvable here (Windows-only cmdlets expected): " + ($unknown -join ', ')
if (Get-Module -ListAvailable PSScriptAnalyzer) {
    Invoke-ScriptAnalyzer -Path $Path -Severity Warning, Error | Group-Object RuleName | ForEach-Object { '{0,3} {1}' -f $_.Count, $_.Name }
    Invoke-ScriptAnalyzer -Path $Path -Severity Warning, Error | Where-Object { $_.RuleName -notin 'PSAvoidUsingWriteHost','PSUseShouldProcessForStateChangingFunctions','PSUseSingularNouns','PSAvoidUsingEmptyCatchBlock','PSUseBOMForUnicodeEncodedFile' } | ForEach-Object { '{0}:{1} {2}' -f $_.Line, $_.RuleName, $_.Message } | Select-Object -First 30
}
exit ([int]($errors.Count -gt 0 -or $nonAscii -gt 0 -or $bareLf -gt 0))
