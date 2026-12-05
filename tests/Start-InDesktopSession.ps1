<#
.SYNOPSIS
    Starts a program in the signed-in user's desktop session with full admin rights.
.DESCRIPTION
    For testing the Win-Maint window from a remote admin session (WinRM, winrdp), which has no
    desktop of its own: a one-off scheduled task runs the program as the signed-in user,
    interactively and at the highest run level, so the window opens on their screen without a
    UAC prompt. Run this elevated. The task is left registered under -TaskName; remove it with
    -Remove when the test is over.
.EXAMPLE
    Start-InDesktopSession.ps1 -Execute powershell.exe -Argument '-NoProfile -ExecutionPolicy Bypass -File C:\Win-Maint\Win-Maint.ps1 -WhatIf -NoRestart -Silent'
.EXAMPLE
    Start-InDesktopSession.ps1 -TaskName Win-Maint-ui -Execute powershell.exe -Argument '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File C:\Win-Maint-test\Invoke-WindowTest.ps1 -Steps "click:Close"'
.EXAMPLE
    Start-InDesktopSession.ps1 -TaskName Win-Maint-ui -Remove
#>
param(
    [string]$Execute,
    [string]$Argument,
    [string]$WorkingDirectory,
    [string]$TaskName = 'Win-Maint-test',
    # DOMAIN\user of the desktop session; default: whoever is signed in at the console
    [string]$User = (Get-CimInstance Win32_ComputerSystem).UserName,
    [switch]$Remove
)
$ErrorActionPreference = 'Stop'
if ($Remove) {
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
    return
}
if (-not $Execute) { throw 'Give -Execute, or -Remove.' }
if (-not $User) { throw 'Nobody is signed in at the console; give -User.' }

$actionArgs = @{ Execute = $Execute }
if ($Argument) { $actionArgs['Argument'] = $Argument }
if ($WorkingDirectory) { $actionArgs['WorkingDirectory'] = $WorkingDirectory }
$action = New-ScheduledTaskAction @actionArgs
$principal = New-ScheduledTaskPrincipal -UserId $User -LogonType Interactive -RunLevel Highest
Register-ScheduledTask -TaskName $TaskName -Action $action -Principal $principal -Force | Out-Null
Start-ScheduledTask -TaskName $TaskName
'Started {0} as {1} (task {2})' -f $Execute, $User, $TaskName
