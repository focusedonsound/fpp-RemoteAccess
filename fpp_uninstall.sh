#!/bin/bash
set -uo pipefail

PLUGIN_ID="RemoteAccess"
REPO="fpp-RemoteAccess"
MEDIA_DIR="/home/fpp/media"
STATE_DIR="${MEDIA_DIR}/plugins/${REPO}/state"
SBIN_CTL="/usr/local/sbin/fpp-remoteaccess-ctl"
SUDOERS_FILE="/etc/sudoers.d/fpp-remoteaccess"
# Old names (pre-rename) cleaned up too, in case an upgrade left them.
OLD_SBIN_CTL="/usr/local/sbin/fpp-tailscale-ctl"
OLD_SUDOERS_FILE="/etc/sudoers.d/fpp-tailscale"

log() { echo "[$PLUGIN_ID] $*"; }

# Restore any VPN state we relocated onto the media partition back to the system
# locations BEFORE FPP removes the plugin directory, so the client keeps working
# (node identity intact) after the plugin is gone. Runs as root (uninstall does).
CTL="${MEDIA_DIR}/plugins/${REPO}/scripts/ts_ctl.sh"
if [[ -f "$CTL" ]]; then
    bash "$CTL" depersist >/dev/null 2>&1 || true
fi

# Stop any detached interactive login we started.
if [[ -f "${STATE_DIR}/up.pid" ]]; then
    PID="$(cat "${STATE_DIR}/up.pid" 2>/dev/null)"
    [[ -n "$PID" ]] && { kill -TERM "-${PID}" 2>/dev/null || kill "$PID" 2>/dev/null; } || true
    rm -f "${STATE_DIR}/up.pid"
fi

# Remove the privileged entrypoint and the scoped sudoers rule (new + old names).
rm -f "$SBIN_CTL" "$OLD_SBIN_CTL" 2>/dev/null || true
rm -f "$SUDOERS_FILE" "$OLD_SUDOERS_FILE" 2>/dev/null || true

# Intentionally DO NOT remove the VPN client or log the node out: the operator
# stays in control of this node from their Tailscale/Headscale admin console, and
# tailscaled keeps the player reachable until they choose otherwise. Settings in
# plugindata/${REPO}/ are left intact so reinstalling keeps them.
log "${REPO} uninstalled. The VPN client was left installed and the node still belongs to your network - remove it from your Tailscale/Headscale admin console if you want it gone. Your settings in plugindata/${REPO}/ were left intact."
