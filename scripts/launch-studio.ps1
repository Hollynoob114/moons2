$ErrorActionPreference = "Stop"

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$serveScript = Join-Path $scriptDir "serve-web.mjs"
if (-not (Test-Path $serveScript)) {
  throw "Missing studio server script: $serveScript"
}

$port = 4174
if ($env:PORT -and $env:PORT.Trim().Length -gt 0) {
  $parsed = 0
  if (-not [int]::TryParse($env:PORT.Trim(), [ref]$parsed) -or $parsed -lt 1 -or $parsed -gt 65535) {
    throw "Invalid PORT environment variable: '$($env:PORT)'. Expected integer in 1..65535."
  }
  $port = $parsed
}
$url = "http://127.0.0.1:$port/"

# M19: Verify a genuine MoonS2 Studio HTTP 200 response (never trust an unrelated listener).
function Test-StudioHttpReady {
  param([string]$TargetUrl)
  $response = $null
  $reader = $null
  try {
    $req = [System.Net.WebRequest]::Create($TargetUrl)
    $req.Method = "GET"
    $req.Timeout = 800
    $response = $req.GetResponse()
    if ([int]$response.StatusCode -ne 200) { return $false }
    $stream = $response.GetResponseStream()
    $reader = New-Object System.IO.StreamReader($stream, [System.Text.Encoding]::UTF8)
    $body = $reader.ReadToEnd()
    return $body.Contains("<title>MoonS2 Globe Studio</title>")
  } catch {
    return $false
  } finally {
    if ($reader) { $reader.Dispose() }
    if ($response) { $response.Dispose() }
  }
}

if (-not (Test-StudioHttpReady -TargetUrl $url)) {
  $env:PORT = "$port"
  $proc = Start-Process -FilePath "node" -ArgumentList "`"$serveScript`"" -WindowStyle Hidden -PassThru
  $ready = $false
  for ($i = 0; $i -lt 40; $i++) {
    Start-Sleep -Milliseconds 150
    if ($proc.HasExited) {
      throw "MoonS2 Studio server exited prematurely (exit code $($proc.ExitCode)) on port $port."
    }
    if (Test-StudioHttpReady -TargetUrl $url) {
      $ready = $true
      break
    }
  }
  if (-not $ready) {
    if (-not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
    throw "Timed out waiting for MoonS2 Studio server on $url."
  }
}

Start-Process $url
