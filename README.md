# pgbackup Releases

Public binary distribution and installer repository for **pgbackup** — a single-executable PostgreSQL & MySQL/MariaDB backup manager with an embedded web UI.

## Quick Install

### Linux (Static `musl`, `systemd` & Alpine `OpenRC`)

Works with POSIX `/bin/sh` (`curl`, `tar`, and `sha256sum` required). Automatically detects CPU architecture and distro package manager (`apk`, `apt-get`, `dnf`/`yum`, `pacman`, `zypper`), installs PostgreSQL & MySQL/MariaDB client tools (including Alpine `mariadb-connector-c` for MySQL 8 `caching_sha2_password` auth), verifies `SHA256SUMS.txt`, creates `/etc/pgbackup/pgbackup.env` with a random `ENCRYPTION_KEY`, installs `/opt/pgbackup/pgbackup`, and configures a `systemd` or Alpine `OpenRC` service:

```sh
curl -fsSL https://raw.githubusercontent.com/beyhano/pgpub/main/scripts/install-linux.sh | sudo sh
```

Install a specific release version:

```sh
curl -fsSL https://raw.githubusercontent.com/beyhano/pgpub/main/scripts/install-linux.sh | sudo sh -s -- --version v0.1.13
```

### Windows (x64, No Admin Required)

Downloads the latest release, verifies `SHA256SUMS.txt`, installs to `%LOCALAPPDATA%\PGBackup`, automatically provisions portable PostgreSQL & MySQL/MariaDB client binaries (`pg_dump`/`pg_restore`/`mysqldump`), creates `.env` with a random `ENCRYPTION_KEY`, adds a Start Menu shortcut, and launches the app:

```powershell
irm https://raw.githubusercontent.com/beyhano/pgpub/main/scripts/install-windows.ps1 | iex
```

Install a specific release version:

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/beyhano/pgpub/main/scripts/install-windows.ps1))) -Version v0.1.13
```

## First Run

1. Open the web dashboard at `http://<server-ip>:8086` (or `http://127.0.0.1:8086` locally).
2. Create the initial admin account on the first-run setup screen (authentication is always enabled).
3. Start adding PostgreSQL or MySQL/MariaDB servers — client tools are already provisioned automatically by the installer. *(Pass `--no-db-tools` on Linux or `-NoDbTools` on Windows to skip auto-provisioning.)*

## Configuration, Service & Logs (Linux)

| Item | Path |
|------|------|
| Config & `ENCRYPTION_KEY` | `/etc/pgbackup/pgbackup.env` |
| SQLite DB & Backups | `/var/lib/pgbackup/` |
| Binary & Symlink | `/opt/pgbackup/pgbackup` → `/usr/local/bin/pgbackup` |
| Systemd Unit | `/etc/systemd/system/pgbackup.service` |
| OpenRC Service & Log (Alpine) | `/etc/init.d/pgbackup` · `/var/log/pgbackup.log` |

**Debian / Ubuntu / Fedora / Arch / Raspberry Pi OS (`systemd`):**
```sh
sudo systemctl status pgbackup
sudo systemctl restart pgbackup
sudo journalctl -u pgbackup -f
```

**Alpine Linux (`OpenRC`):**
```sh
sudo rc-service pgbackup status
sudo rc-service pgbackup restart
tail -f /var/log/pgbackup.log
```

*(On minimal containers without `systemd` or `OpenRC`, run manually after install: `set -a; . /etc/pgbackup/pgbackup.env; set +a; /opt/pgbackup/pgbackup`.)*

## Upgrade & Uninstall

- **Upgrade (Linux or Windows):** Re-run the install one-liner above. Existing `.env` / `pgbackup.env`, database, and backups are preserved.
- **Uninstall Linux (keeps config & backups):**
  ```sh
  curl -fsSL https://raw.githubusercontent.com/beyhano/pgpub/main/scripts/install-linux.sh | sudo sh -s -- --uninstall
  ```
- **Uninstall Linux (removes everything including config & backups):**
  ```sh
  curl -fsSL https://raw.githubusercontent.com/beyhano/pgpub/main/scripts/install-linux.sh | sudo sh -s -- --uninstall --purge
  ```
- **Uninstall Windows:**
  ```powershell
  & ([scriptblock]::Create((irm https://raw.githubusercontent.com/beyhano/pgpub/main/scripts/install-windows.ps1))) -Uninstall
  ```

## Prebuilt Binaries & Manual Install

All Linux binaries are **fully static `musl`** executables (zero runtime library dependencies; compatible with Alpine, Debian, Ubuntu, Fedora, Arch, Raspberry Pi OS, and minimal containers).

| Platform | Archive |
|----------|---------|
| Linux x86_64 (64-bit Intel/AMD) | `pgbackup-<tag>-linux-x86_64.tar.gz` |
| Linux ARM64 (Raspberry Pi 3/4/5, ARM VPS) | `pgbackup-<tag>-linux-aarch64.tar.gz` |
| Linux ARMv7 (32-bit ARM) | `pgbackup-<tag>-linux-armv7.tar.gz` |
| Linux i686 (32-bit x86) | `pgbackup-<tag>-linux-i686.tar.gz` |
| Windows x86_64 (64-bit standalone `.exe`) | `pgbackup-<tag>-windows-x86_64.zip` |
| Checksums | `SHA256SUMS.txt` |

Manual steps:
1. Download the archive and `SHA256SUMS.txt` from [GitHub Releases](https://github.com/beyhano/pgpub/releases).
2. Verify the checksum (`sha256sum -c SHA256SUMS.txt` on Linux, or `Get-FileHash <archive> -Algorithm SHA256` on Windows) and extract.
3. Copy `.env.example` to `.env`, set `ENCRYPTION_KEY` (`openssl rand -hex 32`), and run `./pgbackup` (or `pgbackup.exe`).
