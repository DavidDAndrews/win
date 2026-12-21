<#
.SYNOPSIS
    Puts Win-Maint on this machine and starts it. Made to be run straight from the web, on a
    machine that has nothing on it yet:

        irm <address> | iex

.DESCRIPTION
    Asks for administrator rights (the usual Windows prompt), downloads Win-Maint.ps1 into
    C:\Win-Maint, checks it against the SHA256 in the kit's list, makes a "Run as
    administrator" shortcut next to it and one on the desktop, and starts Win-Maint: its
    window at a desktop, the console everywhere else. Win-Maint stays on the machine: the
    shortcut on the desktop starts it again, without this launcher and without the web. A
    file that is already there and matches the list is not downloaded again, and nothing is
    replaced unless the whole kit arrived and matched. Nothing else is needed on the
    machine: no batch file, no installer.

    Win-Maint runs as administrator, so its folder must not be open to others, and a folder
    made in the root of the system drive is: it inherits the right to change files for every
    signed-in user. C:\Win-Maint, or a folder the launcher makes, therefore gets permissions
    of its own: full access for administrators and the system, reading for users. A folder
    given with -Folder that was there already is left as it is, and the launcher says so if
    others than administrators can change what is in it.

    Run it again to upgrade: a Win-Maint on the machine that is older than the kit is
    replaced, one that is newer is kept. The version before Win-Maint (a script in C:\SVC
    with a name for each Windows, PS-FixW11.ps1, PS-FixW10.ps1, PS-FixW2022.ps1 and so on,
    with its "Maintenance" shortcut) is removed where it is found, once the new one is in
    place: the script, the batch file that started it and the one that copied it to the
    machine, the shortcuts to them on any desktop and in that folder, and the Windows ISO it
    kept beside itself (W11PRO-25H2.ISO and the like), which Win-Maint does not use. The
    folder C:\SVC itself stays, with whatever else is in it.

    To give options, run it as a script block. Whatever the launcher does not know itself is
    passed on to Win-Maint:

        & ([scriptblock]::Create((irm <address>))) -WhatIf
        & ([scriptblock]::Create((irm <address>))) -NoGui -NoRestart
        & ([scriptblock]::Create((irm <address>))) -InstallOnly

    Options cannot be given to the "irm <address> | iex" form: PowerShell hands a text that is
    run through iex no arguments, also when the line stands in a block or a function that has
    some. That form always starts Win-Maint with its defaults.

    The launcher's own options:
        -InstallOnly        download and check the kit, do not start Win-Maint
        -Source <address>   take the kit from this address instead of the ones built in
        -Folder <path>      where the kit goes (default C:\Win-Maint)
        -NoDesktopLink      do not put a shortcut on the desktop
        -KeepOld            leave the earlier version in C:\SVC where it is

    Windows 8.1, Server 2012 R2 and Server 2016 do not use TLS 1.2 by themselves, and irm then
    cannot read an https address. Switch it on first, in the same PowerShell window:

        [Net.ServicePointManager]::SecurityProtocol = 'Tls12'

    Written to run in Windows PowerShell 3.0 and later, so that a machine with an old
    PowerShell gets a message and not a syntax error. tools/Build-Kit.ps1 makes the kit and
    writes its address into the copy that is published.
#>
& {
    # The address of the kit folder; several, tried in turn, are separated by |. Empty in the
    # repository: Build-Kit.ps1 -KitUrl fills it in.
    $kitUrl = 'https://daviddandrews.github.io/win|https://raw.githubusercontent.com/DavidDAndrews/win/main'
    $listName = 'Win-Maint.kit.json'
    $folder = Join-Path $env:SystemDrive 'Win-Maint'
    $installOnly = $false
    $desktopLink = $true
    $removeOld = $true
    $relaunched = $false
    $passOn = @()
    # Win-Maint runs in Windows PowerShell 5.1, also when this launcher was started in PowerShell 7
    $powershell = Join-Path $env:windir 'System32\WindowsPowerShell\v1.0\powershell.exe'

    $say = { param($text, $colour = 'Gray') Write-Host ('  ' + $text) -ForegroundColor $colour }
    # In the administrator window this launcher opened itself, a message must stay readable
    $stop = {
        param($text)
        Write-Host ''
        Write-Host ('  ' + $text) -ForegroundColor Red
        if ($relaunched) { $null = Read-Host '  Press Enter to close this window' }
    }

    # The launcher's own options; everything else goes to Win-Maint as it came
    $index = 0
    while ($index -lt $args.Count) {
        $word = [string]$args[$index]
        if ($word -ieq '-InstallOnly') { $installOnly = $true }
        elseif ($word -ieq '-NoDesktopLink') { $desktopLink = $false }
        elseif ($word -ieq '-KeepOld') { $removeOld = $false }
        elseif ($word -ieq '-Relaunched') { $relaunched = $true }
        elseif (($word -ieq '-Source' -or $word -ieq '-Folder') -and ($index + 1) -lt $args.Count) {
            $index++
            if ($word -ieq '-Source') { $kitUrl = [string]$args[$index] } else { $folder = [string]$args[$index] }
        }
        else { $passOn += $args[$index] }
        $index++
    }

    if ($env:OS -ne 'Windows_NT') { & $stop 'Win-Maint runs only on Windows.'; return }
    if ($PSVersionTable.PSVersion.Major -le 5 -and $PSVersionTable.PSVersion -lt [version]'5.1') {
        & $stop ('Win-Maint needs Windows PowerShell 5.1; this is {0}. Install Windows Management Framework 5.1 from Microsoft (https://aka.ms/wmf5download), restart, and run this again.' -f $PSVersionTable.PSVersion)
        return
    }
    if (-not $kitUrl) { & $stop 'This copy of the launcher has no download address. Give one with -Source <address>.'; return }
    $bases = @($kitUrl -split '\|' | ForEach-Object { $_.Trim().TrimEnd('/') } | Where-Object { $_ })
    foreach ($base in $bases) {
        if ($base -notmatch '^https?://') { & $stop ('Not a web address: {0}' -f $base); return }
    }

    # Administrator rights: this text is saved to a file and started again elevated, with the
    # same options. Windows asks for consent; "No" changes nothing.
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        if ($relaunched) { & $stop 'Administrator rights were not given.'; return }
        $copy = Join-Path ([IO.Path]::GetTempPath()) ('Get-WinMaint-{0}.ps1' -f ([guid]::NewGuid().ToString('N').Substring(0, 8)))
        try {
            [IO.File]::WriteAllText($copy, $MyInvocation.MyCommand.ScriptBlock.ToString(), (New-Object Text.ASCIIEncoding))
            $words = @('-Relaunched', '-Source', $kitUrl, '-Folder', $folder)
            if ($installOnly) { $words += '-InstallOnly' }
            if (-not $desktopLink) { $words += '-NoDesktopLink' }
            if (-not $removeOld) { $words += '-KeepOld' }
            $words += $passOn
            $line = '-NoProfile -ExecutionPolicy Bypass -File "{0}"' -f $copy
            foreach ($item in $words) {
                $text = [string]$item
                if ($text -match '[\s"|&<>^]' -or $text -eq '') { $text = '"{0}"' -f ($text -replace '"', '\"') }
                $line += ' ' + $text
            }
            & $say 'Asking for administrator rights...' Yellow
            Start-Process -FilePath $powershell -ArgumentList $line -Verb RunAs
            & $say 'Win-Maint goes on in the administrator window.'
        }
        catch {
            Remove-Item -LiteralPath $copy -Force -ErrorAction SilentlyContinue
            & $stop ('Administrator rights were not given, so nothing was changed. ({0})' -f $_.Exception.Message)
        }
        return
    }

    $ErrorActionPreference = 'Stop'
    $script = Join-Path $folder 'Win-Maint.ps1'
    $protocol = [Net.ServicePointManager]::SecurityProtocol
    $downloads = @()
    try {
        # TLS 1.2 for this download, on systems that do not offer it by themselves. 0 means
        # "what Windows uses", which already includes it.
        if ([int]$protocol -ne 0 -and -not ([int]$protocol -band 3072)) {
            [Net.ServicePointManager]::SecurityProtocol = [Enum]::ToObject([Net.SecurityProtocolType], ([int]$protocol -bor 3072))
        }
        $client = New-Object Net.WebClient
        $client.Headers['User-Agent'] = 'Win-Maint-Launcher'
        if ($client.Proxy) { $client.Proxy.Credentials = [Net.CredentialCache]::DefaultNetworkCredentials }

        $hashOf = {
            param($path)
            # The crypto provider class, because it is the one that also works where Windows
            # is set to FIPS mode
            $sha = New-Object Security.Cryptography.SHA256CryptoServiceProvider
            $stream = [IO.File]::OpenRead($path)
            try { return ([BitConverter]::ToString($sha.ComputeHash($stream)) -replace '-', '').ToLower() }
            finally { $stream.Close(); $sha.Dispose() }
        }
        # The version a Win-Maint.ps1 says it is; '' when it is not there or does not say
        $versionOf = {
            param($path)
            # Read whole and let go of at once: the file may be replaced a moment later
            try {
                $found = [regex]::Match([IO.File]::ReadAllText($path), '(?m)^\s*\$ScriptVersion\s*=\s*''([0-9.]+)''')
                if ($found.Success) { return $found.Groups[1].Value }
            }
            catch { return '' }
            return ''
        }
        $have = & $versionOf $script
        $kept = $false
        $made = $false
        if (-not (Test-Path -LiteralPath $folder)) {
            $null = New-Item -ItemType Directory -Path $folder -Force
            $made = $true
        }

        # Who may change what is in the folder, besides the system, the administrators, the
        # installer service and the account this runs as: the names, or nothing. Writing,
        # deleting, changing the permissions and taking ownership count; the owner counts too.
        $writersOf = {
            param($path)
            $mask = 0x2 -bor 0x4 -bor 0x10 -bor 0x40 -bor 0x100 -bor 0x10000 -bor 0x40000 -bor 0x80000 -bor 0x10000000 -bor 0x40000000
            $trusted = @('S-1-5-18', 'S-1-5-32-544', 'S-1-3-0', 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464', [string]$identity.User.Value)
            $access = Get-Acl -LiteralPath $path
            $sids = @()
            foreach ($rule in $access.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])) {
                if ([string]$rule.AccessControlType -eq 'Allow' -and ([int]$rule.FileSystemRights -band $mask)) { $sids += [string]$rule.IdentityReference.Value }
            }
            $sids += [string]$access.GetOwner([Security.Principal.SecurityIdentifier]).Value
            $names = @()
            foreach ($sid in @($sids | Select-Object -Unique)) {
                if (-not $sid -or $trusted -contains $sid -or $sid -match '^S-1-5-21-[0-9-]+-(500|512|519)$') { continue }
                try { $names += (New-Object Security.Principal.SecurityIdentifier($sid)).Translate([Security.Principal.NTAccount]).Value }
                catch { $names += $sid }
            }
            return $names
        }
        # Win-Maint runs as administrator, so its folder must not be open to others. The
        # launcher's own folder (the default one, or one it made now) gets permissions of its
        # own, nothing inherited: administrators and the system in full, users to read and
        # run. Any other folder is left as it is, and this says so. Not on a share and not on
        # a volume without permissions (FAT). What cannot be set is said and stops nothing.
        try {
            $onDisk = $folder -notmatch '^\\\\' -and ('NTFS', 'ReFS' -contains (New-Object IO.DriveInfo([IO.Path]::GetPathRoot($folder))).DriveFormat)
            $others = @()
            if ($onDisk) { $others = @(& $writersOf $folder) }
            if ($others.Count -gt 0) {
                $own = $made -or ($folder.TrimEnd('\') -ieq (Join-Path $env:SystemDrive 'Win-Maint'))
                if ($own) {
                    $access = New-Object Security.AccessControl.DirectorySecurity
                    $access.SetAccessRuleProtection($true, $false)
                    foreach ($entry in @(@('S-1-5-32-544', 'FullControl'), @('S-1-5-18', 'FullControl'), @('S-1-5-32-545', 'ReadAndExecute'))) {
                        $who = New-Object Security.Principal.SecurityIdentifier($entry[0])
                        $access.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($who, $entry[1], 'ContainerInherit, ObjectInherit', 'None', 'Allow')))
                    }
                    $access.SetOwner((New-Object Security.Principal.SecurityIdentifier('S-1-5-32-544')))
                    Set-Acl -LiteralPath $folder -AclObject $access
                    $others = @(& $writersOf $folder)
                    if ($others.Count -eq 0) { & $say ('{0} has permissions of its own now: full access for administrators and the system, reading for users.' -f $folder) }
                }
                if ($others.Count -gt 0) {
                    $rest = 'The launcher gives permissions of its own only to {0} and to a folder it makes itself; this one is left as it is.' -f (Join-Path $env:SystemDrive 'Win-Maint')
                    if ($own) { $rest = 'Its permissions could not be set to keep them out.' }
                    & $say ('{0} can be changed by others than administrators ({1}). Win-Maint runs as administrator, so whoever can change its script can run anything as administrator. {2}' -f $folder, ($others -join ', '), $rest) Yellow
                }
            }
        }
        catch { & $say ('The permissions of {0} were not checked: {1}' -f $folder, $_.Exception.Message) Yellow }

        # One address after the other, until one gives the whole kit. Everything that is
        # missing or different is downloaded next to its place and checked; only when all of
        # it is right are the files put in place.
        $list = $null
        $problems = @()
        foreach ($base in $bases) {
            try {
                & $say ('Win-Maint launcher: reading the kit list from {0}' -f $base) Cyan
                $candidate = $client.DownloadString(('{0}/{1}' -f $base, $listName)) | ConvertFrom-Json
                $files = @($candidate.files)
                if ($files.Count -eq 0) { throw 'the kit list names no files' }
                foreach ($file in $files) {
                    if ([string]$file.name -notmatch '\A[A-Za-z0-9][A-Za-z0-9._-]*\z' -or [string]$file.sha256 -notmatch '\A[0-9A-Fa-f]{64}\z') {
                        throw ('the kit list has an entry this launcher does not accept: {0}' -f $file.name)
                    }
                }
                # A Win-Maint here that is newer than this kit stays
                $newer = $false
                try { $newer = $have -and ([version]$have -gt [version][string]$candidate.version) } catch { $newer = $false }
                if ($newer) {
                    & $say ('Win-Maint {0} is here already, newer than the {1} at this address: kept' -f $have, $candidate.version) Yellow
                    $kept = $true
                    $list = $candidate
                    break
                }
                foreach ($file in $files) {
                    $target = Join-Path $folder $file.name
                    $wanted = ([string]$file.sha256).ToLower()
                    if ((Test-Path -LiteralPath $target) -and (& $hashOf $target) -eq $wanted) {
                        & $say ('{0}: already here' -f $file.name) DarkGray
                        continue
                    }
                    $part = $target + '.download'
                    $downloads += $part
                    $client.DownloadFile(('{0}/{1}' -f $base, $file.name), $part)
                    if ((& $hashOf $part) -ne $wanted) { throw ('{0} does not match its SHA256 in the kit list' -f $file.name) }
                    & $say ('{0}: downloaded and checked' -f $file.name)
                }
                $list = $candidate
                break
            }
            catch {
                foreach ($part in $downloads) { Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue }
                $downloads = @()
                # The reason itself, without ".NET method call failed" around it
                $reason = $_.Exception
                while ($reason.InnerException) { $reason = $reason.InnerException }
                $problems += ('{0}: {1}' -f $base, $reason.Message)
            }
        }
        if (-not $list) { throw ($problems -join '; ') }
        $replaced = $downloads.Count
        foreach ($part in $downloads) {
            $target = $part.Substring(0, $part.Length - '.download'.Length)
            if (Test-Path -LiteralPath $target) { Remove-Item -LiteralPath $target -Force }
            Move-Item -LiteralPath $part -Destination $target
        }
        $downloads = @()

        # The version before Win-Maint: a script in C:\SVC, started through a batch file and a
        # "Maintenance" shortcut. It had a name for each Windows: PS-FixW11.ps1 with
        # Launch-FixW11.cmd, and the same way PS-FixW10, PS-FixW2012R2, PS-FixW2016,
        # PS-FixW2019 and PS-FixW2022 (and PS-FixWindows.ps1 while it was being written). So it
        # is known by the part of the name that stays: PS-FixW*.ps1 and Launch-FixW*.cmd. One
        # kit has a second batch file, CopyDownToC.cmd, which copied the kit from a share to
        # C:\SVC, itself included; it is the old version's too and goes with it (the owner,
        # 2026-12-21). With the new one in place it goes: the shortcuts to it, the script, the
        # batch file and its Windows ISO. The shortcuts are looked for on every desktop and in
        # the folder itself: the old kit has its Maintenance.lnk beside the script, and where a
        # kit was copied to a machine by hand the shortcut is still there, pointing at a batch
        # file that is gone. The old script kept that ISO beside itself, under a name of its
        # own for each Windows (W11PRO-25H2.ISO, W10PRO-1809.ISO, W2022.ISO, W2019-1809.ISO,
        # ...), so it is known by a W and a digit at its start. Win-Maint never looks in this
        # folder: it works from an image that fits the machine and fetches that when a repair
        # needs one, so the old ISO is of no use to it (the owner, 2026-12-20). An image under
        # another name, an .esd or a .wim is not the old version's and stays. So does the
        # folder itself, with whatever else is in it: on some machines other things are kept
        # there, with shortcuts that point at them. Up to 2026.12.18.1 every Windows image in
        # it was moved to Win-Maint's folder and the folder was then deleted with everything in
        # it; 2026.12.20.1 left the image where it was. What cannot be removed is said and does
        # not stop this. The same for the batch file an earlier Win-Maint kit was started with,
        # and the desktop shortcuts to it: the shortcut starts the script itself now.
        if ($true) {
            try {
                $old = Join-Path $env:SystemDrive 'SVC'
                $batch = Join-Path $folder 'Win-Maint.cmd'
                if (Test-Path -LiteralPath $batch) {
                    Remove-Item -LiteralPath $batch -Force
                    & $say 'Removed Win-Maint.cmd of an earlier kit: the shortcut starts the script itself now.'
                }
                $places = @([Environment]::GetFolderPath('CommonDesktopDirectory'))
                foreach ($entry in @(Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\*' -ErrorAction SilentlyContinue)) {
                    $userFolder = [string]$entry.ProfileImagePath
                    if (-not $userFolder -or -not (Test-Path -LiteralPath $userFolder)) { continue }
                    $places += (Join-Path $userFolder 'Desktop')
                    # A desktop that OneDrive keeps
                    foreach ($cloud in @(Get-ChildItem -LiteralPath $userFolder -Directory -Filter 'OneDrive*' -Force -ErrorAction SilentlyContinue)) {
                        $places += (Join-Path $cloud.FullName 'Desktop')
                    }
                }
                # And the old version's own folder, where its kit keeps the shortcut
                if ($removeOld -and $old.TrimEnd('\') -ine $folder.TrimEnd('\')) { $places += $old }
                $shell = New-Object -ComObject WScript.Shell
                foreach ($place in $places) {
                    if (-not $place -or -not (Test-Path -LiteralPath $place)) { continue }
                    foreach ($item in @(Get-ChildItem -LiteralPath $place -Filter '*.lnk' -Force -ErrorAction SilentlyContinue)) {
                        $link = $shell.CreateShortcut($item.FullName)
                        $points = '{0} {1}' -f $link.TargetPath, $link.Arguments
                        if (($removeOld -and $points -match '\\SVC\\(Launch-FixW|PS-FixW)') -or ([string]$link.TargetPath -ieq $batch)) {
                            Remove-Item -LiteralPath $item.FullName -Force
                            & $say ('Removed the shortcut to the earlier version: {0}' -f $item.FullName)
                        }
                    }
                }
                $marks = @(Get-ChildItem -LiteralPath $old -File -Force -ErrorAction SilentlyContinue |
                        Where-Object { $_.Name -like 'PS-FixW*.ps1' -or $_.Name -like 'Launch-FixW*.cmd' -or $_.Name -like 'CopyDownToC.cmd' })
                if ($removeOld -and $marks.Count -gt 0 -and $old.TrimEnd('\') -ine $folder.TrimEnd('\')) {
                    $images = @(Get-ChildItem -LiteralPath $old -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'W[0-9]*.iso' })
                    foreach ($mark in $marks) { Remove-Item -LiteralPath $mark.FullName -Force }
                    & $say ('Removed the earlier version from {0}: {1}. The folder and what else is in it are left as they are.' -f $old, (@($marks | ForEach-Object { $_.Name }) -join ', '))
                    foreach ($image in $images) {
                        $size = '{0:N1} GB' -f ($image.Length / 1GB)
                        try {
                            Remove-Item -LiteralPath $image.FullName -Force
                            & $say ('Removed its Windows image too: {0}, {1}. Win-Maint fetches the image that fits this machine when a repair needs one.' -f $image.Name, $size)
                        }
                        catch { & $say ('Its Windows image {0} ({1}) could not be removed: {2}' -f $image.Name, $size, $_.Exception.Message) Yellow }
                    }
                }
            }
            catch { & $say ('The earlier version was not removed completely: {0}' -f $_.Exception.Message) Yellow }
        }

        # The shortcuts: Windows PowerShell itself, started as administrator, running the
        # script. Made here and not downloaded, because a shortcut file carries the name of the
        # machine it was made on. "Run as administrator" is bit 0x20 of byte 21 of the file.
        # One next to the script and one on the desktop. The desktop is the one all users of
        # this machine share: the administrator who answered the prompt need not be the person
        # at the desktop. A machine without a desktop (Server Core) gets the first one only.
        $shortcuts = @((Join-Path $folder 'Win-Maint.lnk'))
        $onDesktop = ''
        if ($desktopLink) {
            $desktop = [Environment]::GetFolderPath('CommonDesktopDirectory')
            if ($desktop -and (Test-Path -LiteralPath $desktop)) {
                $onDesktop = Join-Path $desktop 'Win-Maint.lnk'
                $shortcuts += $onDesktop
            }
        }
        foreach ($shortcut in $shortcuts) {
            try {
                $link = (New-Object -ComObject WScript.Shell).CreateShortcut($shortcut)
                $link.TargetPath = $powershell
                $link.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "{0}"' -f $script
                $link.WorkingDirectory = $folder
                $link.Description = 'Win-Maint: Windows maintenance and cleanup (runs as administrator)'
                $link.Save()
                $bytes = [IO.File]::ReadAllBytes($shortcut)
                $bytes[21] = $bytes[21] -bor 0x20
                [IO.File]::WriteAllBytes($shortcut, $bytes)
            }
            catch {
                if ($shortcut -eq $onDesktop) { $onDesktop = '' }
                & $say ('The shortcut {0} was not made: {1}' -f $shortcut, $_.Exception.Message) DarkGray
            }
        }
        if ($kept) { & $say ('Win-Maint {0} is in {1}' -f $have, $folder) Green }
        elseif ($replaced -gt 0 -and $have -and $have -ne [string]$list.version) { & $say ('Win-Maint is upgraded from {0} to {1} in {2}' -f $have, $list.version, $folder) Green }
        else { & $say ('Win-Maint {0} is in {1}' -f $list.version, $folder) Green }
        if ($onDesktop) { & $say 'The Win-Maint shortcut on the desktop starts it again, without this launcher.' }
    }
    catch {
        foreach ($part in $downloads) { Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue }
        & $stop ('Win-Maint was not downloaded, and nothing was replaced. {0}' -f $_.Exception.Message)
        return
    }
    finally {
        [Net.ServicePointManager]::SecurityProtocol = $protocol
        # The copy of this launcher that asked for administrator rights
        if ($relaunched -and $PSCommandPath -and (Split-Path $PSCommandPath -Leaf) -like 'Get-WinMaint-*.ps1') {
            Remove-Item -LiteralPath $PSCommandPath -Force -ErrorAction SilentlyContinue
        }
    }

    if ($installOnly) {
        & $say ('Start it with the Win-Maint shortcut{0} in {1}, or with:' -f $(if ($onDesktop) { ' on the desktop or' } else { '' }), $folder)
        & $say ('powershell -ExecutionPolicy Bypass -File {0}' -f $script)
        if ($relaunched) { $null = Read-Host '  Press Enter to close this window' }
        return
    }
    if (-not (Test-Path -LiteralPath $script)) { & $stop ('The kit has no Win-Maint.ps1; nothing to start in {0}.' -f $folder); return }
    $ErrorActionPreference = 'Continue'
    if (@($passOn | Where-Object { [string]$_ -ieq '-WhatIf' }).Count -eq 0) {
        & $say 'Starting Win-Maint. A run repairs Windows, cleans up, installs updates and then' Yellow
        & $say 'restarts this machine. It counts down first; -WhatIf only shows what it would do.' Yellow
    }
    # Win-Maint looks for a newer version when it starts. A moment after this launcher put the
    # published one in place there is nothing to find, so it is told what happened instead:
    # the version that was replaced, 0 for a first installation, or its own version when it
    # was here already and matched the kit. Only a Win-Maint that knows the option is told.
    $now = & $versionOf $script
    $known = $false
    try { $known = [IO.File]::ReadAllText($script) -match '\]\$UpdatedFrom\b' } catch { $known = $false }
    $given = @($passOn | Where-Object { [string]$_ -ieq '-UpdatedFrom' -or [string]$_ -ieq '-NoUpdateCheck' }).Count -gt 0
    if ($known -and -not $given -and -not $kept -and $now -and $now -eq [string]$list.version) {
        $before = $now
        if ($replaced -gt 0) { $before = $(if ($have -and $have -ne $now) { $have } else { '0' }) }
        $passOn += '-UpdatedFrom'
        $passOn += $before
    }
    & $powershell -NoProfile -ExecutionPolicy Bypass -File $script @passOn
} @args
