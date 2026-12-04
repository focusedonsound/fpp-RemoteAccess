#!/bin/bash
# fpp-RemoteAccess privileged control entrypoint.
#
# SECURITY MODEL
#   This script is the ONLY thing the FPP web user (fpp) may run as root, via a
#   scoped /etc/sudoers.d/fpp-remoteaccess entry. fpp_install.sh copies it verbatim
#   to a ROOT-OWNED location (/usr/local/sbin/fpp-remoteaccess-ctl, root:root 0755)
#   and the sudoers rule allowlists THAT path. It therefore sources nothing from
#   the plugin directory (which fpp can write) - everything it needs is inline -
#   so the fpp user cannot alter what runs as root. Every verb is fixed and every
#   argument is validated here, not trusted from the caller.
#
# Usage (as root, normally via sudo -n /usr/local/sbin/fpp-remoteaccess-ctl <verb>):
#   detect
#   install
#   repair
#   up    --hostname=<label> [--loginserver=<url>] [--authkeyfile=<path>]
#   down
#   logout
#   status
set -uo pipefail

MEDIA_DIR="/home/fpp/media"
STATE_DIR="${MEDIA_DIR}/plugins/fpp-RemoteAccess/state"
LOG_FILE="${MEDIA_DIR}/logs/plugin-fpp-RemoteAccess.log"
UP_OUT="${STATE_DIR}/up.out"
UP_PID="${STATE_DIR}/up.pid"
KEYRING="/usr/share/keyrings/tailscale-archive-keyring.gpg"
APT_LIST="/etc/apt/sources.list.d/tailscale.list"

log() { mkdir -p "${MEDIA_DIR}/logs" 2>/dev/null || true; echo "[$(date '+%F %T')] [fpp-RemoteAccess ctl] $*" >> "$LOG_FILE" 2>/dev/null || true; }
die() { log "ERROR: $*"; printf '{"ok":false,"message":%s}\n' "$(json_str "$*")"; exit 1; }
json_str() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g; s/\t/ /g' | awk 'BEGIN{printf"\""}{printf"%s",$0}END{printf"\""}'; }

ensure_dirs() { mkdir -p "$STATE_DIR" "${MEDIA_DIR}/logs" 2>/dev/null || true; }
chown_fpp()   { id fpp >/dev/null 2>&1 && chown -R fpp:fpp "$STATE_DIR" 2>/dev/null || true; chown fpp:fpp "$LOG_FILE" 2>/dev/null || true; }

# --- inline detection (duplicated from ts_lib.sh on purpose; see header) -----
arch()        { dpkg --print-architecture 2>/dev/null || uname -m; }
os_id()       { ( . /etc/os-release 2>/dev/null; printf '%s' "${ID:-}" ); }
os_codename() { ( . /etc/os-release 2>/dev/null; printf '%s' "${VERSION_CODENAME:-${UBUNTU_CODENAME:-}}" ); }
repo_distro() { case "$(os_id)" in raspbian) echo raspbian;; ubuntu) echo ubuntu;; *) echo debian;; esac; }

require_root() { [[ "$(id -u)" -eq 0 ]] || die "must run as root"; }

# Kill any detached `tailscale up` we previously launched (its whole group).
kill_up() {
    if [[ -f "$UP_PID" ]]; then
        local pid; pid="$(cat "$UP_PID" 2>/dev/null)"
        if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
            kill -TERM "-${pid}" 2>/dev/null || kill -TERM "$pid" 2>/dev/null || true
        fi
        rm -f "$UP_PID"
    fi
}

VERB="${1:-}"; shift || true

# Parse only the flags we expect; ignore anything else.
HOSTNAME_ARG=""; AUTHKEYFILE=""; LOGINSERVER_ARG=""
for a in "$@"; do
    case "$a" in
        --hostname=*)    HOSTNAME_ARG="${a#--hostname=}" ;;
        --authkeyfile=*) AUTHKEYFILE="${a#--authkeyfile=}" ;;
        --loginserver=*) LOGINSERVER_ARG="${a#--loginserver=}" ;;
    esac
done

# Validate hostname: Tailscale label rules (letters/digits/hyphen, <=63, no edge hyphen).
valid_host="fpp-player"
if [[ -n "$HOSTNAME_ARG" ]]; then
    if [[ "$HOSTNAME_ARG" =~ ^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$ ]]; then
        valid_host="$HOSTNAME_ARG"
    else
        die "invalid hostname (use letters, digits and hyphens, up to 63 characters)"
    fi
fi

# Validate the optional login server (Headscale / custom control server). Empty
# means the default Tailscale coordination server. Conservative charset so it is
# safe to embed in the single-quoted detached command below.
LOGINSERVER=""
if [[ -n "$LOGINSERVER_ARG" ]]; then
    if [[ "$LOGINSERVER_ARG" =~ ^https://[A-Za-z0-9.-]+(:[0-9]{1,5})?(/[A-Za-z0-9._~/-]*)?$ ]]; then
        LOGINSERVER="$LOGINSERVER_ARG"
    else
        die "invalid login server URL (expected https://your-headscale-host)"
    fi
fi

install_repo_and_pkg() {
    require_root
    local distro codename a
    distro="$(repo_distro)"; codename="$(os_codename)"; a="$(arch)"
    [[ -n "$codename" ]] || die "could not detect OS codename (unsupported image?)"
    case "$a" in armhf|arm64|amd64|386|arm) : ;; *) die "unsupported architecture: $a" ;; esac
    log "install: arch=$a distro=$distro codename=$codename"

    # Helper tools used by the UI (QR code) and scripts. Best-effort.
    apt-get install -y qrencode jq curl >/dev/null 2>&1 || true

    install -d -m 0755 /usr/share/keyrings
    if ! curl -fsSL "https://pkgs.tailscale.com/stable/${distro}/${codename}.noarmor.gpg" -o "$KEYRING"; then
        die "could not fetch Tailscale signing key for ${distro}/${codename} (check internet / unsupported release)"
    fi
    if ! curl -fsSL "https://pkgs.tailscale.com/stable/${distro}/${codename}.tailscale-keyring.list" -o "$APT_LIST"; then
        die "could not fetch Tailscale apt list for ${distro}/${codename}"
    fi
    chmod 0644 "$KEYRING" "$APT_LIST" 2>/dev/null || true
    apt-get update >/dev/null 2>&1 || true
    if ! apt-get install -y tailscale >/dev/null 2>&1; then
        die "apt could not install the tailscale package"
    fi

    # Privacy: disable the Tailscale client's log upload to log.tailscale.io.
    # tailscaled reads these flags from /etc/default/tailscaled at startup.
    # Idempotent: only add the flag once, and preserve any flags already set.
    local tsd="/etc/default/tailscaled"
    if [[ -f "$tsd" ]] && ! grep -q 'no-logs-no-support' "$tsd"; then
        if grep -q '^FLAGS="' "$tsd"; then
            sed -i 's|^FLAGS="\(.*\)"|FLAGS="\1 --no-logs-no-support"|' "$tsd"
        else
            printf 'FLAGS="--no-logs-no-support"\n' >> "$tsd"
        fi
        log "install: disabled Tailscale client log upload (--no-logs-no-support)"
    fi

    systemctl enable --now tailscaled >/dev/null 2>&1 || true
    # Verify the daemon actually came up (his most-fixed failure mode); retry once.
    if ! systemctl is-active --quiet tailscaled 2>/dev/null; then
        systemctl restart tailscaled >/dev/null 2>&1 || true
    fi
    if systemctl is-active --quiet tailscaled 2>/dev/null; then
        log "install: tailscaled active ($(tailscale version 2>/dev/null | head -n1))"
    else
        log "install: WARNING tailscaled did not become active; a reboot or Repair may help"
    fi
}

case "$VERB" in
    detect)
        # Read-only; mirrors ts_lib.sh ts_detect_json for the sudo path.
        inst=false; run=false
        command -v tailscale >/dev/null 2>&1 && inst=true
        systemctl is-active --quiet tailscaled 2>/dev/null && run=true
        ver=""; $inst && ver="$(tailscale version 2>/dev/null | head -n1)"
        printf '{"ok":true,"arch":%s,"osId":%s,"codename":%s,"repoDistro":%s,"tailscaleInstalled":%s,"tailscaledRunning":%s,"version":%s}\n' \
            "$(json_str "$(arch)")" "$(json_str "$(os_id)")" "$(json_str "$(os_codename)")" \
            "$(json_str "$(repo_distro)")" "$inst" "$run" "$(json_str "$ver")"
        ;;

    install)
        ensure_dirs
        install_repo_and_pkg
        chown_fpp
        printf '{"ok":true,"message":"Tailscale installed.","version":%s}\n' "$(json_str "$(tailscale version 2>/dev/null | head -n1)")"
        ;;

    repair)
        ensure_dirs
        # Idempotent: re-add repo + reinstall package + re-enable service. Node
        # identity in /var/lib/tailscale is left untouched; caller tells the user
        # to Reconnect if a major OS upgrade wiped it.
        install_repo_and_pkg
        chown_fpp
        printf '{"ok":true,"message":"Repair complete. If the player is not connected, click Connect to re-authorize."}\n'
        ;;

    up)
        require_root; ensure_dirs
        command -v tailscale >/dev/null 2>&1 || die "Tailscale is not installed yet"
        kill_up
        if [[ -n "$AUTHKEYFILE" ]]; then
            # Pre-auth key path (advanced). The key file must live in our own
            # state dir, is mode-600, is used ONCE and shredded immediately.
            case "$AUTHKEYFILE" in
                "${STATE_DIR}/"*) : ;;
                *) die "auth key file must be in the plugin state directory" ;;
            esac
            [[ -f "$AUTHKEYFILE" ]] || die "auth key file not found"
            key="$(cat "$AUTHKEYFILE" 2>/dev/null)"
            shred -u "$AUTHKEYFILE" 2>/dev/null || rm -f "$AUTHKEYFILE"
            # Tailscale keys look like tskey-...; Headscale keys are freer-form.
            # Require a safe charset only (no shell metacharacters).
            [[ "$key" =~ ^[A-Za-z0-9._-]+$ ]] || die "that does not look like a valid auth key"
            ls_flag=(); [[ -n "$LOGINSERVER" ]] && ls_flag=(--login-server="$LOGINSERVER")
            log "up: authenticating with pre-auth key, hostname=$valid_host${LOGINSERVER:+, login-server=$LOGINSERVER}"
            if tailscale up --authkey="$key" "${ls_flag[@]}" --operator=fpp --hostname="$valid_host" --timeout=45s >>"$LOG_FILE" 2>&1; then
                chown_fpp
                printf '{"ok":true,"authMethod":"authkey","message":"Connected."}\n'
            else
                chown_fpp
                die "the auth key was rejected or timed out"
            fi
        else
            # Interactive login-URL path (primary). Launch `tailscale up` detached
            # so the web request returns immediately; it prints a login URL to
            # up.out and blocks until the operator authorizes the node. --operator
            # grants the fpp user control afterward, so status/down run without sudo.
            : > "$UP_OUT"
            ls_arg=""; [[ -n "$LOGINSERVER" ]] && ls_arg="--login-server='$LOGINSERVER'"
            setsid bash -c "tailscale up --operator=fpp --hostname='$valid_host' $ls_arg >>'$UP_OUT' 2>&1" </dev/null >/dev/null 2>&1 &
            echo $! > "$UP_PID"
            chown_fpp
            log "up: interactive login started (pid=$(cat "$UP_PID" 2>/dev/null)), hostname=$valid_host${LOGINSERVER:+, login-server=$LOGINSERVER}"
            printf '{"ok":true,"authMethod":"login","message":"Authorization started; waiting for the login link."}\n'
        fi
        ;;

    down)
        require_root
        kill_up
        tailscale down >>"$LOG_FILE" 2>&1 || true
        printf '{"ok":true,"message":"Disconnected from the tailnet (node identity kept)."}\n'
        ;;

    logout)
        require_root
        kill_up
        tailscale logout >>"$LOG_FILE" 2>&1 || true
        printf '{"ok":true,"message":"Logged out. This player has been removed from the tailnet."}\n'
        ;;

    status)
        # Raw Tailscale status JSON (root is always permitted to read it).
        if command -v tailscale >/dev/null 2>&1; then
            tailscale status --json 2>/dev/null || echo '{}'
        else
            echo '{}'
        fi
        ;;

    *)
        die "unknown verb: ${VERB:-<none>}"
        ;;
esac
