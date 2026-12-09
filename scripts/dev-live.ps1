# ==============================================================================
# Apex Financial OS & POS — Live Interactive Development & Hot-Reload Launcher
# ==============================================================================
# Usage:
#   .\scripts\dev-live.ps1          # Launches Fastify backend + Windows desktop app
#   .\scripts\dev-live.ps1 -Web     # Launches Fastify backend + Chrome Web app
#   .\scripts\dev-live.ps1 -SkipBackend  # Attaches to already-running backend
# ==============================================================================

param(
  [string]$DatabaseUrl = "",
  [int]$BackendPort = 3000,
  [switch]$Web,
  [switch]$SkipBackend
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot
$BackendDir = Join-Path $RepoRoot "backend"
$FrontendDir = Join-Path $RepoRoot "frontend"

$BackendProc = $null

function Test-BackendHealth {
  param([string]$Url)
  try {
    $resp = Invoke-RestMethod -Uri $Url -TimeoutSec 2 -ErrorAction SilentlyContinue
    return ($resp.status -eq "ok")
  } catch {
    return $false
  }
}

function Wait-ForBackend {
  param([string]$Url, [int]$TimeoutSeconds = 30)
  $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
  while ((Get-Date) -lt $deadline) {
    if (Test-BackendHealth -Url $Url) { return $true }
    Start-Sleep -Milliseconds 500
  }
  return $false
}

try {
  $ApiBaseUrl = "http://127.0.0.1:$BackendPort"

  # 1. Start Backend if not already healthy
  if (-not $SkipBackend) {
    if (Test-BackendHealth -Url "$ApiBaseUrl/health") {
      Write-Host "✅ Fastify backend already live at $ApiBaseUrl" -ForegroundColor Green
    } else {
      Write-Host "🚀 Launching Apex Fastify backend API on port $BackendPort..." -ForegroundColor Cyan

      # Resolve database URL from backend/.env if not provided
      if ([string]::IsNullOrWhiteSpace($DatabaseUrl)) {
        $envFile = Join-Path $BackendDir ".env"
        if (Test-Path $envFile) {
          $envMatch = Get-Content $envFile | Where-Object { $_ -match "^DATABASE_URL=(.+)$" }
          if ($envMatch) {
            $DatabaseUrl = ($envMatch -split "=", 2)[1].Trim('"').Trim("'")
          }
        }
      }

      Push-Location $BackendDir
      $env:PORT = "$BackendPort"
      $env:HOST = "127.0.0.1"
      if (-not [string]::IsNullOrWhiteSpace($DatabaseUrl)) {
        $env:DATABASE_URL = $DatabaseUrl
      }

      $stdoutLog = Join-Path $BackendDir "dev-server-stdout.log"
      $stderrLog = Join-Path $BackendDir "dev-server-stderr.log"

      # Start tsx watch or dist/server.js
      $BackendProc = Start-Process -FilePath "npx" -ArgumentList "tsx", "watch", "src/server.ts" `
        -WorkingDirectory $BackendDir -PassThru -NoNewWindow `
        -RedirectStandardOutput $stdoutLog -RedirectStandardError $stderrLog
      Pop-Location

      Write-Host "⏳ Waiting for backend health check..." -ForegroundColor Yellow
      if (-not (Wait-ForBackend -Url "$ApiBaseUrl/health" -TimeoutSeconds 30)) {
        throw "Backend failed to become healthy at $ApiBaseUrl within 30s. Check logs: $stderrLog"
      }
      Write-Host "✅ Backend healthy at $ApiBaseUrl" -ForegroundColor Green
    }
  }

  # 2. Select Device (Windows Desktop or Chrome Web)
  $Device = if ($Web) { "chrome" } else { "windows" }
  Write-Host "🪟 Starting Apex ($Device) with Zero-Click Auto Hot Reload..." -ForegroundColor Cyan
  Write-Host "   💡 Any .dart file saved in frontend/lib triggers Hot Reload automatically." -ForegroundColor Gray
  Write-Host "   💡 Manual shortcuts: [r] Hot Reload  •  [R] Hot Restart  •  [p] Layout Paint  •  [q] Quit" -ForegroundColor Gray

  Push-Location $FrontendDir

  # Ensure packages are current
  flutter pub get --no-example

  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = "flutter.bat"
  $psi.Arguments = "run -d $Device --dart-define=APEX_API_BASE_URL=$ApiBaseUrl"
  $psi.WorkingDirectory = $FrontendDir
  $psi.UseShellExecute = $false
  $psi.RedirectStandardInput = $true

  $flutterProc = [System.Diagnostics.Process]::Start($psi)

  # Watch frontend/lib recursively for .dart edits (including external edits by Antigravity)
  $libDir = Join-Path $FrontendDir "lib"
  $watcher = New-Object System.IO.FileSystemWatcher
  $watcher.Path = $libDir
  $watcher.Filter = "*.dart"
  $watcher.IncludeSubdirectories = $true
  $watcher.NotifyFilter = [System.IO.NotifyFilters]::LastWrite -bor [System.IO.NotifyFilters]::FileName -bor [System.IO.NotifyFilters]::Size
  $watcher.EnableRaisingEvents = $true

  $reloadQueue = New-Object 'System.Collections.Concurrent.ConcurrentQueue[DateTime]'
  $onChanged = {
    $Event.MessageData.Enqueue([DateTime]::UtcNow)
  }
  $regChanged = Register-ObjectEvent $watcher "Changed" -MessageData $reloadQueue -Action $onChanged
  $regCreated = Register-ObjectEvent $watcher "Created" -MessageData $reloadQueue -Action $onChanged

  $lastReload = [DateTime]::MinValue
  $lastEventAt = [DateTime]::MinValue
  $pendingReload = $false

  try {
    while (-not $flutterProc.HasExited) {
      $evTime = [DateTime]::MinValue
      while ($reloadQueue.TryDequeue([ref]$evTime)) {
        $pendingReload = $true
        $lastEventAt = $evTime
      }

      # Debounce 400ms after last file write before sending 'r' to flutter run
      if ($pendingReload -and (([DateTime]::UtcNow - $lastEventAt).TotalMilliseconds -ge 400)) {
        if (([DateTime]::UtcNow - $lastReload).TotalMilliseconds -ge 800) {
          $pendingReload = $false
          $lastReload = [DateTime]::UtcNow
          Write-Host "`n⚡ File change detected — triggering Hot Reload..." -ForegroundColor Yellow
          $flutterProc.StandardInput.WriteLine("r")
          $flutterProc.StandardInput.Flush()
        }
      }

      if ([Console]::KeyAvailable) {
        $key = [Console]::ReadKey($true)
        $ch = $key.KeyChar
        if ($ch -eq 'q' -or $ch -eq 'Q') {
          $flutterProc.StandardInput.WriteLine("q")
          $flutterProc.StandardInput.Flush()
          break
        } elseif ($ch -eq 'r' -or $ch -eq 'R' -or $ch -eq 'p') {
          $flutterProc.StandardInput.Write($ch)
          $flutterProc.StandardInput.Flush()
        }
      }
      Start-Sleep -Milliseconds 100
    }
    $flutterProc.WaitForExit()
  } finally {
    $watcher.EnableRaisingEvents = $false
    Unregister-Event -SourceIdentifier $regChanged.Name -ErrorAction SilentlyContinue
    Unregister-Event -SourceIdentifier $regCreated.Name -ErrorAction SilentlyContinue
    $watcher.Dispose()
    if ($flutterProc -and -not $flutterProc.HasExited) {
      Stop-Process -Id $flutterProc.Id -Force -ErrorAction SilentlyContinue
    }
  }

  Pop-Location
} finally {
  if ($BackendProc -and -not $BackendProc.HasExited) {
    Write-Host "🛑 Stopping background backend process..." -ForegroundColor Yellow
    Stop-Process -Id $BackendProc.Id -Force -ErrorAction SilentlyContinue
  }
}
