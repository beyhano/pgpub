# pgbackup Releases

Public release/installer repository for **pgbackup** — a single-executable
PostgreSQL/MySQL backup manager with an embedded web UI.

## Install

**Linux** (fully static musl; installs a systemd service under /opt/pgbackup):

```sh
curl -fsSL https://raw.githubusercontent.com/beyhano/pgpub/main/scripts/install-linux.sh | sudo sh
```

Specific version or uninstall:

```sh
curl -fsSL https://raw.githubusercontent.com/beyhano/pgpub/main/scripts/install-linux.sh | sudo sh -s -- --version v0.1.0
curl -fsSL https://raw.githubusercontent.com/beyhano/pgpub/main/scripts/install-linux.sh | sudo sh -s -- --uninstall
```

**Windows** (installs to %LOCALAPPDATA%\PGBackup, no admin required):

```powershell
irm https://raw.githubusercontent.com/beyhano/pgpub/main/scripts/install-windows.ps1 | iex
```

## Downloads

All Linux builds are fully static `musl` binaries (run on any distro: Alpine,
Debian/Ubuntu, Fedora, Arch, Raspberry Pi OS, containers). Windows is a standalone `.exe`.

- `linux-x86_64.tar.gz` — 64-bit Intel/AMD Linux (static musl)
- `linux-aarch64.tar.gz` — 64-bit ARM Linux (Raspberry Pi 3/4/5, ARM servers)
- `linux-armv7.tar.gz` — 32-bit ARMv7 Linux
- `linux-i686.tar.gz` — 32-bit x86 Linux
- `windows-x86_64.zip` — 64-bit Windows
- `SHA256SUMS.txt` — verify with `sha256sum -c SHA256SUMS.txt`

## First run

1. Open the UI at `http://127.0.0.1:8086` (auth is always on; first-run admin is seeded or a random password is printed to the console).
2. Provision DB client tools: `scripts/fetch-pgsql.ps1` / `scripts/fetch-mysql.ps1` (Windows x64) or install `postgresql-client` / `mysql-client` from your package manager.