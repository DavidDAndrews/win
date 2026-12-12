<#
.SYNOPSIS
    Static checks for Win-Maint.ps1: parse errors, calls to commands that exist nowhere, and
    PSScriptAnalyzer (if installed). Also fails on non-ASCII characters and on LF-only lines,
    because Windows PowerShell 5.1 reads the file as ANSI, and on help that Get-Help would
    not show: no help at all (a comment line directly above the help block, such as
    "#Requires", hides the whole of it) or a parameter without its description.
    And on a pipeline that Select-Object -First (or -Index) cuts short: it ends the commands
    before it by an exception, and Windows PowerShell writes a warning (ID 4100, "System
    error.") into its own event log each time. With -Wait they finish and nothing is written.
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
# The help, read the way Get-Help reads it. Where a script describes its parameters with
# .PARAMETER, every parameter needs one; the hidden ones too, because Get-Help lists them.
$help = $ast.GetHelpContent()
$helpProblems = @()
if (-not $help -or -not ([string]$help.Synopsis).Trim()) {
    $helpProblems += 'Get-Help shows no help for this file. Is a comment line directly above the help block?'
}
elseif ($ast.ParamBlock -and $help.Parameters.Count -gt 0) {
    foreach ($parameter in $ast.ParamBlock.Parameters) {
        $name = $parameter.Name.VariablePath.UserPath
        if (-not $help.Parameters.ContainsKey($name.ToUpperInvariant())) { $helpProblems += "-$name has no .PARAMETER description" }
    }
}
"help problems: $($helpProblems.Count)"
$helpProblems | ForEach-Object { '  ' + $_ }
# Select-Object -First without -Wait (in the code; a command inside a text is not one)
$commandAst = [System.Management.Automation.Language.CommandAst]
$parameterAst = [System.Management.Automation.Language.CommandParameterAst]
$cut = @($ast.FindAll({ param($n) $n -is $commandAst }, $true) | Where-Object {
        $given = @($_.CommandElements | Where-Object { $_ -is $parameterAst } | ForEach-Object { $_.ParameterName })
        $_.GetCommandName() -in 'Select-Object', 'select' -and
        @($given | Where-Object { $_ -match '^(F|Fi|Fir|Firs|First|Ind|Inde|Index)$' }).Count -gt 0 -and
        @($given | Where-Object { $_ -match '^(W|Wa|Wai|Wait)$' }).Count -eq 0
    })
"pipelines cut short (Select-Object -First without -Wait): $($cut.Count)"
$cut | ForEach-Object { '  line {0}: {1}' -f $_.Extent.StartLineNumber, $_.Extent.Text }
if (Get-Module -ListAvailable PSScriptAnalyzer) {
    Invoke-ScriptAnalyzer -Path $Path -Severity Warning, Error | Group-Object RuleName | ForEach-Object { '{0,3} {1}' -f $_.Count, $_.Name }
    Invoke-ScriptAnalyzer -Path $Path -Severity Warning, Error | Where-Object { $_.RuleName -notin 'PSAvoidUsingWriteHost','PSUseShouldProcessForStateChangingFunctions','PSUseSingularNouns','PSAvoidUsingEmptyCatchBlock','PSUseBOMForUnicodeEncodedFile' } | ForEach-Object { '{0}:{1} {2}' -f $_.Line, $_.RuleName, $_.Message } | Select-Object -First 30 -Wait
}
exit ([int]($errors.Count -gt 0 -or $nonAscii -gt 0 -or $bareLf -gt 0 -or $helpProblems.Count -gt 0 -or $cut.Count -gt 0))
