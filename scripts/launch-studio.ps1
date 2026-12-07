$ErrorActionPreference = "Stop"

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$serveScript = Join-Path $scriptDir "serve-web.mjs"
$port = 4174
$url = "http://127.0.0.1:$port/"

function Test-StudioListening {
  try {
    $client = New-Object System.Net.Sockets.TcpClient
    $iar = $client.BeginConnect("127.0.0.1", $port, $null, $null)
    $ok = $iar.AsyncWaitHandle.WaitOne(250, $false)
    if ($ok -and $client.Connected) {
      $client.EndConnect($iar)
      $client.Close()
      return $true
    }
    $client.Close()
  } catch {}
  return $false
}

if (-not (Test-StudioListening)) {
  Start-Process -FilePath "node" -ArgumentList "`"$serveScript`"" -WindowStyle Hidden | Out-Null
  for ($i = 0; $i -lt 30; $i++) {
    Start-Sleep -Milliseconds 150
    if (Test-StudioListening) { break }
  }
}

Start-Process $url
