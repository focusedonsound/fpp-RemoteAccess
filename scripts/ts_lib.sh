#!/bin/bash
# Shared helpers for fpp-RemoteAccess. Source this; don't execute it.
# shellcheck shell=bash
#
# Deliberately small and dependency-light so it works on every FPP target
# (Pi, BBB, PocketBeagle / PocketBeagle 2 / Industrial, Armbian, Debian).
#
# Both backends (Tailscale, Headscale) use the SAME tailscale/tailscaled client;
# Headscale differs only by pointing `tailscale up` at a self-hosted login server.

TS_MEDIA_DIR="${MEDIADIR:-/home/fpp/media}"
TS_REPO="fpp-RemoteAccess"
TS_CFG_DIR="${TS_MEDIA_DIR}/plugindata/${TS_REPO}"
TS_CFG_FILE="${TS_CFG_DIR}/remoteaccess.json"
TS_SELF_DIR="${TS_MEDIA_DIR}/plugins/${TS_REPO}"
TS_STATE_DIR="${TS_SELF_DIR}/state"
TS_LOG_FILE="${TS_MEDIA_DIR}/logs/plugin-${TS_REPO}.log"

# Detached interactive `tailscale up` bookkeeping.
TS_UP_OUT="${TS_STATE_DIR}/up.out"     # combined output; we scrape the login URL from here
TS_UP_PID="${TS_STATE_DIR}/up.pid"     # pid of the detached `tailscale up`

ts_ts()  { date '+%Y-%m-%d %H:%M:%S'; }
ts_log() { mkdir -p "${TS_MEDIA_DIR}/logs" 2>/dev/null || true; echo "[$(ts_ts)] [${TS_REPO}] $*" >> "$TS_LOG_FILE" 2>/dev/null || true; }

ts_ensure_dirs() { mkdir -p "$TS_CFG_DIR" "$TS_STATE_DIR" "${TS_MEDIA_DIR}/logs" 2>/dev/null || true; }

# Hand plugin data/state back to the fpp user (installer + sudo path run as root).
ts_chown_fpp() {
    if id fpp >/dev/null 2>&1; then
        chown -R fpp:fpp "$TS_CFG_DIR" "$TS_STATE_DIR" 2>/dev/null || true
        chown fpp:fpp "$TS_LOG_FILE" 2>/dev/null || true
    fi
}

# --- Read-only platform detection (no root needed) --------------------------

# Debian package architecture (armhf | arm64 | amd64 | ...). This - NOT the
# board model - is what selects the Tailscale package; apt picks the right
# binary from the repo for whatever this returns.
ts_arch() { dpkg --print-architecture 2>/dev/null || uname -m; }

# Distro id + codename from /etc/os-release (raspbian | debian | ubuntu, and
# bullseye | bookworm | jammy ...). These choose the Tailscale apt repo URL.
ts_os_id() { ( . /etc/os-release 2>/dev/null; printf '%s' "${ID:-}" ); }
ts_os_codename() {
    ( . /etc/os-release 2>/dev/null
      printf '%s' "${VERSION_CODENAME:-${UBUNTU_CODENAME:-}}" )
}

# Friendly hardware label for the UI only (never used to pick a package).
# device-tree model names PocketBeagle / BBB / Pi cleanly; fall back to arch.
ts_platform_label() {
    local m=""
    if [[ -r /proc/device-tree/model ]]; then
        m="$(tr -d '\000' < /proc/device-tree/model 2>/dev/null)"
    fi
    [[ -z "$m" && -r /etc/fpp/platform ]] && m="$(cat /etc/fpp/platform 2>/dev/null)"
    [[ -z "$m" ]] && m="$(uname -m 2>/dev/null)"
    printf '%s' "$m"
}

# Which Tailscale repo distro to use. Tailscale publishes raspbian + debian +
# ubuntu repos; map anything Debian-ish that isn't raspbian/ubuntu to debian.
ts_repo_distro() {
    local id; id="$(ts_os_id)"
    case "$id" in
        raspbian) echo raspbian ;;
        ubuntu)   echo ubuntu ;;
        debian|"") echo debian ;;
        *)        echo debian ;;
    esac
}

ts_installed() { command -v tailscale >/dev/null 2>&1; }
ts_version()   { ts_installed && tailscale version 2>/dev/null | head -n1 || true; }

# Is this arch/distro/codename combination something we can set a repo up for?
ts_supported() {
    local codename; codename="$(ts_os_codename)"
    [[ -n "$codename" ]] || return 1
    case "$(ts_arch)" in
        armhf|arm64|amd64|386|arm) return 0 ;;
        *) return 1 ;;
    esac
}

# Emit the detection summary as one JSON object (used by the UI pre-install).
ts_detect_json() {
    local installed=false running=false supported=false
    ts_installed && installed=true
    systemctl is-active --quiet tailscaled 2>/dev/null && running=true
    ts_supported && supported=true
    # jq builds valid JSON and escapes the label safely.
    jq -cn \
        --arg arch "$(ts_arch)" \
        --arg osid "$(ts_os_id)" \
        --arg codename "$(ts_os_codename)" \
        --arg repoDistro "$(ts_repo_distro)" \
        --arg platform "$(ts_platform_label)" \
        --arg version "$(ts_version)" \
        --argjson installed "$installed" \
        --argjson running "$running" \
        --argjson supported "$supported" \
        '{arch:$arch, osId:$osid, codename:$codename, repoDistro:$repoDistro,
          platform:$platform, tailscaleInstalled:$installed,
          tailscaledRunning:$running, version:$version, supported:$supported}'
}

# --- Config -----------------------------------------------------------------
ts_cfg() {  # ts_cfg <jq-filter> [default]
    local filter="$1" def="${2:-}" v
    [[ -f "$TS_CFG_FILE" ]] || { printf '%s' "$def"; return; }
    v="$(jq -r "$filter // empty" "$TS_CFG_FILE" 2>/dev/null)"
    [[ -n "$v" ]] && printf '%s' "$v" || printf '%s' "$def"
}

# Default node hostname = sanitized system hostname (Tailscale label rules:
# letters/digits/hyphens, <=63 chars, no leading/trailing hyphen).
ts_default_hostname() {
    local h; h="$(hostname 2>/dev/null | tr 'A-Z' 'a-z' | tr -cd 'a-z0-9-' | sed 's/^-*//;s/-*$//' | cut -c1-63)"
    [[ -n "$h" ]] || h="fpp-player"
    printf '%s' "$h"
}

# Validate a user-supplied hostname label. Echoes the value if OK, else nothing.
ts_valid_hostname() {
    local h="$1"
    [[ "$h" =~ ^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$ ]] && printf '%s' "$h"
}
