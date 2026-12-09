# Provision PostgreSQL client binaries (pg_dump / pg_restore) into the layout
# the app resolver understands: <repo>\pgsql-bin\<os>-<arch>\bin\
#
# Only windows-x86_64 has an official portable source (the EDB Windows x64 zip);
# for every other target the script prints actionable instructions and does NOT
# fabricate a download.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File .\scripts\fetch-pgsql.ps1
#   ... -Target windows-x86_64,linux-x86_64 -Version 18.4-1 -Force
#
# Exit code: 0 if every requested target was satisfied; 1 otherwise.

param(
    [string]$Version = "18.4-1",
    [string]$Target = "windows-x86_64",
    [switch]$Force,
    [string]$CacheDir = ""
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"

$root = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($CacheDir)) { $CacheDir = Join-Path $root "pgsql-cache" }

# Client files that make up a working pg_dump/pg_restore/psql on Windows x64.
$ClientFiles = @(
    "pg_dump.exe",
    "pg_restore.exe",
    "psql.exe",
    "libpq.dll",
    "libiconv-2.dll",
    "libintl-9.dll",
    "libcrypto-3-x64.dll",
    "libssl-3-x64.dll",
    "liblz4.dll",
    "libzstd.dll",
    "zlib1.dll",
    "libwinpthread-1.dll"
)

$results = @()

function Get-ClientVersion([string]$binDir) {
    $dump = Join-Path $binDir "pg_dump.exe"
    if (-not (Test-Path -LiteralPath $dump)) { return $null }
    try { return (& $dump --version) } catch { return $null }
}

function Install-WindowsX64 {
    param([string]$BinDir)

    $dump = Join-Path $BinDir "pg_dump.exe"
    $psql = Join-Path $BinDir "psql.exe"
    if ((Test-Path -LiteralPath $dump) -and (Test-Path -LiteralPath $psql) -and -not $Force) {
        return [pscustomobject]@{ Ok = $true; Reason = "already present" }
    }

    New-Item -ItemType Directory -Force -Path $CacheDir | Out-Null
    $zipName = "postgresql-$Version-windows-x64-binaries.zip"
    $zipPath = Join-Path $CacheDir $zipName
    $url = "https://get.enterprisedb.com/postgresql/$zipName"

    if (-not (Test-Path -LiteralPath $zipPath) -or $Force) {
        Write-Host "Downloading $url" -ForegroundColor Cyan
        $part = "$zipPath.part"
        try {
            Invoke-WebRequest -Uri $url -OutFile $part -UseBasicParsing
            Move-Item -Force -LiteralPath $part -Destination $zipPath
        } catch {
            if (Test-Path -LiteralPath $part) { Remove-Item -Force -LiteralPath $part }
            return [pscustomobject]@{ Ok = $false; Reason = "download failed: $($_.Exception.Message)" }
        }
    } else {
        Write-Host "Using cached $zipPath" -ForegroundColor DarkGray
    }

    # Extract into a scratch dir inside the cache, then stage the 11 files.
    $extractDir = Join-Path $CacheDir ("extract-" + [guid]::NewGuid().ToString("N"))
    $stageDir = Join-Path $CacheDir ("stage-" + [guid]::NewGuid().ToString("N"))
    try {
        Write-Host "Extracting $zipName ..." -ForegroundColor Cyan
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [System.IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $extractDir)

        $srcBin = Join-Path $extractDir "pgsql\bin"
        if (-not (Test-Path -LiteralPath $srcBin)) {
            throw "extracted archive has no pgsql\bin folder"
        }

        New-Item -ItemType Directory -Force -Path $stageDir | Out-Null
        foreach ($f in $ClientFiles) {
            $src = Join-Path $srcBin $f
            if (-not (Test-Path -LiteralPath $src)) { throw "missing client file in archive: $f" }
            Copy-Item -LiteralPath $src -Destination (Join-Path $stageDir $f) -Force
        }

        if (-not (Test-Path -LiteralPath (Join-Path $stageDir "pg_dump.exe"))) {
            throw "staged pg_dump.exe not found"
        }

        # Move staged files into place (create the destination only now).
        New-Item -ItemType Directory -Force -Path $BinDir | Out-Null
        foreach ($f in $ClientFiles) {
            Move-Item -Force -LiteralPath (Join-Path $stageDir $f) -Destination (Join-Path $BinDir $f)
        }
        return [pscustomobject]@{ Ok = $true; Reason = "installed from $zipName" }
    } catch {
        return [pscustomobject]@{ Ok = $false; Reason = "extract/copy failed: $($_.Exception.Message)" }
    } finally {
        if (Test-Path -LiteralPath $extractDir) { Remove-Item -Recurse -Force -LiteralPath $extractDir }
        if (Test-Path -LiteralPath $stageDir) { Remove-Item -Recurse -Force -LiteralPath $stageDir }
    }
}

function Show-Unsupported {
    param([string]$Tgt)

    Write-Host ""
    Write-Host "Target '$Tgt' has no official portable client binaries." -ForegroundColor Yellow
    Write-Host "PostgreSQL/EDB do not publish a portable zip for $Tgt." -ForegroundColor Yellow
    Write-Host "Options:" -ForegroundColor Yellow
    Write-Host "  (a) On the target OS, install the client with its package manager:"
    Write-Host "        Debian/Ubuntu : apt-get install postgresql-client"
    Write-Host "        Fedora/RHEL   : dnf install postgresql"
    Write-Host "        Arch          : pacman -S postgresql"
    Write-Host "  (b) Extract the client from the distro package, e.g.:"
    Write-Host "        apt-get download postgresql-client-<ver>"
    Write-Host "        dpkg-deb -x postgresql-client-<ver>*.deb pgsql-extract"
    Write-Host "  Then copy pg_dump / pg_restore / psql (+ libs) into:"
    Write-Host "        $root\pgsql-bin\$Tgt\bin\"
}

foreach ($tgt in ($Target -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })) {
    $binDir = Join-Path $root ("pgsql-bin\" + $tgt + "\bin")

    if ($tgt -eq "windows-x86_64") {
        $r = Install-WindowsX64 -BinDir $binDir
        $ver = if ($r.Ok) { Get-ClientVersion $binDir } else { $null }
        $results += [pscustomobject]@{ Target = $tgt; Dir = $binDir; Ok = $r.Ok; Detail = $(if ($r.Ok) { $ver } else { $r.Reason }) }
        if (-not $r.Ok) { Write-Host "FAILED $tgt : $($r.Reason)" -ForegroundColor Red }
    } else {
        Show-Unsupported -Tgt $tgt
        $results += [pscustomobject]@{ Target = $tgt; Dir = $binDir; Ok = $false; Detail = "no portable binaries published; use package manager or distro package" }
    }
}

Write-Host ""
Write-Host "===== Summary =====" -ForegroundColor Cyan
foreach ($r in $results) {
    $status = if ($r.Ok) { "OK" } else { "SKIPPED" }
    $color = if ($r.Ok) { "Green" } else { "Yellow" }
    Write-Host ("[{0,-7}] {1,-18} {2}" -f $status, $r.Target, $r.Dir) -ForegroundColor $color
    Write-Host ("          {0}" -f $r.Detail)
}

$anyFailed = $results | Where-Object { -not $_.Ok }
if ($anyFailed) { exit 1 }
exit 0
