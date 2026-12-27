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

# All healing - reinstalling the wiped client AND re-laying the root helper +
# sudoers - is done by a DETACHED `ts_ctl selfheal`, never inline, so nothing
# heavy runs synchronously at fppd startup. preStart only decides whether to
# launch it; it never runs the installer itself.
need_heal=no
[[ ! -x "$HELPER" || ! -f "$SUDOERS" ]] && need_heal=yes   # OS upgrade wiped the root helper

activated=no
[[ -f "${STATE_DIR}/activated" ]] && activated=yes

# Nothing configured and the helper is intact -> nothing to do.
[[ "$need_heal" == "no" && "$activated" == "no" ]] && exit 0

# Active backend, read without jq (jq may be wiped until self-heal reinstalls it).
backend="$(sed -n 's/.*"backend"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$CFG" 2>/dev/null | head -n1)"
[[ -n "$backend" ]] || backend="tailscale"
networkid="$(sed -n 's/.*"networkId"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$CFG" 2>/dev/null | head -n1)"

# If a backend was activated, also heal when the client/daemon isn't up or the
# node state hasn't been relocated onto the media partition yet.
if [[ "$activated" == "yes" ]]; then
    case "$backend" in
        tailscale|headscale) bin="tailscale";   daemon="tailscaled"
            [[ -f /etc/systemd/system/tailscaled.service.d/10-fpp-remoteaccess.conf ]] || need_heal=yes ;;
        zerotier)            bin="zerotier-cli"; daemon="zerotier-one"
            [[ -L /var/lib/zerotier-one ]] || need_heal=yes ;;
        netbird)             bin="netbird";      daemon="netbird"
            [[ -L /var/lib/netbird ]] || need_heal=yes ;;
        *)                   bin="tailscale";    daemon="tailscaled" ;;
    esac
    if ! command -v "$bin" >/dev/null 2>&1 || ! systemctl is-active --quiet "$daemon" 2>/dev/null; then
        need_heal=yes
    fi
fi

[[ "$need_heal" == "no" ]] && exit 0

log "launching detached self-heal (backend=$backend)"
setsid bash -c "'$CTL' selfheal --backend='$backend' ${networkid:+--networkid='$networkid'} >>'$LOG' 2>&1" </dev/null >/dev/null 2>&1 &
exit 0
