<#
.SYNOPSIS
    Drives the Win-Maint window on a test machine: clicks its buttons, waits, takes pictures.
.DESCRIPTION
    The window runs elevated, so this must run elevated too, in the same desktop session
    (Windows blocks UI automation of an elevated window from an ordinary process). Start it with
    Start-InDesktopSession.ps1. Each step is logged to <OutFolder>\steps.txt, which ends with
    DONE or ERROR.

    Steps, separated by semicolons:
      click:<button>            click a button of the window or of its Yes/No question
      waitfor:<button>:<secs>   wait until that button exists and is enabled
      wait:<secs>               wait
      shot:<name>               save <OutFolder>\<name>.png (Save-WindowShot.ps1)
      buttons                   list the window's buttons
      tick:<name>               click a tick box with the mouse; <name> is its name in the
                                script's XAML (chkVolume, chkBootCheck, chkPreview, ...)
      ticks                     list the window's tick boxes and their state
      press:<name>              click a button by its name in the XAML (btnAi, btnSave, ...);
                                for a button of the "AI key" dialog while that is open, whose
                                Close has the same text as the window's
      set:<name>:<text>         put text into a box (txtEndpoint, cmbModel, pwdKey); the text of
                                a password box is not written to steps.txt
      choose:<name>:<item>      pick an item of a list box by the start of its text
      read:<name>               note the text of a control (txtAi, txtResult, ...)
      exists:<name>             note whether a control is there, hidden or not there
    With the "AI key" dialog open, press, set, choose and read look in the dialog first.
.EXAMPLE
    Invoke-WindowTest.ps1 -Steps "waitfor:Stop:45;wait:12;click:Stop;waitfor:Yes:10;click:Yes;wait:4;shot:stopped;buttons"
#>
param(
    [Parameter(Mandatory = $true)][string]$Steps,
    [string]$OutFolder = (Join-Path $env:PUBLIC 'Win-Maint-test')
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
Add-Type -Namespace WinMaintTest -Name Ui -MemberDefinition @'
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string cls, string title);
[DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
[DllImport("user32.dll")] public static extern int GetDlgCtrlID(IntPtr h);
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
[DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
[DllImport("user32.dll")] public static extern void mouse_event(uint flags, uint dx, uint dy, uint data, UIntPtr extra);
'@

if (-not (Test-Path -LiteralPath $OutFolder)) { New-Item -ItemType Directory -Path $OutFolder -Force | Out-Null }
$logFile = Join-Path $OutFolder 'steps.txt'
$log = New-Object System.Collections.Generic.List[string]
function Add-Note([string]$Text) {
    $log.Add(('{0:HH:mm:ss.f} {1}' -f (Get-Date), $Text))
    Set-Content -LiteralPath $logFile -Value $log -Encoding ASCII
}

function Get-MainWindow {
    $element = [Windows.Automation.AutomationElement]
    foreach ($window in $element::RootElement.FindAll('Children', [Windows.Automation.Condition]::TrueCondition)) {
        if ($window.Current.Name -like 'Win-Maint - *') { $window }
    }
}

function Find-Button([string]$Name) {
    # The Yes/No question first. It is a plain Windows dialog titled Win-Maint; UI Automation
    # does not show its buttons under the WPF window, so they are found by window handle.
    $dialog = [IntPtr]::Zero
    while (($dialog = [WinMaintTest.Ui]::FindWindowEx([IntPtr]::Zero, $dialog, '#32770', 'Win-Maint')) -ne [IntPtr]::Zero) {
        foreach ($text in ('&' + $Name), $Name) {
            $button = [WinMaintTest.Ui]::FindWindowEx($dialog, [IntPtr]::Zero, 'Button', $text)
            if ($button -ne [IntPtr]::Zero) { return [pscustomobject]@{ Hwnd = $button; Dialog = $dialog } }
        }
    }
    $element = [Windows.Automation.AutomationElement]
    $condition = New-Object Windows.Automation.AndCondition(
        (New-Object Windows.Automation.PropertyCondition($element::ControlTypeProperty, [Windows.Automation.ControlType]::Button)),
        (New-Object Windows.Automation.PropertyCondition($element::NameProperty, $Name)))
    foreach ($window in @(Get-MainWindow)) {
        $button = $window.FindFirst('Descendants', $condition)
        if ($button -and $button.Current.IsEnabled) { return $button }
    }
    return $null
}

function Get-Dialog {
    # The "AI key" dialog, when it is open. Windows may list it beside the window or under it.
    $element = [Windows.Automation.AutomationElement]
    $condition = New-Object Windows.Automation.PropertyCondition($element::NameProperty, 'Win-Maint - AI key')
    $found = $element::RootElement.FindFirst('Children', $condition)
    if ($found) { return $found }
    foreach ($window in @(Get-MainWindow)) {
        $found = $window.FindFirst('Children', $condition)
        if ($found) { return $found }
    }
    return $null
}

function Find-Control([string]$Name) {
    # A control by its name in the XAML (WPF gives x:Name as the automation id): in the
    # "AI key" dialog when that is open, otherwise in the window.
    $element = [Windows.Automation.AutomationElement]
    $condition = New-Object Windows.Automation.PropertyCondition($element::AutomationIdProperty, $Name)
    $dialog = Get-Dialog
    if ($dialog) {
        $found = $dialog.FindFirst('Descendants', $condition)
        if ($found) { return $found }
    }
    foreach ($window in @(Get-MainWindow)) {
        if ($window.Current.Name -eq 'Win-Maint - AI key') { continue }
        $found = $window.FindFirst('Descendants', $condition)
        if ($found) { return $found }
    }
    return $null
}

function Get-ControlText($Control) {
    # What a control shows: its value where it has one, otherwise its name (a text block's
    # text). A password box has a value that cannot be read.
    $pattern = $null
    if ($Control.TryGetCurrentPattern([Windows.Automation.ValuePattern]::Pattern, [ref]$pattern)) {
        try { return [string]$pattern.Current.Value } catch { return '(not readable)' }
    }
    return [string]$Control.Current.Name
}

function Get-Tick([string]$Name) {
    # The tick boxes of the window, or the one with that name (WPF gives x:Name as the
    # automation id). Each comes with the window it is in.
    $element = [Windows.Automation.AutomationElement]
    $condition = New-Object Windows.Automation.PropertyCondition($element::ControlTypeProperty, [Windows.Automation.ControlType]::CheckBox)
    foreach ($window in @(Get-MainWindow)) {
        foreach ($box in $window.FindAll('Descendants', $condition)) {
            if (-not $Name -or $box.Current.AutomationId -eq $Name) { [pscustomobject]@{ Box = $box; Window = $window } }
        }
    }
}

function Get-TickState($Box) {
    [string]$Box.GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern).Current.ToggleState
}

function Wait-Button([string]$Name, [int]$Seconds) {
    $until = (Get-Date).AddSeconds($Seconds)
    do {
        $button = Find-Button $Name
        if ($button) { return $button }
        Start-Sleep -Milliseconds 400
    } while ((Get-Date) -lt $until)
    return $null
}

try {
    foreach ($step in ($Steps -split ';')) {
        $parts = $step.Trim() -split ':'
        switch ($parts[0]) {
            'wait' {
                Start-Sleep -Seconds ([int]$parts[1])
                Add-Note ('waited {0} s' -f $parts[1])
            }
            'waitfor' {
                $button = Wait-Button $parts[1] ([int]$parts[2])
                Add-Note ("waitfor '{0}': {1}" -f $parts[1], $(if ($button) { 'found' } else { 'NOT FOUND' }))
                if (-not $button) { throw ("button '{0}' did not appear" -f $parts[1]) }
            }
            'click' {
                $button = Wait-Button $parts[1] 5
                if (-not $button) { throw ("button '{0}' not found" -f $parts[1]) }
                if ($button.PSObject.Properties['Hwnd']) {
                    # WM_COMMAND to the dialog: BM_CLICK is ignored while the dialog is not active
                    $null = [WinMaintTest.Ui]::PostMessage($button.Dialog, 0x0111, [IntPtr][WinMaintTest.Ui]::GetDlgCtrlID($button.Hwnd), $button.Hwnd)
                }
                else { $button.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke() }
                Add-Note ("clicked '{0}'" -f $parts[1])
            }
            'shot' {
                $null = & (Join-Path $PSScriptRoot 'Save-WindowShot.ps1') -Path (Join-Path $OutFolder ($parts[1] + '.png'))
                Add-Note ('shot {0}' -f $parts[1])
            }
            'press' {
                $control = Find-Control $parts[1]
                if (-not $control) { throw ("control '{0}' not found" -f $parts[1]) }
                if (-not $control.Current.IsEnabled) { throw ("control '{0}' is disabled" -f $parts[1]) }
                $control.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
                Add-Note ("pressed {0} '{1}'" -f $parts[1], $control.Current.Name)
            }
            'set' {
                $control = Find-Control $parts[1]
                if (-not $control) { throw ("control '{0}' not found" -f $parts[1]) }
                # The text may hold colons (an address)
                $text = ($parts[2..($parts.Count - 1)]) -join ':'
                $control.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue($text)
                if ($control.Current.ClassName -eq 'PasswordBox') { Add-Note ('set {0}: {1} characters' -f $parts[1], $text.Length) }
                else { Add-Note ("set {0}: '{1}'" -f $parts[1], (Get-ControlText $control)) }
            }
            'choose' {
                $control = Find-Control $parts[1]
                if (-not $control) { throw ("control '{0}' not found" -f $parts[1]) }
                $wanted = ($parts[2..($parts.Count - 1)]) -join ':'
                $control.GetCurrentPattern([Windows.Automation.ExpandCollapsePattern]::Pattern).Expand()
                Start-Sleep -Milliseconds 400
                $element = [Windows.Automation.AutomationElement]
                $condition = New-Object Windows.Automation.PropertyCondition($element::ControlTypeProperty, [Windows.Automation.ControlType]::ListItem)
                $chosen = $null
                foreach ($item in $control.FindAll('Descendants', $condition)) {
                    if (-not $chosen -and $item.Current.Name -like ($wanted + '*')) { $chosen = $item }
                }
                if (-not $chosen) { throw ("'{0}' has no item that starts with '{1}'" -f $parts[1], $wanted) }
                $chosen.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern).Select()
                $picked = $chosen.Current.Name
                $control.GetCurrentPattern([Windows.Automation.ExpandCollapsePattern]::Pattern).Collapse()
                Start-Sleep -Milliseconds 300
                Add-Note ("chose '{0}' in {1}" -f $picked, $parts[1])
            }
            'read' {
                $control = Find-Control $parts[1]
                if (-not $control) { throw ("control '{0}' not found" -f $parts[1]) }
                Add-Note ("  {0} = '{1}' enabled={2}" -f $parts[1], (Get-ControlText $control), $control.Current.IsEnabled)
            }
            'exists' {
                $control = Find-Control $parts[1]
                # A collapsed control is still found; it is off the screen
                $state = if (-not $control) { 'not there' } elseif ($control.Current.IsOffscreen) { 'hidden' } else { 'there' }
                Add-Note ('  {0} is {1}' -f $parts[1], $state)
            }
            'buttons' {
                $element = [Windows.Automation.AutomationElement]
                $condition = New-Object Windows.Automation.PropertyCondition($element::ControlTypeProperty, [Windows.Automation.ControlType]::Button)
                foreach ($window in @(Get-MainWindow)) {
                    foreach ($button in $window.FindAll('Descendants', $condition)) {
                        Add-Note ("  button '{0}' enabled={1}" -f $button.Current.Name, $button.Current.IsEnabled)
                    }
                }
            }
            'tick' {
                # A real mouse click: toggling through UI Automation changes the tick without
                # the click the window reacts to
                $found = Get-Tick $parts[1] | Select-Object -First 1 -Wait
                if (-not $found) { throw ("tick box '{0}' not found" -f $parts[1]) }
                if (-not $found.Box.Current.IsEnabled) { throw ("tick box '{0}' is disabled" -f $parts[1]) }
                $null = [WinMaintTest.Ui]::SetForegroundWindow([IntPtr]$found.Window.Current.NativeWindowHandle)
                Start-Sleep -Milliseconds 300
                $point = $found.Box.GetClickablePoint()
                $null = [WinMaintTest.Ui]::SetCursorPos([int]$point.X, [int]$point.Y)
                [WinMaintTest.Ui]::mouse_event(0x0002, 0, 0, 0, [UIntPtr]::Zero)
                [WinMaintTest.Ui]::mouse_event(0x0004, 0, 0, 0, [UIntPtr]::Zero)
                Start-Sleep -Milliseconds 400
                Add-Note ("clicked tick box '{0}': now {1}" -f $parts[1], (Get-TickState $found.Box))
            }
            'ticks' {
                foreach ($found in @(Get-Tick '')) {
                    $box = $found.Box.Current
                    Add-Note ("  tick box {0} '{1}' {2} enabled={3}" -f $box.AutomationId, $box.Name, (Get-TickState $found.Box), $box.IsEnabled)
                }
            }
            default { throw ("unknown step '{0}'" -f $step) }
        }
    }
    Add-Note 'DONE'
}
catch { Add-Note ('ERROR ' + $_.Exception.Message) }
