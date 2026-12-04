#!/bin/bash
set -uo pipefail

PLUGIN_ID="Tailscale"
REPO="fpp-Tailscale"
MEDIA_DIR="/home/fpp/media"
STATE_DIR="${MEDIA_DIR}/plugins/${REPO}/state"
SBIN_CTL="/usr/local/sbin/fpp-tailscale-ctl"
SUDOERS_FILE="/etc/sudoers.d/fpp-tailscale"

log() { echo "[$PLUGIN_ID] $*"; }

# Stop any detached interactive login we started.
if [[ -f "${STATE_DIR}/up.pid" ]]; then
    PID="$(cat "${STATE_DIR}/up.pid" 2>/dev/null)"
    [[ -n "$PID" ]] && { kill -TERM "-${PID}" 2>/dev/null || kill "$PID" 2>/dev/null; } || true
    rm -f "${STATE_DIR}/up.pid"
fi

# Remove the privileged entrypoint and the scoped sudoers rule.
rm -f "$SBIN_CTL" 2>/dev/null || true
rm -f "$SUDOERS_FILE" 2>/dev/null || true

# Intentionally DO NOT remove the Tailscale package or log the node out: the
# operator stays in control of this node from their Tailscale admin console, and
# tailscaled keeps the player reachable until they choose otherwise. Settings in
# plugindata/fpp-Tailscale/ are left intact so reinstalling keeps them.
log "${REPO} uninstalled. The Tailscale client was left installed and the node still belongs to your tailnet - remove it from the Tailscale admin console if you want it gone. Your settings in plugindata/${REPO}/ were left intact."
