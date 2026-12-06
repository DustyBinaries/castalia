<#
.SYNOPSIS
  Castalia CI: builds the framework, Magister and the DUnit suite with Delphi 7 and runs the tests.

.DESCRIPTION
  Needs a Windows machine with Delphi 7 (its command-line compiler and Borland make), Indy 10,
  DUnit and json4delphi, as for `make test` (see CLAUDE.md). Exit code 0 only when every step passed.

  Environment:
    COMPONENTES          required: Indy10 and ACBr live under it (the Makefiles read it)
    CASTALIA_D7_BIN      Delphi 7 Bin folder (default: C:\Program Files (x86)\Borland\Delphi7\Bin)
    CASTALIA_SQLITE_LIB  -Extended only: 32-bit sqlite3.dll for `make test-data`

.PARAMETER Extended
  Also runs the slower checks: adapter tests (test-data), FastMM leak check (test-leaks) and the
  mock SMTP server's own tests (test-tools, when Python is on PATH).

.PARAMETER Delphi
  Delphi 7 Bin folder, overrides CASTALIA_D7_BIN.

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File scripts\ci.ps1
#>
param(
  [switch]$Extended,
  [string]$Delphi
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$Failures = New-Object System.Collections.ArrayList
$Started = Get-Date

function Fail([string]$Message) {
  Write-Host "CI: $Message" -ForegroundColor Red
  exit 1
}

function Section([string]$Title) {
  Write-Host ""
  Write-Host "=== $Title ===" -ForegroundColor Cyan
}

# Runs `make <args>` in $Dir. Returns @{ Code = exit code; Output = text }.
function Invoke-Make([string]$Dir, [string[]]$MakeArgs) {
  Push-Location $Dir
  try {
    $ErrorActionPreference = 'Continue'   # native stderr must not abort the script
    & make @MakeArgs | Tee-Object -Variable captured | Out-Host
    $code = $LASTEXITCODE
  } finally {
    $ErrorActionPreference = 'Stop'
    Pop-Location
  }
  return @{ Code = $code; Output = ($captured | Out-String) }
}

function Step([string]$Name, [string]$Dir, [string[]]$MakeArgs) {
  Section $Name
  $r = Invoke-Make $Dir $MakeArgs
  if ($r.Code -ne 0) {
    [void]$Failures.Add($Name)
    Write-Host "FAILED: $Name (make exit code $($r.Code))" -ForegroundColor Red
  }
  return $r
}

# ---- environment checks -------------------------------------------------------------------

if (-not $env:COMPONENTES) { Fail 'COMPONENTES is not set (Indy10 and ACBr are read from it).' }
if (-not (Test-Path (Join-Path $env:COMPONENTES 'Indy10'))) { Fail "No Indy10 folder under COMPONENTES ($env:COMPONENTES)." }

if (-not $Delphi) { $Delphi = $env:CASTALIA_D7_BIN }
if (-not $Delphi) { $Delphi = 'C:\Program Files (x86)\Borland\Delphi7\Bin' }
if (-not (Test-Path (Join-Path $Delphi 'dcc32.exe'))) { Fail "dcc32.exe not found in '$Delphi' (set CASTALIA_D7_BIN)." }
if (-not (Test-Path (Join-Path $Delphi 'make.exe')))  { Fail "make.exe not found in '$Delphi'." }

# The Delphi 7 folder must come first: another dcc32 or make on PATH (a modern Delphi, GNU make)
# would build the wrong thing. Its grep.exe shadows the real one, which the scripts here do not use.
$env:PATH = "$Delphi;$env:PATH"
$dcc = (Get-Command dcc32).Source
$mk = (Get-Command make).Source
if ((Split-Path -Parent $dcc) -ne (Resolve-Path $Delphi).Path) { Fail "dcc32 on PATH is $dcc, not the Delphi 7 one." }
if ((Split-Path -Parent $mk) -ne (Resolve-Path $Delphi).Path) { Fail "make on PATH is $mk, not the Delphi 7 one." }
$banner = & dcc32 | Out-String
if ($banner -notmatch 'Version 15\.0') { Fail "dcc32 is not Delphi 7 (VER150): $($banner.Trim().Split("`n")[0])" }

Write-Host "Delphi 7: $dcc"
Write-Host "COMPONENTES: $env:COMPONENTES"
Write-Host "Castalia: $(& { Select-String -Path (Join-Path $Root 'src\CastaliaVersion.pas') -Pattern "CastaliaRelease = '([^']+)'" } | ForEach-Object { $_.Matches[0].Groups[1].Value })"

# ---- build everything from scratch -----------------------------------------------------------
# A failed build deletes tests\build\CastaliaTests.exe but an up-to-date one is run as is, so
# every build starts from a clean tree: a stale exe can never stand in for a green result.

Invoke-Make $Root @('clean') | Out-Null
Invoke-Make (Join-Path $Root 'magister') @('clean') | Out-Null
Invoke-Make (Join-Path $Root 'tests') @('clean') | Out-Null

[void](Step 'Framework units (debug and release)' $Root @())
[void](Step 'Magister' (Join-Path $Root 'magister') @())
if (-not (Test-Path (Join-Path $Root 'magister\build\Magister.exe'))) { [void]$Failures.Add('Magister.exe missing') }

# ---- the DUnit suite ---------------------------------------------------------------------------

$tests = Join-Path $Root 'tests'
$exe = Join-Path $tests 'build\CastaliaTests.exe'
$r = Step 'DUnit suite (make test)' $tests @('test')
if ($r.Code -ne 0 -and $r.Output -match 'FileCollect') {
  # TTestSessionStores.FileCollect is timing-dependent (CLAUDE.md). Rerun once, in full: the
  # whole suite has to pass, so a real failure still fails the build.
  Write-Host 'WARNING: FileCollect failed, which is timing-dependent. Rerunning the suite once.' -ForegroundColor Yellow
  [void]$Failures.Remove('DUnit suite (make test)')
  $r = Step 'DUnit suite (rerun)' $tests @('test')
  if ($r.Code -eq 0) { Write-Host 'WARNING: the suite passed on the rerun.' -ForegroundColor Yellow }
}
if (-not (Test-Path $exe)) { [void]$Failures.Add('CastaliaTests.exe was not built') }
elseif ((Get-Item $exe).LastWriteTime -lt $Started) { [void]$Failures.Add('CastaliaTests.exe is older than this run (stale)') }

# ---- slower checks -----------------------------------------------------------------------------

if ($Extended) {
  if ($env:CASTALIA_SQLITE_LIB) {
    [void](Step 'Adapter tests (make test-data)' $tests @('test-data'))
  } else {
    Write-Host 'Skipping test-data: CASTALIA_SQLITE_LIB is not set.' -ForegroundColor Yellow
  }
  [void](Step 'Leak check (make test-leaks)' $tests @('test-leaks'))
  if (Get-Command python -ErrorAction SilentlyContinue) {
    [void](Step 'Mock SMTP tool tests (make test-tools)' $tests @('test-tools'))
  } else {
    Write-Host 'Skipping test-tools: Python is not on PATH.' -ForegroundColor Yellow
  }
}

# ---- result ------------------------------------------------------------------------------------

Section 'Result'
$elapsed = [int]((Get-Date) - $Started).TotalSeconds
if ($Failures.Count -gt 0) {
  Write-Host "CI FAILED after ${elapsed}s: $($Failures -join '; ')" -ForegroundColor Red
  exit 1
}
Write-Host "CI passed in ${elapsed}s." -ForegroundColor Green
exit 0
