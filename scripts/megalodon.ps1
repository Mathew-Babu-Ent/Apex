param(
  [ValidateSet('full', 'seed', 'resume')]
  [string]$Mode = 'full',
  [string]$Only = '',
  [ValidateSet('local', 'neon')]
  [string]$Target = 'local',
  [switch]$HeavyVolume,
  [switch]$IsolateJourneys,
  [switch]$KeepUp
)

$ErrorActionPreference = 'Stop'
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$BackendDir = Join-Path $RepoRoot 'backend'
$FrontendDir = Join-Path $RepoRoot 'frontend'
$ComposeFile = Join-Path $RepoRoot 'docker-compose.test.yml'

$AdminEmail = 'admin@apex.bh'
$AdminPassword = 'ApexE2eAdmin!2026'
$BackendProc = $null

try {
  if ($Target -eq 'local') {
    Write-Host "[Megalodon] Starting ephemeral Docker Postgres (5439) & Redis (6389)..." -ForegroundColor Cyan
    Push-Location $RepoRoot
    docker compose -f $ComposeFile up -d --wait
    if ($LASTEXITCODE -ne 0) { throw "docker compose up failed" }
    Pop-Location

    $env:DATABASE_URL = 'postgresql://apex_e2e:apex_e2e_local_only@127.0.0.1:5439/apex_e2e'
    $env:DATABASE_URL_UNPOOLED = 'postgresql://apex_e2e:apex_e2e_local_only@127.0.0.1:5439/apex_e2e'
    $env:REDIS_URL = 'redis://127.0.0.1:6389'
    $env:PORT = '3000'
    $env:NODE_ENV = 'development'
    $env:ALLOW_PUBLIC_REGISTRATION = 'false'
    $env:JWT_SECRET = 'apex_e2e_local_only_jwt_secret_minimum_32_chars'
    $env:PLATFORM_ADMIN_EMAIL = $AdminEmail
    $env:PLATFORM_ADMIN_PASSWORD = $AdminPassword

    Push-Location $BackendDir
    if ($Mode -ne 'resume') {
      Write-Host "[Megalodon] Syncing Prisma schema & seeding baseline permissions/admin..." -ForegroundColor Cyan
      npx prisma db push --skip-generate
      if ($LASTEXITCODE -ne 0) { throw "prisma db push failed" }
      npx tsx prisma/seed.ts
      if ($LASTEXITCODE -ne 0) { throw "prisma/seed.ts failed" }
      node prisma/seed-admin.mjs
      if ($LASTEXITCODE -ne 0) { throw "prisma/seed-admin.mjs failed" }
    }
    if (-not (Test-Path (Join-Path $BackendDir 'dist\server.js'))) {
      Write-Host "[Megalodon] Building backend TypeScript..." -ForegroundColor Cyan
      npm run build
      if ($LASTEXITCODE -ne 0) { throw "backend build failed" }
    }

    Write-Host "[Megalodon] Booting Fastify backend on http://127.0.0.1:3000..." -ForegroundColor Cyan
    $BackendOutLog = Join-Path $RepoRoot 'megalodon-backend.out.log'
    $BackendErrLog = Join-Path $RepoRoot 'megalodon-backend.err.log'
    $BackendProc = Start-Process -FilePath 'node' -ArgumentList 'dist/server.js' -WorkingDirectory $BackendDir -PassThru -RedirectStandardOutput $BackendOutLog -RedirectStandardError $BackendErrLog
    Pop-Location

    $Healthy = $false
    for ($i = 0; $i -lt 30; $i++) {
      Start-Sleep -Seconds 1
      try {
        $resp = Invoke-WebRequest -Uri 'http://127.0.0.1:3000/health' -UseBasicParsing -TimeoutSec 2
        if ($resp.StatusCode -eq 200) {
          $Healthy = $true
          break
        }
      } catch {}
    }
    if (-not $Healthy) {
      throw "Backend failed to become healthy on http://127.0.0.1:3000/health"
    }
    Write-Host "[Megalodon] Backend healthy." -ForegroundColor Green
  }

  $DartDefines = @(
    "--dart-define=MEGALODON_MODE=$Mode",
    "--dart-define=APEX_TARGET=$Target",
    "--dart-define=APEX_API_BASE_URL=http://127.0.0.1:3000",
    "--dart-define=APEX_REPO_ROOT=$RepoRoot",
    "--dart-define=APEX_ADMIN_EMAIL=$AdminEmail",
    "--dart-define=APEX_ADMIN_PASSWORD=$AdminPassword",
    "--dart-define=APEX_HEAVY_VOLUME=$($HeavyVolume.IsPresent.ToString().ToLower())",
    "--dart-define=MEGALODON_ISOLATE_JOURNEYS=$($IsolateJourneys.IsPresent.ToString().ToLower())"
  )
  if ($Only -ne '') {
    $DartDefines += "--dart-define=MEGALODON_ONLY=$Only"
  }

  Push-Location $FrontendDir
  Write-Host "[Megalodon] Running Flutter E2E ($Mode)..." -ForegroundColor Cyan
  & flutter test integration_test/full_month_e2e_test.dart -d windows @DartDefines
  $TestExit = $LASTEXITCODE
  Pop-Location

  if ($TestExit -ne 0) {
    exit $TestExit
  }
} finally {
  if ($BackendProc -and -not $BackendProc.HasExited) {
    Write-Host "[Megalodon] Stopping backend server..." -ForegroundColor DarkGray
    Stop-Process -Id $BackendProc.Id -Force -ErrorAction SilentlyContinue
  }
  if ($Target -eq 'local' -and -not $KeepUp) {
    Write-Host "[Megalodon] Tearing down ephemeral Docker stack..." -ForegroundColor DarkGray
    Push-Location $RepoRoot
    docker compose -f $ComposeFile down -v | Out-Null
    Pop-Location
  }
}
