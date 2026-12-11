<#
.SYNOPSIS
    A stand-in for the address Win-Maint's kit is published at: serves the files of a folder
    at http://localhost:<port>/, for tests of the check for a newer version and of the
    launcher.
.DESCRIPTION
    Serves <Folder>\kit\Win-Maint.kit.json as http://localhost:<port>/kit/Win-Maint.kit.json,
    and so on. Three first parts of a path are its own:

      _slow/<anything>          is never answered: an address that hangs
      _delay/<ms>/<path>        is answered like <path>, after that many milliseconds
      _stop                     ends the server

    It listens on this machine's loopback addresses only, so nothing else on the network
    reaches it, and it needs no administrator rights. Runs in Windows PowerShell 5.1 and in
    pwsh. tests/Test-Update.ps1 runs it beside itself and stops it through -State; on a test
    machine start it detached and end it with a request for /_stop.
.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File Start-KitServer.ps1 -Folder C:\Win-Maint-test\web -Port 18766
#>
param(
    [Parameter(Mandatory = $true)][string]$Folder,
    [int]$Port = 18766,
    # Every request is noted here, if given: the time and the path
    [string]$Log = '',
    # For a caller in the same process: a synchronized hashtable. Ready is set when the
    # server listens, Stop ends it, Requests (a list) gets every path, Error what went wrong.
    $State = $null
)
$ErrorActionPreference = 'Stop'

function Send-Answer {
    # Answers one request and closes the connection
    param($Client, [int]$Status, [string]$Reason, [byte[]]$Body)
    try {
        $head = "HTTP/1.1 {0} {1}`r`nContent-Type: application/octet-stream`r`nContent-Length: {2}`r`nCache-Control: no-store`r`nConnection: close`r`n`r`n" -f $Status, $Reason, $Body.Length
        $stream = $Client.GetStream()
        $bytes = [Text.Encoding]::ASCII.GetBytes($head)
        $stream.Write($bytes, 0, $bytes.Length)
        if ($Body.Length -gt 0) { $stream.Write($Body, 0, $Body.Length) }
        $stream.Flush()
    }
    catch { Write-Verbose ('An answer was not taken: {0}' -f $_.Exception.Message) }
    finally { $Client.Close() }
}

function Send-File {
    # Answers a request for a path under the folder: the file, or 404
    param($Client, [string]$Path)
    $file = Join-Path $Folder ($Path -replace '/', [IO.Path]::DirectorySeparatorChar)
    if ($Path -and $Path -notmatch '\.\.' -and [IO.File]::Exists($file)) { Send-Answer $Client 200 'OK' ([IO.File]::ReadAllBytes($file)) }
    else { Send-Answer $Client 404 'Not Found' ([Text.Encoding]::ASCII.GetBytes('Not found')) }
}

$listeners = New-Object System.Collections.ArrayList
$held = New-Object System.Collections.ArrayList
$waiting = New-Object System.Collections.ArrayList
try {
    foreach ($address in [Net.IPAddress]::Loopback, [Net.IPAddress]::IPv6Loopback) {
        try {
            $listener = New-Object Net.Sockets.TcpListener($address, $Port)
            $listener.Start()
            [void]$listeners.Add($listener)
        }
        catch { Write-Verbose ('Not listening on {0}: {1}' -f $address, $_.Exception.Message) }
    }
    if ($listeners.Count -eq 0) { throw ('Nothing could listen on port {0} of this machine.' -f $Port) }
    if ($State) { $State.Ready = $true }
    $running = $true
    while ($running) {
        $busy = $false
        foreach ($listener in $listeners) {
            while ($running -and $listener.Pending()) {
                $busy = $true
                $client = $listener.AcceptTcpClient()
                $text = ''
                try {
                    $stream = $client.GetStream()
                    $stream.ReadTimeout = 3000
                    $buffer = New-Object byte[] 8192
                    while ($text.IndexOf("`r`n`r`n") -lt 0) {
                        $count = $stream.Read($buffer, 0, $buffer.Length)
                        if ($count -le 0) { break }
                        $text += [Text.Encoding]::ASCII.GetString($buffer, 0, $count)
                    }
                }
                catch { $text = '' }
                $asked = [regex]::Match($text, '^(GET|HEAD) (\S+) HTTP')
                if (-not $asked.Success) { $client.Close(); continue }
                $path = [Uri]::UnescapeDataString(($asked.Groups[2].Value -split '\?')[0]).TrimStart('/')
                # An empty list counts as false, so the list is asked for by name
                if ($State -and $null -ne $State.Requests) { [void]$State.Requests.Add($path) }
                if ($Log) { [IO.File]::AppendAllText($Log, ('{0:HH:mm:ss} {1}' -f (Get-Date), $path) + [Environment]::NewLine) }
                $delayed = [regex]::Match($path, '^_delay/(\d+)/(.*)$')
                if ($path -eq '_stop') {
                    Send-Answer $client 200 'OK' ([Text.Encoding]::ASCII.GetBytes('stopped'))
                    $running = $false
                }
                elseif ($path -like '_slow/*') { [void]$held.Add($client) }
                elseif ($delayed.Success) { [void]$waiting.Add(@{ Client = $client; Due = (Get-Date).AddMilliseconds([int]$delayed.Groups[1].Value); Path = $delayed.Groups[2].Value }) }
                else { Send-File $client $path }
            }
        }
        foreach ($entry in @($waiting.ToArray())) {
            if ((Get-Date) -ge $entry.Due) {
                $waiting.Remove($entry)
                Send-File $entry.Client $entry.Path
                $busy = $true
            }
        }
        if ($State -and $State.Stop) { $running = $false }
        if (-not $busy) { Start-Sleep -Milliseconds 15 }
    }
}
catch {
    if ($State) { $State.Error = [string]$_.Exception.Message }
    throw
}
finally {
    foreach ($client in @($held.ToArray())) { try { $client.Close() } catch { Write-Verbose 'A held connection was closed already.' } }
    foreach ($entry in @($waiting.ToArray())) { try { $entry.Client.Close() } catch { Write-Verbose 'A waiting connection was closed already.' } }
    foreach ($listener in $listeners) { try { $listener.Stop() } catch { Write-Verbose 'A listener was stopped already.' } }
}
