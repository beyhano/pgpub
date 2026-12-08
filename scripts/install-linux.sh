#!/bin/sh
# pgbackup Linux installer (fully static musl binaries from beyhano/pgpub).
#
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/beyhano/pgpub/main/scripts/install-linux.sh | sudo sh
#   ... | sudo sh -s -- --version v0.1.0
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
VERSION=""
ACTION="install"

usage() {
  cat <<'EOF'
pgbackup installer
  --version <vX.Y.Z>   install a specific release (default: latest)
  --uninstall          remove the program (keeps data/config)
  --purge              with --uninstall, also remove data and config
  -h, --help           show this help
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --version) VERSION="${2:-}"; shift 2 ;;
    --uninstall) ACTION="uninstall"; shift ;;
    --purge) ACTION="purge"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unknown argument: $1" >&2; usage; exit 1 ;;
  esac
done
if [ "$ACTION" = "purge" ]; then ACTION="uninstall"; PURGE=1; fi

if [ "$(id -u)" -ne 0 ]; then
  echo "Please run as root (sudo)." >&2
  exit 1
fi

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
  if command -v systemctl >/dev/null 2>&1; then
    systemctl stop pgbackup 2>/dev/null || true
    systemctl disable pgbackup 2>/dev/null || true
  fi
}

uninstall() {
  stop_service
  rm -f "$SERVICE" 2>/dev/null || true
  if command -v systemctl >/dev/null 2>&1; then systemctl daemon-reload 2>/dev/null || true; fi
  rm -f /usr/local/bin/pgbackup 2>/dev/null || true
  rm -rf "$INSTALL_DIR"
  if [ "$ACTION" = "uninstall" ] && [ "${PURGE:-0}" = "1" ]; then
    rm -rf "$DATA_DIR" "$CONF_DIR"
  fi
  echo "pgbackup uninstalled (data/config kept). Use --purge to remove them."
}

gen_key() {
  if command -v openssl >/dev/null 2>&1; then openssl rand -hex 32
  else od -An -tx1 -N32 /dev/urandom | tr -d ' \n'; fi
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

mkdir -p "$INSTALL_DIR" "$DATA_DIR" "$CONF_DIR"
install -m 0755 "$SRC" "$INSTALL_DIR/pgbackup"
ln -sf "$INSTALL_DIR/pgbackup" /usr/local/bin/pgbackup

if [ ! -f "$CONF" ]; then
  KEY="$(gen_key)"
  cat > "$CONF" <<EOF
ENCRYPTION_KEY=${KEY}
SERVER_PORT=8086
DATABASE_URL=sqlite://${DATA_DIR}/pgbackup.db
BACKUP_DIR=${DATA_DIR}/backups
MAX_CONCURRENT_BACKUPS=3
EOF
  chmod 600 "$CONF"
  echo "Created config at $CONF (edit SERVER_PORT etc. as needed)."
fi

if command -v systemctl >/dev/null 2>&1; then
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
  echo "Installed and started the pgbackup service."
  echo "  status: systemctl status pgbackup"
  echo "  logs:   journalctl -u pgbackup -f"
else
  echo "Installed to $INSTALL_DIR/pgbackup (no systemd; run manually):"
  echo "  set -a; . $CONF; set +a; $INSTALL_DIR/pgbackup"
fi

echo "Open the UI at http://<server-ip>:8086 (auth is always on)."
