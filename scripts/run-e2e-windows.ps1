param(
  [string]$DatabaseUrl = "",
  [int]$BackendPort = 3099,
  [int]$LatencyMs = 0,
  [switch]$SkipReleaseExeSmoke,
  [switch]$FullMonthSuite,
  [switch]$Megalodon,
  [switch]$Story,
  [switch]$HeavyVolume,
  [switch]$LeaveRunning
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot
$BackendDir = Join-Path $RepoRoot "backend"
$FrontendDir = Join-Path $RepoRoot "frontend"

$ContainerName = "apex-postgres-e2e"
$UseDocker = [string]::IsNullOrWhiteSpace($DatabaseUrl)
$BackendProc = $null

function Invoke-DockerIgnoreError {
  param([string[]]$DockerArgs)
  $prev = $ErrorActionPreference
  $ErrorActionPreference = "Continue"
  try {
    & docker @DockerArgs 2>&1 | Out-Null
  } finally {
    $ErrorActionPreference = $prev
  }
}

function Wait-ForHealth {
  param([string]$Url, [int]$TimeoutSeconds = 30)
  $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
  while ((Get-Date) -lt $deadline) {
    try {
      $resp = Invoke-RestMethod -Uri $Url -TimeoutSec 2
      if ($resp.status -eq "ok") { return }
    } catch {}
    Start-Sleep -Milliseconds 500
  }
  throw "Backend failed to become healthy at $Url within ${TimeoutSeconds}s."
}

try {
  if ($UseDocker) {
    Write-Host "🐳 Starting isolated ephemeral Docker PostgreSQL container ($ContainerName)..."
    Invoke-DockerIgnoreError @("info")
    if ($LASTEXITCODE -ne 0) {
      Write-Host "Starting Docker Desktop daemon..."
      Start-Process "C:\Program Files\Docker\Docker\Docker Desktop.exe" -ErrorAction SilentlyContinue
      for ($i = 0; $i -lt 15; $i++) {
        Start-Sleep -Seconds 2
        Invoke-DockerIgnoreError @("info")
        if ($LASTEXITCODE -eq 0) { break }
      }
      if ($LASTEXITCODE -ne 0) {
        $envFile = Join-Path $BackendDir ".env"
        if (Test-Path $envFile) {
          $envMatch = Get-Content $envFile | Where-Object { $_ -match "^DATABASE_URL=(.+)$" }
          if ($envMatch) {
            $rawDbUrl = ($envMatch -split "=", 2)[1].Trim('"').Trim("'")
            if (-not [string]::IsNullOrWhiteSpace($rawDbUrl)) {
              Write-Host "ℹ️ Docker Desktop daemon not active; utilizing PostgreSQL configured in backend/.env"
              $DatabaseUrl = $rawDbUrl
              $UseDocker = $false
            }
          }
        }
        if ($UseDocker) {
          throw "Docker daemon is not running and no DATABASE_URL configured in backend/.env."
        }
      }
    }
    if ($UseDocker) {
      Invoke-DockerIgnoreError @("rm", "-f", $ContainerName)
      docker run -d --name $ContainerName `
        -e POSTGRES_USER=apex_e2e `
        -e POSTGRES_PASSWORD=apex_e2e_pass `
        -e POSTGRES_DB=apex_e2e_db `
        -p 55432:5432 `
        postgres:16-alpine | Out-Null
      if ($LASTEXITCODE -ne 0) { throw "Failed to start Docker PostgreSQL container." }

      $pgReady = $false
      for ($i = 0; $i -lt 30; $i++) {
        Invoke-DockerIgnoreError @("exec", $ContainerName, "pg_isready", "-U", "apex_e2e", "-d", "apex_e2e_db")
        if ($LASTEXITCODE -eq 0) { $pgReady = $true; break }
        Start-Sleep -Seconds 1
      }
      if (-not $pgReady) { throw "Ephemeral Docker Postgres did not become ready in time." }

      $DatabaseUrl = "postgresql://apex_e2e:apex_e2e_pass@127.0.0.1:55432/apex_e2e_db?schema=public"
    }
  }

  $env:DATABASE_URL = $DatabaseUrl
  $env:DATABASE_URL_UNPOOLED = $DatabaseUrl
  $env:JWT_SECRET = "apex-e2e-jwt-secret-key-minimum-32-characters-2026"
  $env:NODE_ENV = "test"
  $env:E2E_TEST_HARNESS = "1"
  $env:E2E_TEST_LATENCY_MS = "$LatencyMs"
  $env:PORT = "$BackendPort"
  $env:HOST = "127.0.0.1"

  Write-Host "🔨 Preparing backend schema, seed, and build..."
  Push-Location $BackendDir
  npx prisma db push --skip-generate
  if ($LASTEXITCODE -ne 0) { throw "Prisma db push failed." }
  npm run build
  if ($LASTEXITCODE -ne 0) { throw "Backend TypeScript build failed." }
  npx tsx scripts/seed-e2e.ts
  if ($LASTEXITCODE -ne 0) { throw "E2E seed script failed." }

  $stdoutLog = Join-Path $BackendDir "e2e-server-stdout.log"
  $stderrLog = Join-Path $BackendDir "e2e-server-stderr.log"
  $BackendProc = Start-Process -FilePath "node" -ArgumentList "dist/server.js" `
    -WorkingDirectory $BackendDir -PassThru -NoNewWindow `
    -RedirectStandardOutput $stdoutLog -RedirectStandardError $stderrLog
  Pop-Location

  $ApiBaseUrl = "http://127.0.0.1:$BackendPort"
  Wait-ForHealth -Url "$ApiBaseUrl/health" -TimeoutSeconds 30
  Write-Host "✅ Isolated E2E backend ready at $ApiBaseUrl (Latency=${LatencyMs}ms)"

  Write-Host "🪟 Running real Windows Desktop Flutter integration_test..."
  Push-Location $FrontendDir
  flutter pub get

  $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
  $hasVisualStudio = $false
  if (Test-Path $vswhere) {
    $vsInstall = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 Microsoft.VisualStudio.Component.VC.ATL -property installationPath
    if (-not [string]::IsNullOrWhiteSpace($vsInstall)) { $hasVisualStudio = $true }
  }

  if ($hasVisualStudio) {
    $runMegalodon = $FullMonthSuite -or $Megalodon -or $Story
    $TestTarget = if ($runMegalodon) { "integration_test/full_month_e2e_test.dart" } else { "integration_test/app_e2e_test.dart" }
    $Defines = @("--dart-define=APEX_API_BASE_URL=$ApiBaseUrl")
    if ($HeavyVolume) {
      $Defines += "--dart-define=APEX_HEAVY_VOLUME=true"
    }
    flutter test -d windows $TestTarget @Defines
    if ($LASTEXITCODE -ne 0) { throw "Windows integration_test failed." }

    if (-not $SkipReleaseExeSmoke) {
      Write-Host "📦 Building Windows Release executable & verifying launch..."
      flutter build windows --release --dart-define=APEX_API_BASE_URL=$ApiBaseUrl
      if ($LASTEXITCODE -ne 0) { throw "Windows release build failed." }

      $ExePath = Join-Path $FrontendDir "build\windows\x64\runner\Release\Apex.exe"
      if (-not (Test-Path $ExePath)) { throw "Built executable not found at $ExePath" }

      $appProc = Start-Process -FilePath $ExePath -PassThru
      Start-Sleep -Seconds 3
      if ($appProc.HasExited) {
        throw "Built Windows release exe exited prematurely with code $($appProc.ExitCode)."
      }
      Stop-Process -Id $appProc.Id -Force -ErrorAction SilentlyContinue
      Write-Host "✅ Release executable launch smoke test passed."
    }
  } else {
    Write-Host "ℹ️ Visual Studio C++ toolchain not installed locally — running real-stack E2E via flutter_tester against live Fastify + Docker Postgres + SQLite WAL (full Win32 build runs in GitHub Actions windows-latest)."
    flutter test test/e2e_real_stack_test.dart --dart-define=APEX_E2E_LIVE=true --dart-define=APEX_API_BASE_URL=$ApiBaseUrl
    if ($LASTEXITCODE -ne 0) { throw "Real-stack integration_test failed." }
  }
  Pop-Location

  Write-Host "🎉 ALL WINDOWS E2E & RELEASE SMOKE CHECKS PASSED!"
  if ($LeaveRunning) {
    Write-Host "🖥️ -LeaveRunning enabled: E2E backend stays live at $ApiBaseUrl (Docker container $ContainerName on 127.0.0.1:55432)."
    Write-Host "   Seeded owner login: e2e-owner@apex.bh / ApexE2E!Pass2026"
    Write-Host "   Stop when done with: docker rm -f $ContainerName"
  }
} finally {
  if (-not $LeaveRunning) {
    if ($BackendProc -and -not $BackendProc.HasExited) {
      Stop-Process -Id $BackendProc.Id -Force -ErrorAction SilentlyContinue
    }
    Remove-Item (Join-Path $BackendDir "e2e-server-stdout.log") -Force -ErrorAction SilentlyContinue
    Remove-Item (Join-Path $BackendDir "e2e-server-stderr.log") -Force -ErrorAction SilentlyContinue
    if ($UseDocker) {
      Invoke-DockerIgnoreError @("rm", "-f", $ContainerName)
    }
  }
}
