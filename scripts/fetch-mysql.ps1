# Provision a MySQL/MariaDB client (mysqldump + mysql) into the layout the app
# resolver understands: <repo>\mysql-bin\<os>-<arch>\bin\
#
# Source: MariaDB winx64 zip (verified reachable at archive.mariadb.org). The
# MariaDB client is broadly compatible with MySQL servers and is the only
# reliably fetchable portable Windows bundle without a login-walled download.
#
# Other targets: no official portable client here — use the OS package manager
# (mysql-client / mariadb-client) or extract from a distro package, then place
# mysqldump/mysql into mysql-bin\<os>-<arch>\bin\.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File .\scripts\fetch-mysql.ps1
#   ... -Version 11.4.4 -Target windows-x86_64 -Force
# Exit 0 if the requested target was satisfied; 1 otherwise.

param(
    [string]$Version = "11.4.4",
    [string]$Target = "windows-x86_64",
    [switch]$Force,
    [string]$CacheDir = ""
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"

$root = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($CacheDir)) { $CacheDir = Join-Path $root "mysql-cache" }

function Get-ClientVersion([string]$binDir) {
    $dump = Join-Path $binDir "mysqldump.exe"
    if (-not (Test-Path -LiteralPath $dump)) { return $null }
    try { return (& $dump --version) } catch { return $null }
}

function Install-WindowsX64 {
    param([string]$BinDir)

    $dump = Join-Path $BinDir "mysqldump.exe"
    if ((Test-Path -LiteralPath $dump) -and -not $Force) {
        return [pscustomobject]@{ Ok = $true; Reason = "already present" }
    }

    New-Item -ItemType Directory -Force -Path $CacheDir | Out-Null
    $zipName = "mariadb-$Version-winx64.zip"
    $zipPath = Join-Path $CacheDir $zipName
    $url = "https://archive.mariadb.org/mariadb-$Version/winx64-packages/$zipName"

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

    $extractDir = Join-Path $CacheDir ("extract-" + [guid]::NewGuid().ToString("N"))
    try {
        Write-Host "Extracting $zipName ..." -ForegroundColor Cyan
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [System.IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $extractDir)

        # The archive has a single top folder (mariadb-<ver>-winx64) with bin\.
        $binSrc = Get-ChildItem -Path $extractDir -Directory -Recurse |
            Where-Object { $_.Name -eq "bin" -and (Test-Path (Join-Path $_.FullName "mysqldump.exe")) } |
            Select-Object -First 1
        if (-not $binSrc) { throw "archive has no bin\mysqldump.exe" }

        New-Item -ItemType Directory -Force -Path $BinDir | Out-Null
        foreach ($f in @("mysqldump.exe", "mysql.exe")) {
            $src = Join-Path $binSrc.FullName $f
            if (-not (Test-Path -LiteralPath $src)) { throw "missing $f in archive" }
            Copy-Item -LiteralPath $src -Destination (Join-Path $BinDir $f) -Force
        }
        # Copy every DLL alongside the client so runtime deps are satisfied.
        Get-ChildItem -LiteralPath $binSrc.FullName -Filter *.dll -File |
            ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $BinDir $_.Name) -Force }

        return [pscustomobject]@{ Ok = $true; Reason = "installed from $zipName" }
    } catch {
        return [pscustomobject]@{ Ok = $false; Reason = "extract/copy failed: $($_.Exception.Message)" }
    } finally {
        if (Test-Path -LiteralPath $extractDir) { Remove-Item -Recurse -Force -LiteralPath $extractDir }
    }
}

function Show-Unsupported([string]$Tgt) {
    Write-Host ""
    Write-Host "Target '$Tgt' has no portable MySQL client in this script." -ForegroundColor Yellow
    Write-Host "Options:" -ForegroundColor Yellow
    Write-Host "  Debian/Ubuntu : apt-get install mysql-client   (or mariadb-client)"
    Write-Host "  Fedora/RHEL   : dnf install mysql             (or mariadb)"
    Write-Host "  Arch          : pacman -S mariadb-clients"
    Write-Host "  Then copy mysqldump / mysql (+ libs) into: $root\mysql-bin\$Tgt\bin\"
}

$results = @()
foreach ($tgt in ($Target -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })) {
    $binDir = Join-Path $root ("mysql-bin\" + $tgt + "\bin")
    if ($tgt -eq "windows-x86_64") {
        $r = Install-WindowsX64 -BinDir $binDir
        $ver = if ($r.Ok) { Get-ClientVersion $binDir } else { $null }
        $results += [pscustomobject]@{ Target = $tgt; Dir = $binDir; Ok = $r.Ok; Detail = $(if ($r.Ok) { $ver } else { $r.Reason }) }
        if (-not $r.Ok) { Write-Host "FAILED $tgt : $($r.Reason)" -ForegroundColor Red }
    } else {
        Show-Unsupported -Tgt $tgt
        $results += [pscustomobject]@{ Target = $tgt; Dir = $binDir; Ok = $false; Detail = "no portable client; use package manager" }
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

if ($results | Where-Object { -not $_.Ok }) { exit 1 }
exit 0
