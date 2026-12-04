#!/bin/bash
# Plain `set -e` (not -u/pipefail): stop on the first unhandled failure so a
# broken step can't leave a half-install. Steps that may legitimately fail are
# guarded with `|| true` / `|| log ...` below.
set -e

PLUGIN_ID="RemoteAccess"
REPO="fpp-RemoteAccess"

MEDIA_DIR="/home/fpp/media"
CFG_DIR="${MEDIA_DIR}/plugindata/${REPO}"
STATE_DIR="${MEDIA_DIR}/plugins/${REPO}/state"
LOG_DIR="${MEDIA_DIR}/logs"
PLUGIN_SELF_DIR="${MEDIA_DIR}/plugins/${REPO}"

SBIN_CTL="/usr/local/sbin/fpp-remoteaccess-ctl"
SUDOERS_FILE="/etc/sudoers.d/fpp-remoteaccess"

# Old names from when this plugin was "fpp-Tailscale"; clean them up so an
# in-place rename doesn't leave an orphaned root script + sudoers rule behind.
OLD_SBIN_CTL="/usr/local/sbin/fpp-tailscale-ctl"
OLD_SUDOERS_FILE="/etc/sudoers.d/fpp-tailscale"

log() { echo "[$PLUGIN_ID] $*"; }
ensure_dir() { [[ -d "$1" ]] || mkdir -p "$1"; }

# Accept KEY=VALUE args the plugin manager passes (FPPDIR, SRCDIR, PLUGINDIR, ...).
PLUGINDIR="${PLUGINDIR:-}"
for a in "$@"; do case "$a" in *=*) k="${a%%=*}"; v="${a#*=}"; [[ "$k" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] && export "$k=$v" ;; esac; done

log "Installing ${REPO}..."

ensure_dir "$CFG_DIR"
ensure_dir "$STATE_DIR"
ensure_dir "$LOG_DIR"

# Resolve this plugin's own directory.
if [[ -n "${PLUGINDIR}" && -d "${PLUGINDIR}/${REPO}" ]]; then
    SELF="${PLUGINDIR}/${REPO}"
else
    SELF="$PLUGIN_SELF_DIR"
fi

# Seed default config on first install (never overwrite an existing one).
CFG_FILE="${CFG_DIR}/remoteaccess.json"
# Migrate a config from the old plugin name if present and the new one isn't.
OLD_CFG_FILE="${MEDIA_DIR}/plugindata/fpp-Tailscale/tailscale.json"
if [[ ! -f "$CFG_FILE" && -f "$OLD_CFG_FILE" ]]; then
    cp -p "$OLD_CFG_FILE" "$CFG_FILE" 2>/dev/null && log "Migrated config from fpp-Tailscale"
fi
if [[ ! -f "$CFG_FILE" ]]; then
    DEF_HOST="$(hostname 2>/dev/null | tr 'A-Z' 'a-z' | tr -cd 'a-z0-9-' | sed 's/^-*//;s/-*$//' | cut -c1-63)"
    [[ -n "$DEF_HOST" ]] || DEF_HOST="fpp-player"
    cat > "$CFG_FILE" <<JSON
{
  "backend": "tailscale",
  "loginServer": "",
  "hostname": "${DEF_HOST}",
  "ui": { "onboardingSeen": false }
}
JSON
    chmod 600 "$CFG_FILE" 2>/dev/null || true
    log "Seeded default config at $CFG_FILE (hostname=${DEF_HOST})"
fi

chmod +x "$SELF"/scripts/*.sh 2>/dev/null || true

# Deploy the privileged control script to a ROOT-OWNED location. The web user
# can write the plugin dir, so we never let sudo run it from there - we copy it
# here (root:root 0755) and allowlist only this path in sudoers.
if [[ -f "${SELF}/scripts/ts_ctl.sh" ]]; then
    install -o root -g root -m 0755 "${SELF}/scripts/ts_ctl.sh" "$SBIN_CTL" 2>/dev/null \
        && log "Installed privileged control script at $SBIN_CTL" \
        || log "WARNING: could not install $SBIN_CTL (not root?) - plugin needs root install"
fi

# Scoped sudoers rule: the FPP web user (fpp) may run ONLY that one script as
# root. Validated with visudo before being put in place; a bad file is discarded
# so we never break sudo for the whole system.
TMP_SUDO="$(mktemp 2>/dev/null || true)"
if [[ -n "$TMP_SUDO" ]]; then
    cat > "$TMP_SUDO" <<SUDO
# fpp-RemoteAccess: allow the FPP web user to run ONLY the plugin's privileged
# control script (install/up/down/logout/status/repair). VPN client control
# requires root; every verb and argument is re-validated inside the script.
fpp ALL=(root) NOPASSWD: ${SBIN_CTL}
SUDO
    chmod 0440 "$TMP_SUDO" 2>/dev/null || true
    if visudo -cf "$TMP_SUDO" >/dev/null 2>&1; then
        install -o root -g root -m 0440 "$TMP_SUDO" "$SUDOERS_FILE" 2>/dev/null \
            && log "Installed scoped sudoers rule at $SUDOERS_FILE" \
            || log "WARNING: could not install $SUDOERS_FILE (not root?)"
    else
        log "WARNING: generated sudoers rule failed validation; not installed"
    fi
    rm -f "$TMP_SUDO"
fi

# Remove the old-named root script + sudoers rule if this is a rename-in-place
# from fpp-Tailscale (the new ones were just installed above).
if [[ -e "$OLD_SBIN_CTL" || -e "$OLD_SUDOERS_FILE" ]]; then
    rm -f "$OLD_SBIN_CTL" "$OLD_SUDOERS_FILE" 2>/dev/null \
        && log "Removed old fpp-Tailscale control script + sudoers rule" || true
fi

# The web UI (PHP) and the detached login run as fpp; hand data/state to fpp.
if id fpp >/dev/null 2>&1; then
    chown -R fpp:fpp "$CFG_DIR" "$STATE_DIR" 2>/dev/null || true
fi

log "${REPO} installed. Open the 'Remote Access' page under the Status menu to connect this player."
