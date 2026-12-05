<#
.SYNOPSIS
    Saves a PNG of the Win-Maint window, or of the whole screen.
.DESCRIPTION
    For checking the window on a test machine. Run it inside the desktop session that shows the
    window (through winrdp: run_powershell with as_user). It makes itself DPI aware first, so the
    picture is right on scaled displays, where an ordinary capture shows only part of the screen.
.PARAMETER Path
    The PNG to write.
.PARAMETER Full
    Capture the whole screen even if the window is found.
#>
param(
    [string]$Path = (Join-Path $env:PUBLIC 'Win-Maint-test\window.png'),
    [switch]$Full
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing, System.Windows.Forms
Add-Type -Namespace WinMaintTest -Name Screen -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
[DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
[DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string cls, string title);
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, System.Text.StringBuilder s, int n);
[StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }
'@
$null = [WinMaintTest.Screen]::SetProcessDPIAware()

# The main window is titled "Win-Maint - <computer>". [NullString]::Value, because PowerShell
# passes $null to a string parameter as an empty string, which matches nothing.
$window = [IntPtr]::Zero
$handle = [IntPtr]::Zero
while (($handle = [WinMaintTest.Screen]::FindWindowEx([IntPtr]::Zero, $handle, [NullString]::Value, [NullString]::Value)) -ne [IntPtr]::Zero) {
    $title = New-Object System.Text.StringBuilder 300
    $null = [WinMaintTest.Screen]::GetWindowText($handle, $title, 300)
    if ("$title" -like 'Win-Maint - *' -and [WinMaintTest.Screen]::IsWindowVisible($handle)) { $window = $handle; break }
}

$screen = [System.Windows.Forms.SystemInformation]::VirtualScreen
$area = $screen
if ($window -ne [IntPtr]::Zero -and -not $Full) {
    $rect = New-Object WinMaintTest.Screen+RECT
    $null = [WinMaintTest.Screen]::GetWindowRect($window, [ref]$rect)
    $area = New-Object System.Drawing.Rectangle($rect.Left, $rect.Top, ($rect.Right - $rect.Left), ($rect.Bottom - $rect.Top))
}

$folder = Split-Path $Path -Parent
if ($folder -and -not (Test-Path -LiteralPath $folder)) { New-Item -ItemType Directory -Path $folder -Force | Out-Null }
$bitmap = New-Object System.Drawing.Bitmap($area.Width, $area.Height)
$graphics = [System.Drawing.Graphics]::FromImage($bitmap)
try {
    $graphics.CopyFromScreen($area.Location, [System.Drawing.Point]::Empty, $area.Size)
    $bitmap.Save($Path, [System.Drawing.Imaging.ImageFormat]::Png)
}
finally {
    $graphics.Dispose()
    $bitmap.Dispose()
}
'screen={0}x{1} shot={2}x{3} at {4},{5} window={6} -> {7}' -f $screen.Width, $screen.Height, $area.Width, $area.Height, $area.X, $area.Y, ($window -ne [IntPtr]::Zero), $Path
