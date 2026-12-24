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

    It also holds, because it has a folder to try them in, the cases of what empties a
    recycle bin (Remove-EntryTree): a deleted file or folder goes with everything in it, a
    link in it goes as a link and what it points at stays, and what cannot be deleted is
    counted.

    On Windows it also holds the cases of the delete by handle (WinMaint.HandleDelete),
    which is what the Cleanup step deletes with there: a path longer than most programs
    take, a folder deeper than the delete goes, links of every kind, the files of a folder
    by age and by name (Remove-OldFiles), a folder removed outright (Remove-Folder), a link
    on the way to a folder, a folder that somebody swaps for a link while the delete is
    under way, and what happens where the delete by handle cannot be compiled. For the
    swap it holds a file with an oplock: the delete stands still at that file until the
    test has made the swap. Run it as administrator there (a symbolic link needs that) and
    with a work folder on a drive of the machine. With -ScriptPath and a version before
    the delete by handle (up to 2026.12.17.1) these cases fail, as they should.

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
    'Restore-InstalledKit', 'Clear-UpdateAside', 'Save-PublishedKit', 'Remove-EntryTree',
    'Initialize-HandleDelete', 'Remove-OldFiles', 'Remove-Folder', 'Format-Size'
# What only a version before the delete by handle has (up to 2026.12.17.1), and needs for
# its delete: taken along when it is there, so that the cases of the delete by handle can
# be run against such a version with -ScriptPath, to see them fail
$former = @('Test-FolderEmpty')
$loaded = @{}
# The text of each function too: the swap cases run the delete in a second runspace
$source = @{}
foreach ($f in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $false)) {
    if ($f.Name -in $wanted -or $f.Name -in $former) { . ([scriptblock]::Create($f.Extent.Text)); $loaded[$f.Name] = $true; $source[$f.Name] = $f.Extent.Text }
}
# What the delete by handle is compiled from, and the links the clean-up has named: a
# script without them fails its checks below, it does not stop the test
$later = '$HandleDeleteSource', '$CleanupLinks'
$absent = @()
foreach ($name in @('$ScriptVersion', '$UpdateListName', '$UpdateScriptName', '$UpdateCheckSeconds', '$UpdateFileSeconds', '$UpdateNotesMax', '$UpdateNoteLength', '$UpdateKeys', '$UpdateAsideSuffix') + $later) {
    $a = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq $name }, $false) | Select-Object -First 1 -Wait
    if (-not $a) {
        if ($name -in $later) { $absent += $name; continue }
        throw "$name is not in the script."
    }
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
foreach ($name in $absent) { Test-That ('{0} is in the script' -f $name) $false }

# What the functions of the Cleanup step ask and say, kept for the checks: the question
# before a deletion (Confirm-Action; $script:answer is what it is answered) and the lines
# for the log (Write-Info), each with its colour
$script:asked = New-Object System.Collections.Generic.List[string]
$script:said = New-Object System.Collections.Generic.List[string]
$script:answer = $true
function Confirm-Action {
    param([string]$Target, [string]$Action)
    $script:asked.Add(('{0}|{1}' -f $Target, $Action))
    return $script:answer
}
function Write-Info {
    param([string]$Message, [string]$ForegroundColor = 'Gray')
    $script:said.Add(('{0}|{1}' -f $ForegroundColor, $Message))
}

# --- For the cases of the delete by handle (Windows only)
$onWindows = [IO.Path]::DirectorySeparatorChar -eq '\'

# What the test itself needs of Windows (C# 5, the compiler Windows PowerShell 5.1 has): a
# folder made into a junction as it stands, which is what somebody does who swaps a folder
# for a link, and a file with an oplock. Windows tells the holder of an oplock when
# somebody else opens the file, and that open waits until the holder lets go; so a delete
# stands still at that file for as long as the test wants.
$testHelperSource = @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

namespace WinMaintTest
{
    public static class Link
    {
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern IntPtr CreateFileW(string name, uint access, uint share, IntPtr security, uint disposition, uint flags, IntPtr template);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool DeviceIoControl(IntPtr handle, uint code, byte[] input, int inputSize, IntPtr output, int outputSize, out int returned, IntPtr overlapped);

        [DllImport("kernel32.dll")]
        private static extern bool CloseHandle(IntPtr handle);

        // Makes the folder at path, which must be empty, a junction to target
        public static void SetJunction(string path, string target)
        {
            byte[] substitute = Encoding.Unicode.GetBytes("\\??\\" + target);
            byte[] print = Encoding.Unicode.GetBytes(target);
            int names = substitute.Length + 2 + print.Length + 2;
            byte[] data = new byte[16 + names];
            // The tag of a junction, the length of what follows, and where the two names are
            BitConverter.GetBytes(0xA0000003).CopyTo(data, 0);
            BitConverter.GetBytes((ushort)(8 + names)).CopyTo(data, 4);
            BitConverter.GetBytes((ushort)0).CopyTo(data, 8);
            BitConverter.GetBytes((ushort)substitute.Length).CopyTo(data, 10);
            BitConverter.GetBytes((ushort)(substitute.Length + 2)).CopyTo(data, 12);
            BitConverter.GetBytes((ushort)print.Length).CopyTo(data, 14);
            substitute.CopyTo(data, 16);
            print.CopyTo(data, 16 + substitute.Length + 2);
            // For writing, as the link it would be, a folder
            IntPtr handle = CreateFileW(path, 0x40000000, 7, IntPtr.Zero, 3, 0x02200000, IntPtr.Zero);
            if (handle == new IntPtr(-1)) { throw new Win32Exception(Marshal.GetLastWin32Error()); }
            try
            {
                int returned;
                if (!DeviceIoControl(handle, 0x000900A4, data, data.Length, IntPtr.Zero, 0, out returned, IntPtr.Zero)) { throw new Win32Exception(Marshal.GetLastWin32Error()); }
            }
            finally
            {
                CloseHandle(handle);
            }
        }
    }

    public static class Folder
    {
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern IntPtr CreateFileW(string name, uint access, uint share, IntPtr security, uint disposition, uint flags, IntPtr template);

        [DllImport("kernel32.dll")]
        private static extern bool CloseHandle(IntPtr handle);

        // Whether a folder can be opened the way a program opens the folder it works in:
        // shared for reading and writing, not for deleting. It cannot while somebody else
        // has the folder open with the right to delete it.
        public static bool CanEnter(string path)
        {
            IntPtr handle = CreateFileW(path, 0x00100001, 3, IntPtr.Zero, 3, 0x02000000, IntPtr.Zero);
            if (handle == new IntPtr(-1)) { return false; }
            CloseHandle(handle);
            return true;
        }
    }

    public sealed class Oplock : IDisposable
    {
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern IntPtr CreateFileW(string name, uint access, uint share, IntPtr security, uint disposition, uint flags, IntPtr template);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool DeviceIoControl(IntPtr handle, uint code, IntPtr input, int inputSize, IntPtr output, int outputSize, IntPtr returned, IntPtr overlapped);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool SetFileInformationByHandle(IntPtr handle, int infoClass, IntPtr info, int size);

        [DllImport("kernel32.dll")]
        private static extern bool CloseHandle(IntPtr handle);

        private IntPtr handle;
        private IntPtr pending;
        private ManualResetEvent broken = new ManualResetEvent(false);

        // Opens the file and asks for an oplock on it. Not to be had while somebody else
        // has the file open.
        public Oplock(string path)
        {
            // To read and to delete (for MoveTo), shared with everybody, not waiting
            handle = CreateFileW(path, 0x80010000, 7, IntPtr.Zero, 3, 0x40000000, IntPtr.Zero);
            if (handle == new IntPtr(-1))
            {
                handle = IntPtr.Zero;
                throw new Win32Exception(Marshal.GetLastWin32Error());
            }
            NativeOverlapped state = new NativeOverlapped();
            state.EventHandle = broken.SafeWaitHandle.DangerousGetHandle();
            pending = Marshal.AllocHGlobal(Marshal.SizeOf(typeof(NativeOverlapped)));
            Marshal.StructureToPtr(state, pending, false);
            // A batch oplock: the request is answered when somebody else opens the file
            if (!DeviceIoControl(handle, 0x00090008, IntPtr.Zero, 0, IntPtr.Zero, 0, IntPtr.Zero, pending))
            {
                int error = Marshal.GetLastWin32Error();
                if (error != 997)
                {
                    Dispose();
                    throw new Win32Exception(error);
                }
            }
        }

        // Whether somebody else has opened the file by now; that open waits until Dispose
        public bool WaitBroken(int milliseconds)
        {
            return broken.WaitOne(milliseconds);
        }

        // Moves the file through the handle it is held by, which no oplock stands in the
        // way of. path: where to, in full.
        public void MoveTo(string path)
        {
            byte[] name = Encoding.Unicode.GetBytes(path);
            int at = 2 * IntPtr.Size + 4;
            int size = at + name.Length + 2;
            IntPtr info = Marshal.AllocHGlobal(size);
            try
            {
                for (int i = 0; i < size; i++) { Marshal.WriteByte(info, i, 0); }
                Marshal.WriteInt32(info, 2 * IntPtr.Size, name.Length);
                Marshal.Copy(name, 0, new IntPtr(info.ToInt64() + at), name.Length);
                if (!SetFileInformationByHandle(handle, 3, info, size)) { throw new Win32Exception(Marshal.GetLastWin32Error()); }
            }
            finally
            {
                Marshal.FreeHGlobal(info);
            }
        }

        // Lets go of the file: whoever waits to open it goes on
        public void Dispose()
        {
            if (handle != IntPtr.Zero)
            {
                CloseHandle(handle);
                handle = IntPtr.Zero;
            }
        }
    }
}
'@

function New-TestFolder {
    # A folder of the test; its path
    param([string]$Path)
    $null = New-Item -ItemType Directory -Path $Path -Force
    return $Path
}

function New-TestFile {
    # A file of the test, last written -Days days ago when that is given
    param([string]$Path, [int]$Days = 0)
    [IO.File]::WriteAllText($Path, 'x')
    if ($Days -gt 0) { [IO.File]::SetLastWriteTimeUtc($Path, [DateTime]::UtcNow.AddDays(-$Days)) }
}

function Invoke-TestCommand {
    # A command of cmd.exe that a test needs (mklink, attrib); what it says is not wanted.
    # An error it writes must not stop the test: the check after it says what is missing.
    $ErrorActionPreference = 'Continue'
    $null = & cmd.exe /c @args 2>&1
}

function Invoke-SwapCase {
    # Runs -Call, a command of the Cleanup step on -Path, in a second runspace, while this
    # one holds an oplock on the file -Watch: the delete stands still when it comes to open
    # that file. Once the file -Marker has gone (the delete has come that far) -Swap is
    # run, with the oplock as its argument, and then the oplock is given up, so that the
    # delete goes on. What happened: Armed (the oplock was to be had), Broke (somebody
    # opened the file), Stood (the delete had deleted the marker and was not through),
    # Swapped, Done (the delete came to its end), Problem.
    param([string]$Call, [string]$Path, [string]$Watch, [string]$Marker, [scriptblock]$Swap)
    $result = @{ Armed = $false; Broke = $false; Stood = $false; Swapped = $false; Done = $false; Problem = '' }
    $lock = $null
    for ($attempt = 0; $attempt -lt 20 -and -not $lock; $attempt++) {
        # A virus scanner may still have the new file open: no oplock is to be had until it lets go
        try { $lock = New-Object WinMaintTest.Oplock($Watch) }
        catch { $result.Problem = 'no oplock: ' + $_.Exception.Message; Start-Sleep -Milliseconds 250 }
    }
    if (-not $lock) { return $result }
    $result.Armed = $true
    $result.Problem = ''
    $shell = [powershell]::Create()
    try {
        $compiledFrom = Get-Variable -Name HandleDeleteSource -ValueOnly -ErrorAction SilentlyContinue
        [void]$shell.AddScript($script:deleteText + "`r`n" + $Call).AddArgument($compiledFrom).AddArgument($Path)
        $busy = $shell.BeginInvoke()
        $until = (Get-Date).AddSeconds(30)
        while (-not $result.Broke -and -not $busy.IsCompleted -and (Get-Date) -lt $until) { $result.Broke = $lock.WaitBroken(100) }
        if ($result.Broke) {
            while ([IO.File]::Exists($Marker) -and -not $busy.IsCompleted -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 20 }
            Start-Sleep -Milliseconds 300
            $result.Stood = (-not [IO.File]::Exists($Marker)) -and (-not $busy.IsCompleted)
            try { & $Swap $lock; $result.Swapped = $true } catch { $result.Problem = 'the swap: ' + $_.Exception.Message }
        }
        $lock.Dispose()
        $lock = $null
        $result.Done = $busy.AsyncWaitHandle.WaitOne(60000)
        if ($result.Done) { $null = $shell.EndInvoke($busy) } else { $shell.Stop() }
        if ($shell.Streams.Error.Count -gt 0) { $result.Problem = ($result.Problem + ' ' + (@($shell.Streams.Error | ForEach-Object { [string]$_ }) -join '; ')).Trim() }
    }
    catch { $result.Problem = ($result.Problem + ' ' + $_.Exception.Message).Trim() }
    finally {
        if ($lock) { $lock.Dispose() }
        $shell.Dispose()
    }
    return $result
}

function Get-SwapText {
    # What a swap case found, for the line of a check that failed
    param($Case, [bool]$There)
    return ('oplock: {0}; opened: {1}; the delete stood at it: {2}; swapped: {3}; finished: {4}; the file behind the link is there: {5}; {6}' -f $Case.Armed, $Case.Broke, $Case.Stood, $Case.Swapped, $Case.Done, $There, $Case.Problem)
}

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

    # What empties a recycle bin: a deleted file, or a deleted folder with everything in
    # it, and never what a link in it points at
    if ($loaded.ContainsKey('Remove-EntryTree')) {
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

    # Elsewhere than on Windows the delete by handle cannot run, but it can be compiled: a
    # slip in it shows here already
    $compiledFrom = Get-Variable -Name HandleDeleteSource -ValueOnly -ErrorAction SilentlyContinue
    if (-not $onWindows -and $compiledFrom) {
        $why = ''
        try { Add-Type -TypeDefinition $compiledFrom -Language CSharp -ErrorAction Stop } catch { $why = $_.Exception.Message }
        Test-That 'the delete by handle compiles here too, though it runs only on Windows' ([bool]('WinMaint.HandleDelete' -as [type])) $why
    }

    # --- The delete by handle. On Windows the Cleanup step deletes with nothing else: every
    # folder is opened from the folder it is in and never by its path, and what a handle is
    # open on decides what is done with it. So a folder that somebody swaps for a link
    # while the delete is under way cannot lead it to another place, and neither can a
    # link that is on the way to a folder from the start.
    if ($onWindows -and $loaded.ContainsKey('Remove-EntryTree') -and $loaded.ContainsKey('Remove-OldFiles') -and $loaded.ContainsKey('Remove-Folder')) {
        $ready = $false
        if ($loaded.ContainsKey('Initialize-HandleDelete')) { try { $ready = [bool](Initialize-HandleDelete) } catch { $ready = $false } }
        Test-That 'the delete by handle is there' ($ready -and [bool]('WinMaint.HandleDelete' -as [type])) (@($script:said) -join ' / ')
        $helped = $true
        try { if (-not ('WinMaintTest.Oplock' -as [type])) { Add-Type -TypeDefinition $testHelperSource -Language CSharp -ErrorAction Stop } }
        catch { $helped = $false; Test-That 'the helpers of the test compile' $false $_.Exception.Message }

        # The delete as the swap cases run it, in a runspace of its own: the functions of
        # the script, and no questions asked
        $lines = @('$HandleDeleteSource = $args[0]', '$CleanupLinks = @{}', 'function Confirm-Action { return $true }', 'function Write-Info { }')
        foreach ($name in 'Initialize-HandleDelete', 'Remove-EntryTree', 'Remove-OldFiles', 'Remove-Folder', 'Format-Size', 'Test-FolderEmpty') {
            if ($source.ContainsKey($name)) { $lines += $source[$name] }
        }
        $script:deleteText = $lines -join "`r`n"

        $bin = New-TestFolder (Join-Path $WorkFolder 'bin2')
        # What the links of these cases point at. It must all still be there afterwards.
        $kept = New-TestFolder (Join-Path $WorkFolder 'kept2')
        $keptFolder = New-TestFolder (Join-Path $kept 'folder')
        $witness = Join-Path $keptFolder 'still-here.txt'
        New-TestFile $witness
        $keptFile = Join-Path $kept 'a-file.txt'
        [IO.File]::WriteAllText($keptFile, 'what the file holds')

        # A path longer than Windows takes from most programs (260 characters)
        $tree = Join-Path $bin '$RLONG01'
        $long = $tree
        while ($long.Length -lt 700) { $long = Join-Path $long ('a folder with a long name ' + ('x' * 60)) }
        $made = $false
        try {
            $null = [IO.Directory]::CreateDirectory('\\?\' + $long)
            [IO.File]::WriteAllText(('\\?\' + (Join-Path $long 'at the end.txt')), 'x')
            $made = [IO.File]::Exists('\\?\' + (Join-Path $long 'at the end.txt'))
        }
        catch { $made = $false }
        $left = -1
        try { $left = Remove-EntryTree -Path $tree } catch { $left = -2 }
        Test-That 'a deleted folder with a path of more than 700 characters in it goes' ($made -and $left -eq 0 -and -not [IO.Directory]::Exists($tree)) ('made: {0}; {1} left' -f $made, $left)

        # A folder 2,400 folders deep, each in the one before it. It is made from the top, by
        # moving what there is to the end of a new chain of folders, so that no path is long
        # while it is made: somebody can make such a folder on purpose in a moment, in a
        # folder of their own that the clean-up goes through. Every call on a folder costs
        # Windows the more the deeper the folder is, so the delete goes 2,000 folders down
        # and no further: what is deeper stays, and is counted. It does not call itself for
        # every folder either, which such a folder would bring down.
        $tree = Join-Path $bin '$RDEEP01'
        $deep = New-TestFolder (Join-Path $WorkFolder 'deep')
        New-TestFile (Join-Path $deep 'at the bottom.txt')
        $chain = Join-Path $WorkFolder 'chain'
        $end = $chain
        for ($i = 0; $i -lt 39; $i++) { $end = Join-Path $end 'd' }
        $why = ''
        try {
            for ($round = 0; $round -lt 60; $round++) {
                $null = [IO.Directory]::CreateDirectory($end)
                [IO.Directory]::Move($deep, (Join-Path $end 'd'))
                [IO.Directory]::Move($chain, $deep)
            }
            [IO.Directory]::Move($deep, $tree)
        }
        catch { $why = 'not made: ' + $_.Exception.Message }
        $left = -1
        $watch.Restart()
        if (-not $why) { try { $left = Remove-EntryTree -Path $tree } catch { $why = $_.Exception.Message } }
        $took = $watch.Elapsed.TotalSeconds
        $bottom = '\\?\' + $tree + ('\d' * 2400) + '\at the bottom.txt'
        Test-That 'a folder 2,400 folders deep is left as it is, and counted, in no time' (-not $why -and $left -ge 1 -and $took -lt 60 -and [IO.File]::Exists($bottom)) ('{0} left after {1:N1} s; {2}' -f $left, $took, $why)
        # In two halves it is not that deep
        $half = Join-Path $bin '$RDEEP02'
        $left = -1
        try {
            [IO.Directory]::Move(('\\?\' + $tree + ('\d' * 1200)), ('\\?\' + $half))
            $left = (Remove-EntryTree -Path $tree) + (Remove-EntryTree -Path $half)
        }
        catch { $why = $_.Exception.Message }
        Test-That 'and each half of it, 1,200 folders deep, goes' ($left -eq 0 -and -not [IO.Directory]::Exists($tree) -and -not [IO.Directory]::Exists($half)) ('{0} left; {1}' -f $left, $why)

        # Links of every kind in a deleted folder: each goes as the link it is, and what it
        # points at stays as it was. The junction is marked read-only, and so is the folder
        # it points at: the mark comes off the link, which is deleted, and not off the folder.
        # The file with a second name in the deleted folder is read-only too. That mark is
        # the file's own, whichever name it is asked by, and the file keeps it.
        $tree = New-TestFolder (Join-Path $bin '$RLINKS1')
        [IO.File]::SetAttributes($keptFile, [IO.FileAttributes]::ReadOnly)
        Invoke-TestCommand mklink (Join-Path $tree 'to-a-file') $keptFile
        Invoke-TestCommand mklink /D (Join-Path $tree 'to-a-folder') $keptFolder
        Invoke-TestCommand mklink /H (Join-Path $tree 'second-name') $keptFile
        Invoke-TestCommand mklink /J (Join-Path $tree 'junction') $keptFolder
        Invoke-TestCommand attrib +R /L (Join-Path $tree 'junction')
        [IO.File]::SetAttributes($keptFolder, ([IO.FileAttributes]::ReadOnly -bor [IO.FileAttributes]::Directory))
        $made = @('to-a-file', 'to-a-folder', 'second-name', 'junction' | Where-Object { -not (Test-Path -LiteralPath (Join-Path $tree $_)) })
        $marked = [bool]([IO.File]::GetAttributes((Join-Path $tree 'junction')) -band [IO.FileAttributes]::ReadOnly)
        $left = Remove-EntryTree -Path $tree
        $intact = [IO.File]::Exists($witness) -and [IO.File]::ReadAllText($keptFile) -eq 'what the file holds' -and [bool]([IO.File]::GetAttributes($keptFolder) -band [IO.FileAttributes]::ReadOnly) -and [bool]([IO.File]::GetAttributes($keptFile) -band [IO.FileAttributes]::ReadOnly)
        [IO.File]::SetAttributes($keptFolder, [IO.FileAttributes]::Directory)
        [IO.File]::SetAttributes($keptFile, [IO.FileAttributes]::Normal)
        Test-That 'a link to a file, a link to a folder, a second name of a file and a read-only junction go as what they are' ($made.Count -eq 0 -and $marked -and $left -eq 0 -and -not [IO.Directory]::Exists($tree) -and $intact) ('not made: {0}; junction read-only: {1}; {2} left; what they point at is as it was: {3}' -f ($made -join ', '), $marked, $left, $intact)

        # What a link leads to is never deleted: the folder an entry is in is reached from
        # the drive, folder by folder, and none of them may be a link
        $way = Join-Path $bin 'way'
        Invoke-TestCommand mklink /J $way $kept
        $behind = Join-Path (Join-Path $way 'folder') 'still-here.txt'
        $through = [IO.File]::Exists($behind)
        $left = Remove-EntryTree -Path $behind
        Test-That 'an entry that a link leads to is left alone, and counted' ($through -and $left -ge 1 -and [IO.File]::Exists($witness)) ('link made: {0}; {1} left; file there: {2}' -f $through, $left, [IO.File]::Exists($witness))
        if ([IO.Directory]::Exists($way)) { [IO.Directory]::Delete($way) }

        # A folder that is swapped for a link while the delete is under way. The delete has
        # listed the folder "sub" and stands at its first file, which the test holds with
        # an oplock. The test takes the files out of the folder and makes a junction of it,
        # to a folder with a file of the same name as the next one on the delete's list:
        # once as it stands, and once by moving it away and putting a junction in its place.
        # A delete that goes by paths now deletes the file behind the junction.
        $number = 0
        foreach ($how in 'made a junction as it stands', 'moved away, with a junction in its place') {
            $number++
            if (-not $helped) { continue }
            $victim = New-TestFolder (Join-Path $WorkFolder ('victim{0}' -f $number))
            $precious = Join-Path $victim 'b-decoy.txt'
            New-TestFile $precious
            $away = New-TestFolder (Join-Path $WorkFolder ('away{0}' -f $number))
            $tree = New-TestFolder (Join-Path $bin ('$RSWAP0{0}' -f $number))
            $sub = New-TestFolder (Join-Path $tree 'sub')
            New-TestFile (Join-Path $tree '0-first.txt')
            New-TestFile (Join-Path $sub 'a-watch.txt')
            New-TestFile (Join-Path $sub 'b-decoy.txt')
            $asItStands = ($number -eq 1)
            $swap = {
                param($held)
                $held.MoveTo((Join-Path $away 'a-watch.txt'))
                [IO.File]::Move((Join-Path $sub 'b-decoy.txt'), (Join-Path $away 'b-decoy.txt'))
                if (-not $asItStands) {
                    [IO.Directory]::Move($sub, (Join-Path $away 'sub'))
                    $null = [IO.Directory]::CreateDirectory($sub)
                }
                [WinMaintTest.Link]::SetJunction($sub, $victim)
            }
            $case = Invoke-SwapCase -Call 'Remove-EntryTree -Path $args[1]' -Path $tree -Watch (Join-Path $sub 'a-watch.txt') -Marker (Join-Path $tree '0-first.txt') -Swap $swap
            $there = [IO.File]::Exists($precious)
            Test-That ('a folder that is {0} while its files are being deleted leads the delete nowhere' -f $how) ($case.Armed -and $case.Broke -and $case.Stood -and $case.Swapped -and $case.Done -and $there) (Get-SwapText $case $there)
            if ([IO.Directory]::Exists($sub)) { try { [IO.Directory]::Delete($sub) } catch { Write-Verbose 'The junction of a swap case is left for the end.' } }
        }

        # --- The files of a folder by age and by name (Remove-OldFiles)
        $script:asked.Clear(); $script:said.Clear(); $script:answer = $true
        $top = New-TestFolder (Join-Path $WorkFolder 'old')
        New-TestFile (Join-Path $top 'old-a.tmp') -Days 10
        New-TestFile (Join-Path $top 'new-b.tmp')
        New-TestFile (Join-Path $top 'old-c.log') -Days 10
        New-TestFile (Join-Path (New-TestFolder (Join-Path $top 'emptied')) 'old-d.tmp') -Days 10
        $mixed = New-TestFolder (Join-Path $top 'mixed')
        New-TestFile (Join-Path $mixed 'new-e.tmp')
        New-TestFile (Join-Path $mixed 'old-f.tmp') -Days 10
        $null = New-TestFolder (Join-Path (Join-Path $top 'empty') 'and-empty')
        New-TestFile (Join-Path $top 'old-read-only.tmp') -Days 10
        [IO.File]::SetAttributes((Join-Path $top 'old-read-only.tmp'), [IO.FileAttributes]::ReadOnly)
        New-TestFile (Join-Path $top 'old-hidden.tmp') -Days 10
        [IO.File]::SetAttributes((Join-Path $top 'old-hidden.tmp'), ([IO.FileAttributes]::Hidden -bor [IO.FileAttributes]::System))
        Remove-OldFiles -Path $top -OlderThanDays 5
        $there = @('old-a.tmp', 'old-c.log', 'emptied\old-d.tmp', 'mixed\old-f.tmp', 'old-read-only.tmp', 'old-hidden.tmp' | Where-Object { Test-Path -LiteralPath (Join-Path $top $_) })
        $missing = @('new-b.tmp', 'mixed\new-e.tmp' | Where-Object { -not (Test-Path -LiteralPath (Join-Path $top $_)) })
        Test-That 'files older than the limit go, read-only and hidden ones too, and newer ones stay' ($there.Count -eq 0 -and $missing.Count -eq 0) ('still there: {0}; gone: {1}' -f ($there -join ', '), ($missing -join ', '))
        Test-That 'folders that are left empty go; the folder itself and one that still holds a file stay' (-not [IO.Directory]::Exists((Join-Path $top 'emptied')) -and -not [IO.Directory]::Exists((Join-Path $top 'empty')) -and [IO.Directory]::Exists($mixed) -and [IO.Directory]::Exists($top))
        Test-That 'one question for the folder, with what is to go' ((@($script:asked) -join ' / ') -eq ($top + '|Delete 6 file(s) older than 5 day(s), 0 KB')) (@($script:asked) -join ' / ')
        Test-That 'and one line that says what went' ((@($script:said) -join ' / ') -eq ('Gray|' + $top + ': 6 file(s), 0 KB')) (@($script:said) -join ' / ')

        # Windows gives every remote desktop session a temporary folder of its own: a folder
        # named by a number in the temporary folder of the account. It is empty most of the
        # time and has to be there. A run in such a session deleted its own, and everything
        # it compiled afterwards failed (up to 2026.12.23.3).
        foreach ($keep in $true, $false) {
            $temp = New-TestFolder (Join-Path $WorkFolder ('session-temp-' + $keep))
            $null = New-TestFolder (Join-Path $temp '3')
            New-TestFile (Join-Path (New-TestFolder (Join-Path $temp '12')) 'old.tmp') -Days 3
            $null = New-TestFolder (Join-Path (Join-Path $temp 'setup') '4')
            $null = New-TestFolder (Join-Path $temp '3a')
            New-TestFile (Join-Path $temp 'old.tmp') -Days 3
            if ($keep) { Remove-OldFiles -Path $temp -OlderThanDays 1 -KeepSessionFolder } else { Remove-OldFiles -Path $temp -OlderThanDays 1 }
            $left = @(Get-ChildItem -LiteralPath $temp -Recurse -Force | Sort-Object FullName | ForEach-Object { $_.FullName.Substring($temp.Length + 1) }) -join ', '
            if ($keep) { Test-That 'the temporary folder of a session stays when it is empty, and only that; old files in it go' ($left -eq '12, 3') $left }
            else { Test-That 'elsewhere a folder named by a number goes like any other' ($left -eq '') $left }
        }

        $script:asked.Clear(); $script:said.Clear()
        $logs = New-TestFolder (Join-Path $WorkFolder 'logs')
        New-TestFile (Join-Path $logs 'a.log') -Days 1
        New-TestFile (Join-Path $logs 'b.txt') -Days 1
        New-TestFile (Join-Path $logs 'c.log.bak') -Days 1
        New-TestFile (Join-Path (New-TestFolder (Join-Path $logs 'inner')) 'd.LOG') -Days 1
        Remove-OldFiles -Path $logs -Filter '*.log'
        $names = @(Get-ChildItem -LiteralPath $logs -Recurse -Force | Sort-Object FullName | ForEach-Object { $_.FullName.Substring($logs.Length + 1) }) -join ', '
        Test-That 'with a pattern for the name only the files that fit it go' ($names -eq 'b.txt, c.log.bak' -and (@($script:asked) -join ' / ') -eq ($logs + '|Delete 2 file(s), 0 KB')) ('{0} | {1}' -f $names, (@($script:asked) -join ' / '))

        $script:asked.Clear(); $script:said.Clear(); $script:answer = $false
        $shown = New-TestFolder (Join-Path $WorkFolder 'preview')
        New-TestFile (Join-Path $shown 'old.tmp') -Days 3
        Remove-OldFiles -Path $shown -OlderThanDays 1
        $script:answer = $true
        Test-That 'a preview asks, with what a run would delete, and deletes nothing' ((@($script:asked) -join ' / ') -eq ($shown + '|Delete 1 file(s) older than 1 day(s), 0 KB') -and [IO.File]::Exists((Join-Path $shown 'old.tmp')) -and $script:said.Count -eq 0) ('{0} | {1}' -f (@($script:asked) -join ' / '), (@($script:said) -join ' / '))

        $script:asked.Clear(); $script:said.Clear()
        $used = New-TestFolder (Join-Path $WorkFolder 'in-use')
        New-TestFile (Join-Path $used 'free.tmp') -Days 3
        $stays = Join-Path (New-TestFolder (Join-Path $used 'holder')) 'held.tmp'
        New-TestFile $stays -Days 3
        $hold = [IO.File]::Open($stays, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
        try { Remove-OldFiles -Path $used -OlderThanDays 1 } finally { $hold.Dispose() }
        Test-That 'a file that a program holds open stays, with its folder, and the line says what went, of how many' ([IO.File]::Exists($stays) -and -not [IO.File]::Exists((Join-Path $used 'free.tmp')) -and (@($script:said) -join ' / ') -eq ('Gray|' + $used + ': 1 of 2 file(s), 0 KB of 0 KB (the rest is in use, or protected)')) (@($script:said) -join ' / ')

        # A pattern for the folders, as for the temporary files of every profile, and links
        # on the way: "cid" is a link to a folder elsewhere; "dee" is one too, hidden and
        # marked as system, as Windows marks its own links for older programs (Default
        # User, All Users); and the cache of "eve" is itself a link. What a link leads to
        # is not cleaned up, and the link is named, once, unless it is one of Windows' own.
        $script:asked.Clear(); $script:said.Clear()
        $homes = New-TestFolder (Join-Path $WorkFolder 'homes')
        $apart = New-TestFolder (Join-Path $WorkFolder 'apart')
        foreach ($name in 'ada', 'ben') { New-TestFile (Join-Path (New-TestFolder (Join-Path (Join-Path $homes $name) 'cache')) 'old.tmp') -Days 3 }
        foreach ($name in 'cid', 'dee') {
            New-TestFile (Join-Path (New-TestFolder (Join-Path (Join-Path $apart $name) 'cache')) 'old.tmp') -Days 3
            Invoke-TestCommand mklink /J (Join-Path $homes $name) (Join-Path $apart $name)
        }
        Invoke-TestCommand attrib +H +S /L (Join-Path $homes 'dee')
        New-TestFile (Join-Path (New-TestFolder (Join-Path $apart 'eve-cache')) 'old.tmp') -Days 3
        $null = New-TestFolder (Join-Path $homes 'eve')
        Invoke-TestCommand mklink /J (Join-Path (Join-Path $homes 'eve') 'cache') (Join-Path $apart 'eve-cache')
        $linked = @('cid\cache\old.tmp', 'dee\cache\old.tmp', 'eve\cache\old.tmp' | Where-Object { -not (Test-Path -LiteralPath (Join-Path $homes $_)) })
        Remove-OldFiles -Path (Join-Path $homes '*\cache') -OlderThanDays 1
        $there = @('ada\cache\old.tmp', 'ben\cache\old.tmp' | Where-Object { Test-Path -LiteralPath (Join-Path $homes $_) })
        $missing = @('cid\cache\old.tmp', 'dee\cache\old.tmp', 'eve-cache\old.tmp' | Where-Object { -not (Test-Path -LiteralPath (Join-Path $apart $_)) })
        Test-That 'a pattern for the folders: each real one is cleaned, and what a link leads to is not' ($linked.Count -eq 0 -and $there.Count -eq 0 -and $missing.Count -eq 0) ('links not made: {0}; still there: {1}; deleted behind a link: {2}' -f ($linked -join ', '), ($there -join ', '), ($missing -join ', '))
        $yellow = @($script:said | Where-Object { $_ -like 'Yellow|*' } | Sort-Object)
        $wanted2 = @(
            ('Yellow|' + (Join-Path $homes 'cid') + ' is a link, and the clean-up deletes nothing that a link leads to.')
            ('Yellow|' + (Join-Path (Join-Path $homes 'eve') 'cache') + ' is a link, and the clean-up deletes nothing that a link leads to.')
        )
        Test-That 'a link on the way is named; one of Windows'' own (hidden, marked as system) is passed over without a word' (($yellow -join ' / ') -eq ($wanted2 -join ' / ')) ($yellow -join ' / ')
        $script:said.Clear()
        Remove-OldFiles -Path (Join-Path $homes '*\cache') -OlderThanDays 1
        Test-That 'and named once, however many folders it leads to' (@($script:said | Where-Object { $_ -like 'Yellow|*' }).Count -eq 0) (@($script:said) -join ' / ')

        $script:asked.Clear(); $script:said.Clear()
        $outer = New-TestFolder (Join-Path $WorkFolder 'outer')
        New-TestFile (Join-Path $outer 'old.tmp') -Days 3
        $inner = New-TestFolder (Join-Path $apart 'inner')
        New-TestFile (Join-Path $inner 'old.tmp') -Days 3
        New-TestFile (Join-Path (New-TestFolder (Join-Path $inner 'deeper')) 'old.tmp') -Days 3
        Invoke-TestCommand mklink /J (Join-Path $outer 'inner-link') $inner
        $through = [IO.File]::Exists((Join-Path $outer 'inner-link\deeper\old.tmp'))
        Remove-OldFiles -Path $outer -OlderThanDays 1
        $there = [IO.File]::Exists((Join-Path $inner 'old.tmp')) -and [IO.File]::Exists((Join-Path $inner 'deeper\old.tmp'))
        Test-That 'a link in the folder is not gone into, and stays' ($through -and -not [IO.File]::Exists((Join-Path $outer 'old.tmp')) -and [IO.Directory]::Exists((Join-Path $outer 'inner-link')) -and $there) ('link made: {0}; link there: {1}; files behind it there: {2}' -f $through, [IO.Directory]::Exists((Join-Path $outer 'inner-link')), $there)

        # The swap again, for the files by age: the delete stands at a file of the folder,
        # and the folder "sub", which it has listed, is moved away with a junction in its
        # place, to a folder with an old file of the same name as the one in "sub". Two more
        # things happen while it stands there, to files it has listed as old: one is written
        # again, and the place of the other is taken by a junction. What is there when the
        # delete comes to it decides, not what was listed: both stay.
        if ($helped) {
            $victim = New-TestFolder (Join-Path $WorkFolder 'victim3')
            $precious = Join-Path $victim 'decoy.tmp'
            New-TestFile $precious -Days 3
            $away = New-TestFolder (Join-Path $WorkFolder 'away3')
            $hollow = New-TestFolder (Join-Path $away 'nothing-in-it')
            $top = New-TestFolder (Join-Path $WorkFolder 'old-swap')
            $sub = New-TestFolder (Join-Path $top 'sub')
            New-TestFile (Join-Path $top '0-first.tmp') -Days 3
            New-TestFile (Join-Path $top '1-watch.tmp') -Days 3
            $touched = Join-Path $top '2-touched.tmp'
            New-TestFile $touched -Days 3
            $replaced = Join-Path $top '3-replaced.tmp'
            New-TestFile $replaced -Days 3
            New-TestFile (Join-Path $sub 'decoy.tmp') -Days 3
            $swap = {
                param($held)
                [IO.Directory]::Move($sub, (Join-Path $away 'sub'))
                $null = [IO.Directory]::CreateDirectory($sub)
                [WinMaintTest.Link]::SetJunction($sub, $victim)
                [IO.File]::SetLastWriteTimeUtc($touched, [DateTime]::UtcNow)
                [IO.File]::Move($replaced, (Join-Path $away '3-replaced.tmp'))
                $null = [IO.Directory]::CreateDirectory($replaced)
                [WinMaintTest.Link]::SetJunction($replaced, $hollow)
            }
            $case = Invoke-SwapCase -Call 'Remove-OldFiles -Path $args[1] -OlderThanDays 1' -Path $top -Watch (Join-Path $top '1-watch.tmp') -Marker (Join-Path $top '0-first.tmp') -Swap $swap
            $there = [IO.File]::Exists($precious)
            Test-That 'a folder that is swapped for a junction while old files are being deleted leads the delete nowhere' ($case.Armed -and $case.Broke -and $case.Stood -and $case.Swapped -and $case.Done -and $there) (Get-SwapText $case $there)
            Test-That 'a file that is written again meanwhile stays, and so does a junction that takes the place of a file' ($case.Swapped -and $case.Done -and [IO.File]::Exists($touched) -and [IO.Directory]::Exists($replaced) -and $there) ('written again, there: {0}; junction there: {1}; {2}' -f [IO.File]::Exists($touched), [IO.Directory]::Exists($replaced), (Get-SwapText $case $there))
            foreach ($link in $sub, $replaced) {
                if ([IO.Directory]::Exists($link)) { try { [IO.Directory]::Delete($link) } catch { Write-Verbose 'The junction of a swap case is left for the end.' } }
            }
        }

        # While the old files of a folder are being deleted, programs go on working in it.
        # The delete stands at a file of the folder "work"; a program that makes that folder
        # its own just then (opens it without sharing it for deleting) is not kept out, as
        # it would be if the delete held the folder with the right to delete it. Left empty,
        # the folder still goes.
        if ($helped) {
            $top = New-TestFolder (Join-Path $WorkFolder 'old-at-work')
            $work = New-TestFolder (Join-Path $top 'work')
            New-TestFile (Join-Path $work '0-first.tmp') -Days 3
            New-TestFile (Join-Path $work '1-watch.tmp') -Days 3
            $script:entered = $false
            $swap = { param($held) $script:entered = [WinMaintTest.Folder]::CanEnter($work) }
            $case = Invoke-SwapCase -Call 'Remove-OldFiles -Path $args[1] -OlderThanDays 1' -Path $top -Watch (Join-Path $work '1-watch.tmp') -Marker (Join-Path $work '0-first.tmp') -Swap $swap
            Test-That 'while old files are being deleted in a folder, a program can go into it; left empty, it goes' ($case.Armed -and $case.Broke -and $case.Stood -and $case.Done -and $script:entered -and -not [IO.Directory]::Exists($work) -and [IO.Directory]::Exists($top)) ('could go in: {0}; the folder is there: {1}; {2}' -f $script:entered, [IO.Directory]::Exists($work), (Get-SwapText $case $true))
        }

        # --- A folder that is removed outright (Remove-Folder)
        $script:asked.Clear(); $script:said.Clear()
        $whole = New-TestFolder (Join-Path $WorkFolder 'whole')
        New-TestFile (Join-Path (New-TestFolder (Join-Path $whole 'in-it')) 'file.txt')
        Remove-Folder -Path $whole
        Test-That 'a folder that is removed outright goes with what is in it' (-not [IO.Directory]::Exists($whole) -and (@($script:asked) -join ' / ') -eq ($whole + '|Delete folder') -and (@($script:said) -join ' / ') -eq ('Gray|Deleted ' + $whole)) ('{0} | {1}' -f (@($script:asked) -join ' / '), (@($script:said) -join ' / '))
        $script:asked.Clear(); $script:said.Clear()
        $whole = New-TestFolder (Join-Path $WorkFolder 'whole-held')
        $stays = Join-Path $whole 'held.txt'
        New-TestFile $stays
        New-TestFile (Join-Path $whole 'free.txt')
        $hold = [IO.File]::Open($stays, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
        try { Remove-Folder -Path $whole } finally { $hold.Dispose() }
        Test-That 'when something in it cannot be deleted, the line says that it is still there' ([IO.File]::Exists($stays) -and -not [IO.File]::Exists((Join-Path $whole 'free.txt')) -and (@($script:said) -join ' / ') -eq ('Yellow|' + $whole + ' is still there: 2 of its entries could not be deleted.')) (@($script:said) -join ' / ')
        # A folder that a program is at work in (it is the program's current folder) cannot
        # be opened for deleting. What is in it goes all the same, and the folder stays.
        $script:asked.Clear(); $script:said.Clear()
        $whole = New-TestFolder (Join-Path $WorkFolder 'whole-at-work')
        New-TestFile (Join-Path $whole 'free.txt')
        New-TestFile (Join-Path (New-TestFolder (Join-Path $whole 'in-it')) 'file.txt')
        $worker = Start-Process -FilePath (Join-Path $env:windir 'System32\ping.exe') -ArgumentList '-n', '90', '127.0.0.1' -WorkingDirectory $whole -WindowStyle Hidden -PassThru
        Start-Sleep -Milliseconds 700
        $atWork = -not $worker.HasExited
        try { Remove-Folder -Path $whole }
        finally { try { $worker.Kill(); [void]$worker.WaitForExit(5000) } catch { Write-Verbose 'The program of the test had ended already.' } }
        $inIt = @([IO.Directory]::GetFileSystemEntries($whole)).Count
        Test-That 'a folder that a program is at work in is emptied, and stays' ($atWork -and [IO.Directory]::Exists($whole) -and $inIt -eq 0 -and (@($script:said) -join ' / ') -eq ('Yellow|' + $whole + ' is still there: 1 of its entries could not be deleted.')) ('program running: {0}; entries left in it: {1}; {2}' -f $atWork, $inIt, (@($script:said) -join ' / '))

        $script:asked.Clear(); $script:said.Clear()
        $whole = Join-Path $WorkFolder 'whole-link'
        if (-not [IO.File]::Exists($witness)) { New-TestFile $witness }
        Invoke-TestCommand mklink /J $whole $kept
        $through = [IO.File]::Exists((Join-Path $whole 'folder\still-here.txt'))
        Remove-Folder -Path $whole
        Test-That 'a link in the place of the folder goes as a link, and what it points at stays' ($through -and -not [IO.Directory]::Exists($whole) -and [IO.File]::Exists($witness)) ('link made: {0}; link there: {1}; file there: {2}' -f $through, [IO.Directory]::Exists($whole), [IO.File]::Exists($witness))

        # --- Where the delete by handle is not to be had, nothing is deleted and the run
        # says so, once. A delete by paths is not put in its place: whoever could bring
        # that about (the compiler writes its files to a folder everybody can fill) would
        # have the weakness back. Tried in a process of its own, because the type, once
        # compiled, stays for as long as a process lives.
        $probe = New-TestFolder (Join-Path $WorkFolder 'probe')
        New-TestFile (Join-Path $probe 'old.tmp') -Days 3
        New-TestFile (Join-Path $probe 'entry.txt')
        $lines = @(
            '$HandleDeleteSource = ''this is not C#'''
            '$CleanupLinks = @{}'
            '$said = New-Object System.Collections.Generic.List[string]'
            'function Confirm-Action { return $true }'
            'function Write-Info { param([string]$Message, [string]$ForegroundColor = ''Gray'') $said.Add(($ForegroundColor + ''|'' + $Message)) }'
        )
        foreach ($name in 'Initialize-HandleDelete', 'Remove-EntryTree', 'Remove-OldFiles', 'Remove-Folder', 'Format-Size', 'Test-FolderEmpty') {
            if ($source.ContainsKey($name)) { $lines += $source[$name] }
        }
        $lines += @(
            '$left = Remove-EntryTree -Path $args[0]'
            'Remove-OldFiles -Path $args[1] -OlderThanDays 1'
            'Remove-OldFiles -Path $args[1] -OlderThanDays 1'
            '''left='' + $left'
            '''yellow='' + @($said | Where-Object { $_ -like ''Yellow|*'' }).Count'
            '''said='' + ($said -join '' / '')'
        )
        $parts = Join-Path $WorkFolder 'without.ps1'
        [IO.File]::WriteAllText($parts, ($lines -join "`r`n"), $ascii)
        $script:heard = @()
        & {
            $ErrorActionPreference = 'Continue'
            $script:heard = @(& (Get-Process -Id $PID).Path -NoProfile -ExecutionPolicy Bypass -File $parts (Join-Path $probe 'entry.txt') $probe 2>$null)
        }
        $answer = @($script:heard | ForEach-Object { [string]$_ })
        Test-That 'without the delete by handle nothing is deleted' (($answer -contains 'left=1') -and [IO.File]::Exists((Join-Path $probe 'entry.txt')) -and [IO.File]::Exists((Join-Path $probe 'old.tmp'))) ($answer -join ' | ')
        Test-That 'and the run says so, once' ($answer -contains 'yellow=1') ($answer -join ' | ')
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
    # What that left (a path too long for it, or too deep): the delete by handle takes it
    if ($onWindows -and [IO.Directory]::Exists($WorkFolder) -and ('WinMaint.HandleDelete' -as [type])) { $null = Remove-EntryTree -Path $WorkFolder }
}
'{0} failure(s) in {1} checks' -f $script:failures, $script:checks
exit $script:failures
