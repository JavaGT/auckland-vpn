#!/usr/bin/env bash
#
# auckland-vpn installer — macOS + Homebrew
# One-liner:
#   /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/JavaGT/auckland-vpn/main/install.sh)"
#
# Or from a clone:
#   ./install.sh [vpn-username]
#
set -euo pipefail

REPO="JavaGT/auckland-vpn"
RAW_BASE="https://raw.githubusercontent.com/$REPO/main"

DOWNLOAD_TMP=""
CONFIG_TMP=""
cleanup_temps() {
  if [ -n "$DOWNLOAD_TMP" ]; then rm -f "$DOWNLOAD_TMP"; fi
  if [ -n "$CONFIG_TMP" ]; then rm -f "$CONFIG_TMP"; fi
}
trap cleanup_temps EXIT

# Optional username argument: fail fast before installing anything.
VPN_USER_ARG="${1:-}"
if [ -n "$VPN_USER_ARG" ]; then
  if ! [[ "$VPN_USER_ARG" =~ ^[A-Za-z0-9@._-]+$ ]]; then
    echo "Error: invalid username '$VPN_USER_ARG' — use only letters, digits, and @ . _ -" >&2
    exit 1
  fi
fi

# 1. Homebrew (if missing)
if ! command -v brew >/dev/null 2>&1; then
  echo "Homebrew not found — installing Homebrew..."
  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
fi

# Ensure brew is on PATH for this run (Apple Silicon vs Intel)
for BREW in /opt/homebrew/bin/brew /usr/local/bin/brew; do
  if [ -x "$BREW" ] && ! command -v brew >/dev/null 2>&1; then
    eval "$("$BREW" shellenv)"
    break
  fi
done
command -v brew >/dev/null 2>&1 || { echo "Error: brew still not on PATH" >&2; exit 1; }

# 2. openconnect + vpnc-script (fixes DNS)
if ! command -v openconnect >/dev/null 2>&1; then
  echo "Installing openconnect..."
  brew install openconnect
else
  echo "openconnect already installed ($(openconnect --version 2>/dev/null | head -1))."
fi

# 3. Install auckland-vpn binary
BIN_DIR="$(brew --prefix)/bin"
mkdir -p "$BIN_DIR"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"

if [ -f "$SCRIPT_DIR/auckland-vpn" ]; then
  echo "Installing auckland-vpn from local checkout..."
  cp "$SCRIPT_DIR/auckland-vpn" "$BIN_DIR/auckland-vpn"
else
  echo "Downloading auckland-vpn from github.com/$REPO..."
  DOWNLOAD_TMP="$(mktemp "$BIN_DIR/.auckland-vpn.XXXXXX")"
  curl -fsSL "$RAW_BASE/auckland-vpn" -o "$DOWNLOAD_TMP"
  if ! bash -n "$DOWNLOAD_TMP"; then
    echo "Error: downloaded auckland-vpn failed bash -n syntax check; not installing." >&2
    exit 1
  fi
  chmod 755 "$DOWNLOAD_TMP"
  mv -f "$DOWNLOAD_TMP" "$BIN_DIR/auckland-vpn"
  DOWNLOAD_TMP=""
fi
chmod 755 "$BIN_DIR/auckland-vpn"
echo "Installed to $BIN_DIR/auckland-vpn"

# 4. Optional: save VPN username (./install.sh myusername)
# The config file may hold other lines — replace only the VPN_USER= line
# (or append one), atomically via a temp file in the same directory.
if [ -n "$VPN_USER_ARG" ]; then
  umask 077
  CONFIG_DIR="$HOME/.config/auckland-vpn"
  CONFIG_FILE="$CONFIG_DIR/config"
  mkdir -p "$CONFIG_DIR"
  chmod 700 "$CONFIG_DIR"
  CONFIG_TMP="$(mktemp "$CONFIG_DIR/.config.XXXXXX")"
  if [ -f "$CONFIG_FILE" ]; then
    grep -v '^[[:space:]]*VPN_USER=' "$CONFIG_FILE" > "$CONFIG_TMP" || true
  else
    : > "$CONFIG_TMP"
  fi
  printf 'VPN_USER=%s\n' "$VPN_USER_ARG" >> "$CONFIG_TMP"
  chmod 600 "$CONFIG_TMP"
  mv -f "$CONFIG_TMP" "$CONFIG_FILE"
  CONFIG_TMP=""
  chmod 600 "$CONFIG_FILE"
  echo "Saved VPN_USER=$VPN_USER_ARG to ~/.config/auckland-vpn/config"
fi

echo ""
echo "Next:"
echo "  export VPN_USER=your_uoa_username  # skip if you passed it as arg"
echo "  auckland-vpn setup   # one-time: TOTP secret + password -> Keychain"
echo "  auckland-vpn start   # connect"
