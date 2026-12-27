#!/bin/bash
# fpp-RemoteAccess boot self-heal.
#
# FPP runs each plugin's scripts/preStart.sh on every fppd start, AS ROOT and
# SYNCHRONOUSLY. An FPPOS "Upgrade OS" re-images the OS partition, wiping the VPN
# client, this plugin's root helper + sudoers rule, and the client daemon - but
# the media partition (this plugin + its persisted node identity) survives, and
# FPP does NOT re-run plugin installs afterward. So we heal ourselves here:
#   1. re-lay the privileged helper + sudoers if an OS upgrade removed them;
#   2. if a backend was activated, bring the client back (reinstall if needed)
#      on the persisted identity - no re-authorization.
#
# The synchronous part is kept tiny (a few stat/systemctl checks); any heavy work
# (apt reinstall) is pushed to a detached background process so fppd startup is
# never blocked. This script always exits 0.
set -uo pipefail

REPO="fpp-RemoteAccess"
MEDIA_DIR="/home/fpp/media"
SELF="${MEDIA_DIR}/plugins/${REPO}"
CFG="${MEDIA_DIR}/plugindata/${REPO}/remoteaccess.json"
STATE_DIR="${SELF}/state"
HELPER="/usr/local/sbin/fpp-remoteaccess-ctl"
SUDOERS="/etc/sudoers.d/fpp-remoteaccess"
CTL="${SELF}/scripts/ts_ctl.sh"
LOG="${MEDIA_DIR}/logs/plugin-${REPO}.log"

log() { mkdir -p "${MEDIA_DIR}/logs" 2>/dev/null || true; echo "[$(date '+%F %T')] [fpp-RemoteAccess preStart] $*" >> "$LOG" 2>/dev/null || true; }

# Only root can heal; if fppd ever runs unprivileged, just leave quietly.
[[ "$(id -u)" -eq 0 ]] || exit 0
# Nothing to do unless the plugin was actually set up.
[[ -f "$CFG" ]] || exit 0

# Re-lay the privileged helper + sudoers for the web UI if an OS upgrade wiped
# them (jq is gone too post-reflash, so fpp_install.sh redeploys everything).
if [[ ! -x "$HELPER" || ! -f "$SUDOERS" ]]; then
    log "helper/sudoers missing (post-OS-upgrade?); redeploying install detached (does not block fppd startup)"
    setsid bash -c "bash '${SELF}/fpp_install.sh' >>'$LOG' 2>&1" </dev/null >/dev/null 2>&1 &
fi

# Only self-heal the VPN if the user activated a backend (client install/connect).
[[ -f "${STATE_DIR}/activated" ]] || exit 0

# Read the active backend without jq (jq may be wiped until self-heal reinstalls it).
backend="$(sed -n 's/.*"backend"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$CFG" 2>/dev/null | head -n1)"
[[ -n "$backend" ]] || backend="tailscale"
networkid="$(sed -n 's/.*"networkId"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$CFG" 2>/dev/null | head -n1)"

# bin/daemon to health-check, and how to tell the state is already on media.
persisted=no
case "$backend" in
    tailscale|headscale)
        bin="tailscale"; daemon="tailscaled"
        [[ -f /etc/systemd/system/tailscaled.service.d/10-fpp-remoteaccess.conf ]] && persisted=yes ;;
    zerotier)
        bin="zerotier-cli"; daemon="zerotier-one"
        [[ -L /var/lib/zerotier-one ]] && persisted=yes ;;
    netbird)
        bin="netbird"; daemon="netbird"
        [[ -L /var/lib/netbird ]] && persisted=yes ;;
    *)  exit 0 ;;
esac

launch_selfheal() {
    setsid bash -c "'$CTL' selfheal --backend='$backend' ${networkid:+--networkid='$networkid'} >>'$LOG' 2>&1" </dev/null >/dev/null 2>&1 &
}

# Fast path: client present and daemon active = nothing broken.
if command -v "$bin" >/dev/null 2>&1 && systemctl is-active --quiet "$daemon" 2>/dev/null; then
    # One-time: if a pre-0.6 install never relocated its state onto media, do it
    # now (brief daemon blip in the background) so the NEXT OS upgrade is seamless.
    if [[ "$persisted" != "yes" ]]; then
        log "relocating $backend state onto media partition (one-time)"
        launch_selfheal
    fi
    exit 0
fi

# Client or daemon not ready (likely a fresh OS after upgrade): heal in background.
log "self-heal needed for $backend (client/daemon not ready); launching in background"
launch_selfheal
exit 0
