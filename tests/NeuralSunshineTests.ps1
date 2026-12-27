# For a disposable Windows CI runner with no game or physical inputs.
$ErrorActionPreference='Stop'
$bridge=Join-Path $PSScriptRoot '..\host-tools\NeuralM2Bridge.ps1'
$exe=Join-Path $PSHOME 'powershell.exe'
$nic=Get-NetIPAddress -AddressState Preferred -AddressFamily IPv4 |
    Where-Object { $_.IPAddress -match '^(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.)' } |
    Select-Object -First 1
if (!$nic) { throw 'Private Windows test interface unavailable.' }
$setup=& $exe -NoProfile -File $bridge -Action Setup -InterfaceIndex $nic.InterfaceIndex
if ($LASTEXITCODE -or !($setup -match 'Do   :') -or !($setup -match 'Undo :')) { throw 'Setup failed' }
function Test-NeuralSession {
    $tcp=[Net.Sockets.TcpClient]::new()
    try {
        $tcp.Connect($nic.IPAddress,48090)
        $stream=$tcp.GetStream()
        $stream.ReadTimeout=2000
        $probe=[byte[]]::new(33)
        $probe[0]=73
        $stream.Write($probe,0,33)
        $reply=[byte[]]::new(36)
        $offset=0
        while ($offset -lt 36) {
            $count=$stream.Read($reply,$offset,36-$offset)
            if (!$count) { throw 'Short response' }
            $offset+=$count
        }
        if ([Text.Encoding]::ASCII.GetString($reply,0,4) -ne 'M2A1') { throw 'Unexpected reply' }
        if ($reply[4..35] -ne 0) { throw 'Unexpected active pairing' }
    } finally { $tcp.Dispose() }
}
try {
    & $exe -NoProfile -File $bridge -Action Start -InterfaceIndex $nic.InterfaceIndex
    for ($i=0;$i -lt 25;$i++) {
        try { Test-NeuralSession; break } catch { if ($i -eq 24) { throw }; Start-Sleep -Milliseconds 400 }
    }
    Test-NeuralSession
} finally {
    & $exe -NoProfile -File $bridge -Action Stop
}
Start-Sleep -Seconds 2
if (Get-NetTCPConnection -LocalPort 48090 -State Listen -ErrorAction SilentlyContinue) { throw 'Undo left a listener running' }
