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
  Write-Host "🪟 Starting Apex ($Device) with Live Stateful Hot Reload..." -ForegroundColor Cyan
  Write-Host "   💡 You can talk to Antigravity to change code, or use these keyboard shortcuts:" -ForegroundColor Gray
  Write-Host "      [r] Hot Reload  •  [R] Hot Restart  •  [p] Toggle Layout Paint  •  [q] Quit" -ForegroundColor Gray

  Push-Location $FrontendDir

  # Ensure packages are current
  flutter pub get --no-example

  $Defines = @(
    "--dart-define=APEX_API_BASE_URL=$ApiBaseUrl"
  )

  # Launch Flutter interactive session
  $flutterArgs = @("run", "-d", $Device) + $Defines
  & flutter @flutterArgs

  Pop-Location
} finally {
  if ($BackendProc -and -not $BackendProc.HasExited) {
    Write-Host "🛑 Stopping background backend process..." -ForegroundColor Yellow
    Stop-Process -Id $BackendProc.Id -Force -ErrorAction SilentlyContinue
  }
}
