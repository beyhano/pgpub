# pgbackup Windows installer.
#
# One-liner:
#   irm https://raw.githubusercontent.com/beyhano/pgpub/main/scripts/install-windows.ps1 | iex
# Or with a specific version:
#   & ([scriptblock]::Create((irm https://raw.githubusercontent.com/beyhano/pgpub/main/scripts/install-windows.ps1))) -Version v0.1.0
#
# Installs to %LOCALAPPDATA%\PGBackup (no admin required), creates .env with a
# random ENCRYPTION_KEY, a Start Menu shortcut, and launches the app.

param(
    [string]$Version = "latest",
    [switch]$Uninstall,
    [switch]$Purge,
    [switch]$NoRun,
    [switch]$NoDbTools
)

$ErrorActionPreference = "Stop"
$Repo = "beyhano/pgpub"
$AppName = "PGBackup"
$InstallDir = Join-Path $env:LOCALAPPDATA $AppName
$ExePath = Join-Path $InstallDir "pgbackup.exe"
$Shortcut = Join-Path ([Environment]::GetFolderPath("Programs")) "$AppName.lnk"

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

if ($Uninstall) {
    Get-Process pgbackup -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 400
    if (Test-Path $Shortcut) { Remove-Item $Shortcut -Force -ErrorAction SilentlyContinue }
    if (Test-Path $InstallDir) { Remove-Item -Recurse -Force $InstallDir }
    Write-Host "pgbackup uninstalled (removed $InstallDir)."
    exit 0
}

function Get-SecureHexKey {
    $b = New-Object byte[] 32
    [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($b)
    return -join ($b | ForEach-Object { $_.ToString("x2") })
}

if ($Version -eq "latest" -or [string]::IsNullOrWhiteSpace($Version)) {
    $rel = Invoke-RestMethod -UseBasicParsing "https://api.github.com/repos/$Repo/releases/latest"
    $Version = $rel.tag_name
}
if (-not $Version) { throw "Could not resolve latest version; pass -Version vX.Y.Z" }

$asset = "pgbackup-$Version-windows-x86_64.zip"
$base = "https://github.com/$Repo/releases/download/$Version"
$tmp = Join-Path $env:TEMP ("pgbackup-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Force -Path $tmp | Out-Null

try {
    Write-Host "Downloading $asset ($Version) ..."
    Invoke-WebRequest -UseBasicParsing "$base/$asset" -OutFile (Join-Path $tmp $asset)
    Invoke-WebRequest -UseBasicParsing "$base/SHA256SUMS.txt" -OutFile (Join-Path $tmp "SHA256SUMS.txt")

    Write-Host "Verifying SHA-256 ..."
    $sumsLines = Get-Content (Join-Path $tmp "SHA256SUMS.txt")
    $line = $sumsLines | Where-Object { ($_ -split '\s+')[-1] -eq $asset } | Select-Object -First 1
    if (-not $line) { throw "checksum for $asset not found" }
    $expected = ($line -split '\s+')[0].ToLower()
    $actual = (Get-FileHash (Join-Path $tmp $asset) -Algorithm SHA256).Hash.ToLower()
    if ($expected -ne $actual) { throw "checksum mismatch" }

    $extractDir = Join-Path $tmp "extract"
    Expand-Archive -Path (Join-Path $tmp $asset) -DestinationPath $extractDir -Force
    if (Test-Path (Join-Path $extractDir "pgbackup.exe")) {
        $sourceDir = $extractDir
    } else {
        $inner = Get-ChildItem $extractDir -Directory | Where-Object { Test-Path (Join-Path $_.FullName "pgbackup.exe") } | Select-Object -First 1
        if (-not $inner) { throw "pgbackup.exe not found in archive" }
        $sourceDir = $inner.FullName
    }

    Get-Process pgbackup -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 400
    New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
    Copy-Item (Join-Path $sourceDir "*") $InstallDir -Recurse -Force

    $envFile = Join-Path $InstallDir ".env"
    if (-not (Test-Path $envFile)) {
        $key = Get-SecureHexKey
        $dataDb = (Join-Path $InstallDir "data\pgbackup.db").Replace('\', '/')
        $backups = (Join-Path $InstallDir "backups")
        $content = @(
            "ENCRYPTION_KEY=$key",
            "SERVER_PORT=8086",
            "DATABASE_URL=sqlite://$dataDb",
            "BACKUP_DIR=$backups",
            "MAX_CONCURRENT_BACKUPS=6",
            "MAX_CONCURRENT_BACKUPS_PER_SERVER=2"
        ) -join "`r`n"
        Set-Content -LiteralPath $envFile -Value $content -Encoding ascii
        Write-Host "Created .env with a random ENCRYPTION_KEY."
    }

    $ws = New-Object -ComObject WScript.Shell
    $sc = $ws.CreateShortcut($Shortcut)
    $sc.TargetPath = $ExePath
    $sc.WorkingDirectory = $InstallDir
    $sc.IconLocation = $ExePath
    $sc.Save()

    if (-not $NoDbTools) {
        $fetchPg = Join-Path $InstallDir "scripts\fetch-pgsql.ps1"
        if (Test-Path -LiteralPath $fetchPg) {
            Write-Host "Provisioning PostgreSQL client tools (pg_dump / pg_restore) ..."
            try {
                & $fetchPg
            } catch {
                Write-Warning "Could not auto-provision PostgreSQL client tools: $($_.Exception.Message)"
            }
        }
        $fetchMy = Join-Path $InstallDir "scripts\fetch-mysql.ps1"
        if (Test-Path -LiteralPath $fetchMy) {
            Write-Host "Provisioning MySQL/MariaDB client tools (mysqldump / mysql) ..."
            try {
                & $fetchMy
            } catch {
                Write-Warning "Could not auto-provision MySQL/MariaDB client tools: $($_.Exception.Message)"
            }
        }
    }

    Write-Host "Installed to $InstallDir"
    if (-not $NoRun) {
        Start-Sleep -Milliseconds 300
        Start-Process -FilePath $ExePath -WorkingDirectory $InstallDir
        Write-Host "Opened pgbackup. UI: http://127.0.0.1:8086 (auth is always on)."
    }
}
finally {
    Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
}
