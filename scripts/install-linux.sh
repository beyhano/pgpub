#!/bin/sh
# pgbackup Linux installer (fully static musl binaries from beyhano/pgpub).
# Supports systemd (Debian/Ubuntu/Fedora/Arch/Raspberry Pi OS) and OpenRC (Alpine Linux).
#
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/beyhano/pgpub/main/scripts/install-linux.sh | sudo sh
#   ... | sudo sh -s -- --version v0.1.13
#   ... | sudo sh -s -- --uninstall [--purge]
#
# Requires: curl, tar, sha256sum (coreutils).
set -eu

REPO="beyhano/pgpub"
INSTALL_DIR="/opt/pgbackup"
DATA_DIR="/var/lib/pgbackup"
CONF_DIR="/etc/pgbackup"
CONF="$CONF_DIR/pgbackup.env"
SERVICE="/etc/systemd/system/pgbackup.service"
OPENRC_FILE="/etc/init.d/pgbackup"
OPENRC_LOG="/var/log/pgbackup.log"
VERSION=""
ACTION="install"
PURGE=0
INSTALL_DB_TOOLS=1

usage() {
  cat <<'EOF'
pgbackup installer
  --version <vX.Y.Z>   install a specific release (default: latest)
  --no-db-tools        skip automatic installation of PostgreSQL/MySQL client tools
  --uninstall          remove the program (keeps data/config)
  --purge              with --uninstall, also remove data and config
  -h, --help           show this help
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --version) VERSION="${2:-}"; shift 2 ;;
    --no-db-tools) INSTALL_DB_TOOLS=0; shift ;;
    --uninstall) ACTION="uninstall"; shift ;;
    --purge) PURGE=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unknown argument: $1" >&2; usage; exit 1 ;;
  esac
done

if [ "$(id -u)" -ne 0 ]; then
  echo "Please run as root (sudo)." >&2
  exit 1
fi

has_systemd() {
  command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]
}

has_openrc() {
  command -v rc-service >/dev/null 2>&1 && command -v rc-update >/dev/null 2>&1
}

detect_arch() {
  m="$(uname -m)"
  case "$m" in
    x86_64|amd64) echo "linux-x86_64" ;;
    aarch64|arm64) echo "linux-aarch64" ;;
    armv7l|armv7*) echo "linux-armv7" ;;
    i386|i486|i586|i686|x86) echo "linux-i686" ;;
    *) echo "unsupported architecture: $m" >&2; exit 1 ;;
  esac
}

stop_service() {
  if has_systemd; then
    systemctl stop pgbackup 2>/dev/null || true
    systemctl disable pgbackup 2>/dev/null || true
  fi
  if has_openrc && [ -x "$OPENRC_FILE" ]; then
    rc-service pgbackup stop 2>/dev/null || true
    rc-update del pgbackup default 2>/dev/null || true
  fi
}

uninstall() {
  stop_service
  rm -f "$SERVICE" "$OPENRC_FILE" 2>/dev/null || true
  if has_systemd; then systemctl daemon-reload 2>/dev/null || true; fi
  rm -f /usr/local/bin/pgbackup 2>/dev/null || true
  rm -rf "$INSTALL_DIR"
  if [ "$PURGE" = "1" ]; then
    rm -rf "$DATA_DIR" "$CONF_DIR" "$OPENRC_LOG"
    echo "pgbackup uninstalled and purged (removed data/config)."
  else
    echo "pgbackup uninstalled (data/config kept). Use --uninstall --purge to remove them."
  fi
}

gen_key() {
  if command -v openssl >/dev/null 2>&1; then openssl rand -hex 32
  else od -An -tx1 -N32 /dev/urandom | tr -d ' \n'; fi
}

# Read the last active (uncommented) assignment for a key from "$CONF".
conf_get_value() {
  awk -v key="$1" '
    /^[[:space:]]*#/ { next }
    {
      line = $0
      sub(/^[[:space:]]*/, "", line)
      sub(/^export[[:space:]]+/, "", line)
      if (index(line, key "=") == 1) {
        val = substr(line, length(key) + 2)
        sub(/[[:space:]]+#.*$/, "", val)
        sub(/^[[:space:]]+/, "", val)
        sub(/[[:space:]]+$/, "", val)
        if (length(val) >= 2) {
          first = substr(val, 1, 1)
          last = substr(val, length(val), 1)
          if ((first == "\"" && last == "\"") || (first == "'"'"'" && last == "'"'"'")) {
            val = substr(val, 2, length(val) - 2)
          }
        }
        found = val
      }
    }
    END { print found }
  ' "$CONF"
}

check_existing_config() {
  _primary_db="${DATA_DIR}/pgbackup.db"
  _nested_db="${DATA_DIR}/data/pgbackup.db"
  _cfg_database_url="$(conf_get_value DATABASE_URL)"
  _cfg_db_path="$(conf_get_value DB_PATH)"
  _cfg_allow_new="$(conf_get_value PGBACKUP_ALLOW_NEW_DB | tr '[:upper:]' '[:lower:]')"

  if [ -f "$_primary_db" ] && [ -f "$_nested_db" ]; then
    _primary_size="$(wc -c < "$_primary_db" | tr -d '[:space:]')"
    _nested_size="$(wc -c < "$_nested_db" | tr -d '[:space:]')"
    echo "WARNING: Duplicate SQLite database files detected on disk:" >&2
    echo "  - ${_primary_db} (${_primary_size} bytes)" >&2
    echo "  - ${_nested_db} (${_nested_size} bytes)" >&2
    echo "  Verify DATABASE_URL in ${CONF} points to the intended database." >&2
  fi

  if [ -z "$_cfg_database_url" ]; then
    if [ -s "$_primary_db" ] && [ ! -e "$_nested_db" ] && [ "$_cfg_db_path" != "$_primary_db" ]; then
      _primary_size="$(wc -c < "$_primary_db" | tr -d '[:space:]')"
      echo "ERROR: Existing SQLite database found at ${_primary_db} (${_primary_size} bytes)," >&2
      echo "  but ${CONF} does not set DATABASE_URL (DB_PATH='${_cfg_db_path}')." >&2
      echo "  Starting pgbackup without DATABASE_URL would look at ${_nested_db} instead." >&2
      echo "  Update ${CONF} to set:" >&2
      echo "    DATABASE_URL=sqlite://${_primary_db}" >&2
      echo "  and remove legacy DB_PATH, then re-run the installer or restart the service." >&2
      case "$_cfg_allow_new" in
        1|true|yes) ;;
        *) exit 1 ;;
      esac
    else
      echo "WARNING: ${CONF} does not set DATABASE_URL (DB_PATH='${_cfg_db_path}')." >&2
      echo "  Prefer an explicit absolute DATABASE_URL=sqlite://${_primary_db} instead of legacy DB_PATH." >&2
    fi
  fi
}

install_db_clients() {
  if [ "$INSTALL_DB_TOOLS" != "1" ]; then
    echo "Skipping automatic DB client tools installation (--no-db-tools)."
    return 0
  fi

  have_pg=0
  if command -v pg_dump >/dev/null 2>&1 && command -v pg_restore >/dev/null 2>&1; then
    have_pg=1
  fi

  have_mysql=0
  if command -v mysqldump >/dev/null 2>&1 || command -v mariadb-dump >/dev/null 2>&1; then
    have_mysql=1
  fi

  # On Alpine Linux, MySQL 8 caching_sha2_password auth requires mariadb-connector-c
  # even when mariadb-client is already installed.
  need_alpine_plugin=0
  if command -v apk >/dev/null 2>&1 && [ ! -f /usr/lib/mariadb/plugin/caching_sha2_password.so ]; then
    need_alpine_plugin=1
  fi

  if [ "$have_pg" = "1" ] && [ "$have_mysql" = "1" ] && [ "$need_alpine_plugin" = "0" ]; then
    echo "PostgreSQL and MySQL/MariaDB client tools already installed."
    return 0
  fi

  echo "Installing PostgreSQL and MySQL/MariaDB client tools ..."
  if command -v apk >/dev/null 2>&1; then
    apk add --no-cache postgresql-client mariadb-client mariadb-connector-c \
      || echo "Warning: could not auto-install some DB client packages via apk." >&2
  elif command -v apt-get >/dev/null 2>&1; then
    DEBIAN_FRONTEND=noninteractive apt-get update -qq \
      && (DEBIAN_FRONTEND=noninteractive apt-get install -y -qq postgresql-client default-mysql-client \
          || DEBIAN_FRONTEND=noninteractive apt-get install -y -qq postgresql-client mariadb-client) \
      || echo "Warning: could not auto-install some DB client packages via apt-get." >&2
  elif command -v dnf >/dev/null 2>&1; then
    dnf install -y -q postgresql mariadb \
      || echo "Warning: could not auto-install some DB client packages via dnf." >&2
  elif command -v yum >/dev/null 2>&1; then
    yum install -y -q postgresql mariadb \
      || echo "Warning: could not auto-install some DB client packages via yum." >&2
  elif command -v pacman >/dev/null 2>&1; then
    pacman -Sy --noconfirm --needed postgresql-libs mariadb-clients \
      || echo "Warning: could not auto-install some DB client packages via pacman." >&2
  elif command -v zypper >/dev/null 2>&1; then
    zypper --non-interactive install -y postgresql mariadb-client \
      || echo "Warning: could not auto-install some DB client packages via zypper." >&2
  else
    echo "Warning: unknown package manager; install pg_dump/pg_restore and mysqldump/mariadb-dump manually." >&2
  fi
}

if [ "$ACTION" = "uninstall" ]; then
  uninstall
  exit 0
fi

ARCH="$(detect_arch)"
if [ -z "$VERSION" ]; then
  VERSION="$(curl -fsSL "https://api.github.com/repos/$REPO/releases/latest" \
    | sed -n 's/.*"tag_name":[[:space:]]*"\([^"]*\)".*/\1/p' | head -n1)"
fi
[ -n "$VERSION" ] || { echo "could not resolve latest version; pass --version" >&2; exit 1; }

ASSET="pgbackup-${VERSION}-${ARCH}.tar.gz"
BASE="https://github.com/${REPO}/releases/download/${VERSION}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "Downloading $ASSET ..."
curl -fsSL "$BASE/$ASSET" -o "$TMP/asset.tgz"
curl -fsSL "$BASE/SHA256SUMS.txt" -o "$TMP/SHA256SUMS.txt"

echo "Verifying SHA-256 ..."
EXPECTED="$(awk -v a="$ASSET" '$2==a {print $1}' "$TMP/SHA256SUMS.txt")"
[ -n "$EXPECTED" ] || { echo "checksum for $ASSET not found" >&2; exit 1; }
ACTUAL="$(sha256sum "$TMP/asset.tgz" | awk '{print $1}')"
[ "$EXPECTED" = "$ACTUAL" ] || { echo "checksum mismatch" >&2; exit 1; }

tar -xzf "$TMP/asset.tgz" -C "$TMP"
SRC="$(find "$TMP" -maxdepth 2 -type f -name pgbackup | head -n1)"
[ -n "$SRC" ] || { echo "binary not found in archive" >&2; exit 1; }

if has_systemd && systemctl is-active --quiet pgbackup 2>/dev/null; then
  systemctl stop pgbackup
elif has_openrc && [ -x "$OPENRC_FILE" ] && rc-service pgbackup status >/dev/null 2>&1; then
  rc-service pgbackup stop
fi

mkdir -p "$INSTALL_DIR" "$DATA_DIR" "$DATA_DIR/backups" "$CONF_DIR"
install -m 0755 "$SRC" "$INSTALL_DIR/pgbackup"
ln -sf "$INSTALL_DIR/pgbackup" /usr/local/bin/pgbackup

install_db_clients

if [ ! -f "$CONF" ]; then
  KEY="$(gen_key)"
  cat > "$CONF" <<EOF
ENCRYPTION_KEY=${KEY}
SERVER_PORT=8086
# Always keep an absolute DATABASE_URL=sqlite:///... (do not use legacy relative DB_PATH).
DATABASE_URL=sqlite://${DATA_DIR}/pgbackup.db
BACKUP_DIR=${DATA_DIR}/backups
MAX_CONCURRENT_BACKUPS=6
MAX_CONCURRENT_BACKUPS_PER_SERVER=2
EOF
  chmod 600 "$CONF"
  echo "Created config at $CONF (edit SERVER_PORT etc. as needed)."
else
  check_existing_config
fi

if has_systemd; then
  cat > "$SERVICE" <<EOF
[Unit]
Description=pgbackup (PostgreSQL/MySQL backup manager)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=${DATA_DIR}
EnvironmentFile=${CONF}
ExecStart=${INSTALL_DIR}/pgbackup
Restart=on-failure
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  systemctl enable pgbackup >/dev/null 2>&1 || true
  systemctl restart pgbackup
  echo "Installed and started the pgbackup service (systemd)."
  echo "  status: systemctl status pgbackup"
  echo "  logs:   journalctl -u pgbackup -f"
elif has_openrc; then
  touch "$OPENRC_LOG"
  chmod 0640 "$OPENRC_LOG"
  cat > "$OPENRC_FILE" <<EOF
#!/sbin/openrc-run

name="pgbackup"
description="pgbackup (PostgreSQL/MySQL backup manager)"
supervisor="supervise-daemon"
command="${INSTALL_DIR}/pgbackup"
directory="${DATA_DIR}"
respawn_delay=3
respawn_max=0
output_log="${OPENRC_LOG}"
error_log="${OPENRC_LOG}"

if [ -f "${CONF}" ]; then
  set -a
  . "${CONF}"
  set +a
fi

depend() {
  need net
  after firewall
}
EOF
  chmod 0755 "$OPENRC_FILE"
  rc-update add pgbackup default >/dev/null 2>&1 || true
  rc-service pgbackup restart
  sleep 1
  if rc-service pgbackup status >/dev/null 2>&1; then
    echo "Installed and started the pgbackup service (OpenRC)."
    echo "  status: rc-service pgbackup status"
    echo "  logs:   tail -f ${OPENRC_LOG}"
  else
    echo "pgbackup OpenRC service failed to start. Check logs: tail -n 50 ${OPENRC_LOG}" >&2
    exit 1
  fi
else
  echo "Installed to $INSTALL_DIR/pgbackup (no systemd/OpenRC detected; run manually):"
  echo "  set -a; . $CONF; set +a; $INSTALL_DIR/pgbackup"
fi

echo "Open the UI at http://<server-ip>:8086 (auth is always on)."
