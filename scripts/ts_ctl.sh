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
# Backends (all use their own official client; Headscale reuses the Tailscale one):
#   tailscale | headscale | zerotier | netbird
#
# Usage (as root, normally via sudo -n /usr/local/sbin/fpp-remoteaccess-ctl <verb>):
#   detect  --backend=<b>
#   install --backend=<b>
#   repair  --backend=<b>
#   up      --backend=<b> [--hostname=<label>] [--loginserver=<url>]
#                         [--managementurl=<url>] [--networkid=<16hex>] [--authkeyfile=<path>]
#   down     --backend=<b> [--networkid=<16hex>]
#   logout   --backend=<b> [--networkid=<16hex>]
#   status   --backend=<b> [--networkid=<16hex>]
#   selfheal --backend=<b> [--networkid=<16hex>]   (boot: reinstall + reconnect)
#   depersist                                       (uninstall: state -> system)
set -uo pipefail

MEDIA_DIR="/home/fpp/media"
STATE_DIR="${MEDIA_DIR}/plugins/fpp-RemoteAccess/state"
LOG_FILE="${MEDIA_DIR}/logs/plugin-fpp-RemoteAccess.log"
UP_OUT="${STATE_DIR}/up.out"
UP_PID="${STATE_DIR}/up.pid"
ACTIVATED="${STATE_DIR}/activated"
IDENTITY_DIR="${STATE_DIR}/identity"
SBIN_CTL="/usr/local/sbin/fpp-remoteaccess-ctl"
SUDOERS_FILE="/etc/sudoers.d/fpp-remoteaccess"

log() { mkdir -p "${MEDIA_DIR}/logs" 2>/dev/null || true; echo "[$(date '+%F %T')] [fpp-RemoteAccess ctl] $*" >> "$LOG_FILE" 2>/dev/null || true; }
json_str() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g; s/\t/ /g' | awk 'BEGIN{printf"\""}{printf"%s",$0}END{printf"\""}'; }
die() { log "ERROR: $*"; printf '{"ok":false,"message":%s}\n' "$(json_str "$*")"; exit 1; }

ensure_dirs() { mkdir -p "$STATE_DIR" "${MEDIA_DIR}/logs" 2>/dev/null || true; }
# Hand working state to the fpp web user, but KEEP node private keys root-only:
# the identity dir holds each client's secret key and must never be fpp-readable.
chown_fpp() {
    id fpp >/dev/null 2>&1 || { chown fpp:fpp "$LOG_FILE" 2>/dev/null || true; return 0; }
    chown fpp:fpp "$STATE_DIR" 2>/dev/null || true
    local f
    for f in "$UP_OUT" "$UP_PID" "$ACTIVATED" "$STATE_DIR"/authkey.*; do
        [[ -e "$f" ]] && chown fpp:fpp "$f" 2>/dev/null || true
    done
    chown fpp:fpp "$LOG_FILE" 2>/dev/null || true
    if [[ -d "$IDENTITY_DIR" ]]; then
        chown -R root:root "$IDENTITY_DIR" 2>/dev/null || true
        chmod -R go-rwx    "$IDENTITY_DIR" 2>/dev/null || true
    fi
}

# --- state persistence (survive an FPPOS "Upgrade OS") ----------------------
# An FPPOS OS upgrade re-images the OS partition, wiping the VPN client, this
# helper, the sudoers rule AND the client's node identity under /var/lib. The
# media partition (where this plugin lives) survives. We relocate each client's
# node identity onto media (Tailscale/Headscale via a systemd drop-in that moves
# --state to a media file; ZeroTier/NetBird via a symlink of their state dir) so
# it persists across upgrades; the boot self-heal (preStart.sh) then reinstalls
# the wiped bits and the node rejoins with the SAME identity - no re-auth.
# Private keys live in a root-only dir (see chown_fpp) and never enter FPP's
# (small, shareable) config backup.
backend_daemon() {
    case "$1" in
        tailscale|headscale) echo tailscaled ;;
        zerotier)            echo zerotier-one ;;
        netbird)             echo netbird ;;
    esac
}
# Emits one "realpath|mediapath" per line: OS dirs relocated onto media via a
# symlink. Tailscale/Headscale are NOT here - their systemd unit uses
# StateDirectory= (which fights a symlink), so they persist via a drop-in that
# points --state at a media file instead (see ts_persist).
backend_state_map() {
    case "$1" in
        zerotier) echo "/var/lib/zerotier-one|${IDENTITY_DIR}/zerotier" ;;
        netbird)  echo "/var/lib/netbird|${IDENTITY_DIR}/netbird"
                  echo "/etc/netbird|${IDENTITY_DIR}/netbird-etc" ;;
    esac
}
backend_installed() {
    case "$1" in
        tailscale|headscale) command -v tailscale   >/dev/null 2>&1 ;;
        zerotier)            command -v zerotier-cli >/dev/null 2>&1 ;;
        netbird)             command -v netbird      >/dev/null 2>&1 ;;
        *) return 1 ;;
    esac
}
daemon_start() {
    local d="$1"
    systemctl enable "$d" >/dev/null 2>&1 || true
    systemctl start  "$d" >/dev/null 2>&1 || true
    systemctl is-active --quiet "$d" 2>/dev/null || systemctl restart "$d" >/dev/null 2>&1 || true
}
# Relocate <real> onto <media> (on the surviving media partition) via a symlink.
persist_dir() {
    local real="$1" media="$2"
    [[ -n "$real" && -n "$media" ]] || return 0
    if [[ -L "$real" && "$(readlink "$real" 2>/dev/null)" == "$media" ]]; then
        mkdir -p "$media"; chmod 700 "$media" 2>/dev/null || true; return 0
    fi
    mkdir -p "$(dirname "$media")"
    # First time only: migrate the client's existing state into media.
    if [[ ! -d "$media" || -z "$(ls -A "$media" 2>/dev/null)" ]]; then
        mkdir -p "$media"
        [[ -d "$real" && ! -L "$real" ]] && cp -a "$real/." "$media/" 2>/dev/null || true
    fi
    [[ -e "$real" || -L "$real" ]] && rm -rf "$real" 2>/dev/null || true
    ln -s "$media" "$real" 2>/dev/null || true
    chmod 700 "$media" 2>/dev/null || true
}
# Reverse of persist_dir: make <real> a real directory again holding the data.
depersist_dir() {
    local real="$1" media="$2"
    [[ -L "$real" ]] || return 0
    rm -f "$real"
    mkdir -p "$real"
    [[ -d "$media" ]] && cp -a "$media/." "$real/" 2>/dev/null || true
}
# Tailscale/Headscale persist via a systemd drop-in that points --state at a
# media file (StateDirectory= still, harmlessly, creates /var/lib/tailscale).
TS_DROPIN_DIR="/etc/systemd/system/tailscaled.service.d"
TS_DROPIN="${TS_DROPIN_DIR}/10-fpp-remoteaccess.conf"
TS_STATE_MEDIA="${IDENTITY_DIR}/tailscale/tailscaled.state"
ts_persist() {
    local bin dir="${IDENTITY_DIR}/tailscale"
    mkdir -p "$dir"; chmod 700 "$IDENTITY_DIR" "$dir" 2>/dev/null || true
    # First time only: preserve an existing node identity by copying it to media.
    if [[ ! -s "$TS_STATE_MEDIA" && -s /var/lib/tailscale/tailscaled.state ]]; then
        cp -a /var/lib/tailscale/tailscaled.state "$TS_STATE_MEDIA" 2>/dev/null || true
        log "persist[tailscale]: migrated existing node identity onto media"
    fi
    bin="$(command -v tailscaled 2>/dev/null)"; [[ -n "$bin" ]] || bin="/usr/sbin/tailscaled"
    mkdir -p "$TS_DROPIN_DIR"
    cat > "$TS_DROPIN" <<EOF
# fpp-RemoteAccess: keep tailscaled's state on the media partition so the node
# identity survives an FPP OS upgrade (see scripts/ts_ctl.sh).
[Service]
ExecStart=
ExecStart=${bin} --state=${TS_STATE_MEDIA} --socket=/run/tailscale/tailscaled.sock --port=\${PORT} \$FLAGS
EOF
    chmod 0644 "$TS_DROPIN" 2>/dev/null || true
    systemctl daemon-reload >/dev/null 2>&1 || true
}
ts_depersist() {
    [[ -f "$TS_DROPIN" ]] || return 0
    # Copy the identity back to the stock path so the default unit still works.
    if [[ -s "$TS_STATE_MEDIA" ]]; then
        mkdir -p /var/lib/tailscale
        cp -a "$TS_STATE_MEDIA" /var/lib/tailscale/tailscaled.state 2>/dev/null || true
        chmod 700 /var/lib/tailscale 2>/dev/null || true
    fi
    rm -f "$TS_DROPIN"; rmdir "$TS_DROPIN_DIR" 2>/dev/null || true
    systemctl daemon-reload >/dev/null 2>&1 || true
}
# Move a backend's state onto media (daemon stopped; the caller restarts it).
persist_state() {
    local b="$1" d real media; d="$(backend_daemon "$b")"
    [[ -n "$d" ]] || return 0
    systemctl stop "$d" >/dev/null 2>&1 || true
    mkdir -p "$IDENTITY_DIR"; chmod 700 "$IDENTITY_DIR" 2>/dev/null || true
    case "$b" in
        tailscale|headscale) ts_persist ;;
        *) while IFS='|' read -r real media; do
               [[ -n "$real" ]] && persist_dir "$real" "$media"
           done < <(backend_state_map "$b") ;;
    esac
}
# Restore ALL persisted state to the system locations (used on uninstall so the
# client keeps working once FPP removes the plugin directory).
depersist_state() {
    local b d real media had
    # Tailscale/Headscale drop-in.
    if [[ -f "$TS_DROPIN" ]]; then
        systemctl stop tailscaled >/dev/null 2>&1 || true
        ts_depersist
        systemctl start tailscaled >/dev/null 2>&1 || true
        log "depersist[tailscale]: state restored to system location"
    fi
    # Symlink-based backends (zerotier, netbird).
    for b in zerotier netbird; do
        had=false
        while IFS='|' read -r real media; do [[ -L "$real" ]] && had=true; done < <(backend_state_map "$b")
        $had || continue
        d="$(backend_daemon "$b")"
        systemctl stop "$d" >/dev/null 2>&1 || true
        while IFS='|' read -r real media; do
            [[ -n "$real" ]] && depersist_dir "$real" "$media"
        done < <(backend_state_map "$b")
        systemctl start "$d" >/dev/null 2>&1 || true
        log "depersist[$b]: state restored to system locations"
    done
}
# Wait (up to ~5 min) for network/DNS so a post-upgrade apt reinstall can work.
wait_online() {
    local n=0
    while (( n < 60 )); do
        getent hosts deb.debian.org >/dev/null 2>&1 && return 0
        ping -c1 -W2 1.1.1.1 >/dev/null 2>&1 && return 0
        sleep 5; n=$((n+1))
    done
    return 1
}

arch()        { dpkg --print-architecture 2>/dev/null || uname -m; }
os_id()       { ( . /etc/os-release 2>/dev/null; printf '%s' "${ID:-}" ); }
os_codename() { ( . /etc/os-release 2>/dev/null; printf '%s' "${VERSION_CODENAME:-${UBUNTU_CODENAME:-}}" ); }
repo_distro() { case "$(os_id)" in raspbian) echo raspbian;; ubuntu) echo ubuntu;; *) echo debian;; esac; }
platform()    { local m=""; [[ -r /proc/device-tree/model ]] && m="$(tr -d '\000' < /proc/device-tree/model 2>/dev/null)"; [[ -z "$m" && -r /etc/fpp/platform ]] && m="$(cat /etc/fpp/platform 2>/dev/null)"; [[ -z "$m" ]] && m="$(uname -m 2>/dev/null)"; printf '%s' "$m"; }
arch_supported() { case "$(arch)" in armhf|arm64|amd64|386|arm) return 0;; *) return 1;; esac; }

require_root() { [[ "$(id -u)" -eq 0 ]] || die "must run as root"; }

# Re-lay the root control script + scoped sudoers rule if an OS upgrade wiped
# them. Idempotent and tiny (one file copy + one validated sudoers file) - this
# lives in the control script, called by the DETACHED boot self-heal, so the
# installer is never re-run from a lifecycle hook. Mirrors fpp_install.sh.
redeploy_privilege() {
    local src tmp
    src="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
    if [[ ! -x "$SBIN_CTL" && -f "$src" ]]; then
        install -o root -g root -m 0755 "$src" "$SBIN_CTL" 2>/dev/null \
            && log "selfheal: reinstalled control script at $SBIN_CTL" \
            || log "selfheal: WARNING could not install $SBIN_CTL"
    fi
    if [[ ! -f "$SUDOERS_FILE" ]]; then
        tmp="$(mktemp 2>/dev/null || true)"
        if [[ -n "$tmp" ]]; then
            printf 'fpp ALL=(root) NOPASSWD: %s\n' "$SBIN_CTL" > "$tmp"
            chmod 0440 "$tmp" 2>/dev/null || true
            if visudo -cf "$tmp" >/dev/null 2>&1; then
                install -o root -g root -m 0440 "$tmp" "$SUDOERS_FILE" 2>/dev/null \
                    && log "selfheal: reinstalled scoped sudoers at $SUDOERS_FILE" \
                    || log "selfheal: WARNING could not install $SUDOERS_FILE"
            else
                log "selfheal: WARNING generated sudoers failed validation"
            fi
            rm -f "$tmp"
        fi
    fi
}

# Kill any detached `... up` we previously launched (its whole process group).
kill_up() {
    if [[ -f "$UP_PID" ]]; then
        local pid; pid="$(cat "$UP_PID" 2>/dev/null)"
        if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
            kill -TERM "-${pid}" 2>/dev/null || kill -TERM "$pid" 2>/dev/null || true
        fi
        rm -f "$UP_PID"
    fi
}

# First https(/http) URL in the detached up output (login link for interactive auth).
scrape_url() {
    [[ -f "$UP_OUT" ]] || { printf ''; return; }
    grep -oE 'https?://[A-Za-z0-9./_%:?=&#~-]+' "$UP_OUT" 2>/dev/null | head -n1
}

VERB="${1:-}"; shift || true

# Parse only the flags we expect; ignore anything else.
BACKEND_ARG=""; HOSTNAME_ARG=""; AUTHKEYFILE=""; LOGINSERVER_ARG=""; MGMTURL_ARG=""; NETWORKID_ARG=""
for a in "$@"; do
    case "$a" in
        --backend=*)       BACKEND_ARG="${a#--backend=}" ;;
        --hostname=*)      HOSTNAME_ARG="${a#--hostname=}" ;;
        --authkeyfile=*)   AUTHKEYFILE="${a#--authkeyfile=}" ;;
        --loginserver=*)   LOGINSERVER_ARG="${a#--loginserver=}" ;;
        --managementurl=*) MGMTURL_ARG="${a#--managementurl=}" ;;
        --networkid=*)     NETWORKID_ARG="${a#--networkid=}" ;;
    esac
done

# --- validate inputs --------------------------------------------------------
BACKEND="tailscale"
case "$BACKEND_ARG" in
    ""|tailscale) BACKEND="tailscale" ;;
    headscale)    BACKEND="headscale" ;;
    zerotier)     BACKEND="zerotier" ;;
    netbird)      BACKEND="netbird" ;;
    *) die "unknown backend: $BACKEND_ARG" ;;
esac

valid_host="fpp-player"
if [[ -n "$HOSTNAME_ARG" ]]; then
    if [[ "$HOSTNAME_ARG" =~ ^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$ ]]; then
        valid_host="$HOSTNAME_ARG"
    else
        die "invalid hostname (use letters, digits and hyphens, up to 63 characters)"
    fi
fi

# Headscale control server (https only). Empty = default Tailscale servers.
LOGINSERVER=""
if [[ -n "$LOGINSERVER_ARG" ]]; then
    [[ "$LOGINSERVER_ARG" =~ ^https://[A-Za-z0-9.-]+(:[0-9]{1,5})?(/[A-Za-z0-9._~/-]*)?$ ]] \
        && LOGINSERVER="$LOGINSERVER_ARG" || die "invalid login server URL (expected https://your-headscale-host)"
fi

# NetBird self-hosted management URL (http or https). Empty = NetBird's hosted service.
MGMTURL=""
if [[ -n "$MGMTURL_ARG" ]]; then
    [[ "$MGMTURL_ARG" =~ ^https?://[A-Za-z0-9.-]+(:[0-9]{1,5})?(/[A-Za-z0-9._~/-]*)?$ ]] \
        && MGMTURL="$MGMTURL_ARG" || die "invalid management URL (expected http(s)://your-netbird-host)"
fi

# ZeroTier network id = 16 hex digits.
NETWORKID=""
if [[ -n "$NETWORKID_ARG" ]]; then
    [[ "$NETWORKID_ARG" =~ ^[0-9a-fA-F]{16}$ ]] && NETWORKID="$NETWORKID_ARG" || die "invalid ZeroTier Network ID (16 hex digits)"
fi

# Read + consume a staged one-time key file (Tailscale/Headscale auth key or
# NetBird setup key). Must live in our state dir; mode-600; used once; shredded.
read_keyfile() {
    case "$AUTHKEYFILE" in "${STATE_DIR}/"*) : ;; *) die "auth key file must be in the plugin state directory" ;; esac
    [[ -f "$AUTHKEYFILE" ]] || die "auth key file not found"
    local k; k="$(cat "$AUTHKEYFILE" 2>/dev/null)"
    shred -u "$AUTHKEYFILE" 2>/dev/null || rm -f "$AUTHKEYFILE"
    [[ "$k" =~ ^[A-Za-z0-9._-]+$ ]] || die "that does not look like a valid key"
    printf '%s' "$k"
}

# ============================ Tailscale / Headscale =========================
TS_KEYRING="/usr/share/keyrings/tailscale-archive-keyring.gpg"
TS_APT_LIST="/etc/apt/sources.list.d/tailscale.list"

ts_install() {
    require_root
    local distro codename a; distro="$(repo_distro)"; codename="$(os_codename)"; a="$(arch)"
    [[ -n "$codename" ]] || die "could not detect OS codename (unsupported image?)"
    arch_supported || die "unsupported architecture: $a"
    log "install[tailscale]: arch=$a distro=$distro codename=$codename"
    apt-get install -y qrencode jq curl >/dev/null 2>&1 || true
    install -d -m 0755 /usr/share/keyrings
    curl -fsSL --connect-timeout 10 --max-time 60 "https://pkgs.tailscale.com/stable/${distro}/${codename}.noarmor.gpg" -o "$TS_KEYRING" \
        || die "could not fetch Tailscale signing key for ${distro}/${codename} (check internet / unsupported release)"
    curl -fsSL --connect-timeout 10 --max-time 60 "https://pkgs.tailscale.com/stable/${distro}/${codename}.tailscale-keyring.list" -o "$TS_APT_LIST" \
        || die "could not fetch Tailscale apt list for ${distro}/${codename}"
    chmod 0644 "$TS_KEYRING" "$TS_APT_LIST" 2>/dev/null || true
    apt-get update >/dev/null 2>&1 || true
    apt-get install -y tailscale >/dev/null 2>&1 || die "apt could not install the tailscale package"
    # Privacy: disable the Tailscale client's log upload to log.tailscale.io.
    local tsd="/etc/default/tailscaled"
    if [[ -f "$tsd" ]] && ! grep -q 'no-logs-no-support' "$tsd"; then
        if grep -q '^FLAGS="' "$tsd"; then
            sed -i 's|^FLAGS="\(.*\)"|FLAGS="\1 --no-logs-no-support"|' "$tsd"
        else
            printf 'FLAGS="--no-logs-no-support"\n' >> "$tsd"
        fi
        log "install[tailscale]: disabled client log upload (--no-logs-no-support)"
    fi
    persist_state "tailscale"
    daemon_start "tailscaled"
    systemctl is-active --quiet tailscaled 2>/dev/null \
        && log "install[tailscale]: tailscaled active ($(tailscale version 2>/dev/null | head -n1)); state persisted on media" \
        || log "install[tailscale]: WARNING tailscaled did not become active; try Repair"
}

ts_up() {
    require_root; ensure_dirs
    command -v tailscale >/dev/null 2>&1 || die "Tailscale is not installed yet"
    kill_up
    if [[ -n "$AUTHKEYFILE" ]]; then
        local key; key="$(read_keyfile)"
        local ls_flag=(); [[ -n "$LOGINSERVER" ]] && ls_flag=(--login-server="$LOGINSERVER")
        log "up[${BACKEND}]: pre-auth key, hostname=$valid_host${LOGINSERVER:+, login-server=$LOGINSERVER}"
        if tailscale up --authkey="$key" "${ls_flag[@]}" --operator=fpp --hostname="$valid_host" --timeout=45s >>"$LOG_FILE" 2>&1; then
            chown_fpp; printf '{"ok":true,"authMethod":"authkey","message":"Connected."}\n'
        else
            chown_fpp; die "the auth key was rejected or timed out"
        fi
    else
        : > "$UP_OUT"
        local ls_arg=""; [[ -n "$LOGINSERVER" ]] && ls_arg="--login-server='$LOGINSERVER'"
        setsid bash -c "tailscale up --operator=fpp --hostname='$valid_host' $ls_arg >>'$UP_OUT' 2>&1" </dev/null >/dev/null 2>&1 &
        echo $! > "$UP_PID"; chown_fpp
        log "up[${BACKEND}]: interactive login started, hostname=$valid_host${LOGINSERVER:+, login-server=$LOGINSERVER}"
        printf '{"ok":true,"authMethod":"login","message":"Authorization started; waiting for the login link."}\n'
    fi
}

ts_down()   { require_root; kill_up; tailscale down   >>"$LOG_FILE" 2>&1 || true; printf '{"ok":true,"message":"Disconnected (node identity kept)."}\n'; }
ts_logout() { require_root; kill_up; tailscale logout >>"$LOG_FILE" 2>&1 || true; printf '{"ok":true,"message":"Logged out; this player was removed from your network."}\n'; }

ts_status() {
    local inst=false run=false
    command -v tailscale >/dev/null 2>&1 && inst=true
    systemctl is-active --quiet tailscaled 2>/dev/null && run=true
    local raw='{}'; $inst && raw="$(tailscale status --json 2>/dev/null || echo '{}')"
    local scraped; scraped="$(scrape_url)"
    printf '%s' "$raw" | jq -c --arg backend "$BACKEND" --argjson installed "$inst" --argjson running "$run" --arg scraped "$scraped" '
      {
        ok:true, backend:$backend, installed:$installed, running:$running,
        state: (if ((.Self.TailscaleIPs // []) | length) > 0 and (.BackendState=="Running") then "connected"
                elif (.BackendState=="NeedsLogin") then "needs-auth"
                elif (.BackendState=="Starting") then "joining"
                else "disconnected" end),
        ip: ((.Self.TailscaleIPs // []) | map(select(test(":")|not)) | (.[0] // "")),
        name: ((.Self.DNSName // "") | rtrimstr(".")),
        nodeId: (.Self.ID // ""),
        authUrl: (if ((.AuthURL // "")|length)>0 then .AuthURL else $scraped end),
        joinHint: "",
        peers: ((.Peer // {}) | to_entries | map(.value) | map({
                  name: ((.HostName // "") | if .=="" then "" else . end),
                  dnsName: ((.DNSName // "") | rtrimstr(".")),
                  ip: ((.TailscaleIPs // []) | map(select(test(":")|not)) | (.[0] // "")),
                  os: (.OS // ""), online: (.Online // false)
                }) | map(.name = (if .name=="" then .dnsName else .name end)))
      }' 2>/dev/null || printf '{"ok":true,"backend":%s,"installed":%s,"running":%s,"state":"unknown","ip":"","name":"","nodeId":"","authUrl":"","joinHint":"","peers":[]}\n' "$(json_str "$BACKEND")" "$inst" "$run"
}

# ================================ ZeroTier ==================================
zt_install() {
    require_root
    local a codename key ztcode; a="$(arch)"; codename="$(os_codename)"
    arch_supported || die "unsupported architecture: $a"
    apt-get install -y curl gnupg jq qrencode ca-certificates >/dev/null 2>&1 || true
    install -d -m 0755 /usr/share/keyrings
    key="/usr/share/keyrings/zerotier.gpg"
    curl -fsSL --connect-timeout 10 --max-time 60 "https://raw.githubusercontent.com/zerotier/ZeroTierOne/master/doc/contact%40zerotier.com.gpg" 2>/dev/null | gpg --dearmor -o "$key" 2>/dev/null \
        || die "could not fetch the ZeroTier signing key"
    chmod 0644 "$key" 2>/dev/null || true
    # ZeroTier does not package every Debian codename (e.g. trixie); fall back to
    # bookworm, whose package runs fine on newer releases.
    ztcode="${codename:-bookworm}"
    if ! curl -fsSL --connect-timeout 10 --max-time 60 "https://download.zerotier.com/debian/${ztcode}/dists/${ztcode}/Release" >/dev/null 2>&1; then
        log "install[zerotier]: no repo for '${ztcode}', falling back to bookworm"
        ztcode="bookworm"
    fi
    echo "deb [signed-by=${key}] https://download.zerotier.com/debian/${ztcode} ${ztcode} main" > /etc/apt/sources.list.d/zerotier.list
    apt-get update >/dev/null 2>&1 || true
    apt-get install -y zerotier-one >/dev/null 2>&1 || die "apt could not install zerotier-one (ZeroTier may not package your OS release)"
    persist_state "zerotier"
    daemon_start "zerotier-one"
    systemctl is-active --quiet zerotier-one 2>/dev/null \
        && log "install[zerotier]: zerotier-one active ($(zerotier-cli -v 2>/dev/null)); state persisted on media" \
        || log "install[zerotier]: WARNING zerotier-one did not become active; try Repair"
}

zt_up() {
    require_root
    command -v zerotier-cli >/dev/null 2>&1 || die "ZeroTier is not installed yet"
    [[ -n "$NETWORKID" ]] || die "enter your ZeroTier Network ID (16 hex digits)"
    if zerotier-cli join "$NETWORKID" >>"$LOG_FILE" 2>&1; then
        printf '{"ok":true,"authMethod":"join","message":"Joined network %s. If the node shows \\"not authorized\\", approve it in your ZeroTier controller."}\n' "$NETWORKID"
    else
        die "could not join the ZeroTier network"
    fi
}

zt_leave() { require_root; [[ -n "$NETWORKID" ]] && zerotier-cli leave "$NETWORKID" >>"$LOG_FILE" 2>&1 || true; printf '{"ok":true,"message":"Left the ZeroTier network."}\n'; }

zt_status() {
    local inst=false run=false
    command -v zerotier-cli >/dev/null 2>&1 && inst=true
    systemctl is-active --quiet zerotier-one 2>/dev/null && run=true
    local info='{}' nets='[]'
    if $run; then
        info="$(zerotier-cli -j info 2>/dev/null || echo '{}')"
        nets="$(zerotier-cli -j listnetworks 2>/dev/null || echo '[]')"
    fi
    jq -cn --argjson info "$info" --argjson nets "$nets" --arg backend "$BACKEND" \
           --arg nid "$NETWORKID" --argjson installed "$inst" --argjson running "$run" '
      (($nets | if ($nid|length)>0 then map(select(.id==$nid)) else . end)[0] // {}) as $n
      | ($n.status // "") as $zs
      | {
          ok:true, backend:$backend, installed:$installed, running:$running,
          state: (if $zs=="OK" then "connected"
                  elif $zs=="ACCESS_DENIED" then "needs-auth"
                  elif ($zs=="REQUESTING_CONFIGURATION" or $zs=="NOT_FOUND" or $zs=="PORT_ERROR") then "joining"
                  elif ($n|length)==0 then "disconnected"
                  else "joining" end),
          ip: (($n.assignedAddresses // []) | (.[0] // "") | split("/") | (.[0] // "")),
          name: ($n.name // ""),
          nodeId: ($info.address // ""),
          authUrl: "",
          joinHint: (if $zs=="ACCESS_DENIED"
                     then ("Authorize node " + ($info.address // "") + " on network " + ($n.id // "") + " in your ZeroTier controller.")
                     else "" end),
          peers: []
        }' 2>/dev/null || printf '{"ok":true,"backend":%s,"installed":%s,"running":%s,"state":"unknown","ip":"","name":"","nodeId":"","authUrl":"","joinHint":"","peers":[]}\n' "$(json_str "$BACKEND")" "$inst" "$run"
}

# ================================= NetBird ==================================
nb_install() {
    require_root
    local a key; a="$(arch)"
    arch_supported || die "unsupported architecture: $a"
    apt-get install -y curl gnupg jq qrencode ca-certificates >/dev/null 2>&1 || true
    install -d -m 0755 /usr/share/keyrings
    key="/usr/share/keyrings/netbird.gpg"
    curl -fsSL --connect-timeout 10 --max-time 60 "https://pkgs.netbird.io/debian/public.key" 2>/dev/null | gpg --dearmor -o "$key" 2>/dev/null \
        || die "could not fetch the NetBird signing key"
    chmod 0644 "$key" 2>/dev/null || true
    echo "deb [signed-by=${key}] https://pkgs.netbird.io/debian stable main" > /etc/apt/sources.list.d/netbird.list
    apt-get update >/dev/null 2>&1 || true
    apt-get install -y netbird >/dev/null 2>&1 || die "apt could not install netbird"
    persist_state "netbird"
    netbird service install >/dev/null 2>&1 || true
    netbird service start >/dev/null 2>&1 || true
    daemon_start "netbird"
    systemctl is-active --quiet netbird 2>/dev/null \
        && log "install[netbird]: netbird active ($(netbird version 2>/dev/null)); state persisted on media" \
        || log "install[netbird]: WARNING netbird service did not become active; try Repair"
}

nb_up() {
    require_root; ensure_dirs
    command -v netbird >/dev/null 2>&1 || die "NetBird is not installed yet"
    kill_up
    if [[ -n "$AUTHKEYFILE" ]]; then
        local key; key="$(read_keyfile)"
        local m_flag=(); [[ -n "$MGMTURL" ]] && m_flag=(--management-url "$MGMTURL")
        log "up[netbird]: setup key${MGMTURL:+, management-url=$MGMTURL}"
        if netbird up --setup-key "$key" "${m_flag[@]}" >>"$LOG_FILE" 2>&1; then
            chown_fpp; printf '{"ok":true,"authMethod":"authkey","message":"Connected."}\n'
        else
            chown_fpp; die "the setup key was rejected or timed out"
        fi
    else
        : > "$UP_OUT"
        local m_arg=""; [[ -n "$MGMTURL" ]] && m_arg="--management-url '$MGMTURL'"
        setsid bash -c "netbird up $m_arg >>'$UP_OUT' 2>&1" </dev/null >/dev/null 2>&1 &
        echo $! > "$UP_PID"; chown_fpp
        log "up[netbird]: interactive login started${MGMTURL:+, management-url=$MGMTURL}"
        printf '{"ok":true,"authMethod":"login","message":"Authorization started; waiting for the login link."}\n'
    fi
}

nb_down()   { require_root; kill_up; netbird down >>"$LOG_FILE" 2>&1 || true; printf '{"ok":true,"message":"Disconnected from NetBird."}\n'; }

nb_status() {
    local inst=false run=false
    command -v netbird >/dev/null 2>&1 && inst=true
    systemctl is-active --quiet netbird 2>/dev/null && run=true
    local raw='{}'; $run && raw="$(netbird status --json 2>/dev/null || echo '{}')"
    local scraped; scraped="$(scrape_url)"
    printf '%s' "$raw" | jq -c --arg backend "$BACKEND" --argjson installed "$inst" --argjson running "$run" --arg scraped "$scraped" '
      . as $r | ($r.localPeerState // {}) as $lp
      | (($r.status // $r.managementState // "") | tostring) as $st
      | {
          ok:true, backend:$backend, installed:$installed, running:$running,
          state: (if (($lp.IP // "")|length)>0 then "connected"
                  elif ($st|test("NeedsLogin|needs login|login";"i")) then "needs-auth"
                  else "disconnected" end),
          ip: (($lp.IP // "") | split("/") | (.[0] // "")),
          name: ($lp.fqdn // ""),
          nodeId: ($lp.pubKey // ""),
          authUrl: (if (($lp.IP // "")|length)>0 then "" else $scraped end),
          joinHint: "",
          peers: ((($r.peers // []) | if type=="object" then (.details // []) else . end) | map({
                    name: (.fqdn // ""),
                    ip: (.netbirdIp // ""),
                    os: (.os // ""),
                    online: (((.connectionStatus // .status // "")|tostring) | test("Connected";"i"))
                  }))
        }' 2>/dev/null || printf '{"ok":true,"backend":%s,"installed":%s,"running":%s,"state":"unknown","ip":"","name":"","nodeId":"","authUrl":"","joinHint":"","peers":[]}\n' "$(json_str "$BACKEND")" "$inst" "$run"
}

# ================================ dispatch ==================================
do_install() { case "$BACKEND" in tailscale|headscale) ts_install;; zerotier) zt_install;; netbird) nb_install;; esac; }

case "$VERB" in
    detect)
        inst=false; run=false; ver=""
        case "$BACKEND" in
            tailscale|headscale) command -v tailscale  >/dev/null 2>&1 && inst=true; systemctl is-active --quiet tailscaled   2>/dev/null && run=true; $inst && ver="$(tailscale version 2>/dev/null | head -n1)" ;;
            zerotier)            command -v zerotier-cli>/dev/null 2>&1 && inst=true; systemctl is-active --quiet zerotier-one 2>/dev/null && run=true; $inst && ver="$(zerotier-cli -v 2>/dev/null | head -n1)" ;;
            netbird)             command -v netbird     >/dev/null 2>&1 && inst=true; systemctl is-active --quiet netbird      2>/dev/null && run=true; $inst && ver="$(netbird version 2>/dev/null | head -n1)" ;;
        esac
        sup=false; arch_supported && sup=true
        printf '{"ok":true,"backend":%s,"arch":%s,"osId":%s,"codename":%s,"platform":%s,"supported":%s,"installed":%s,"running":%s,"version":%s}\n' \
            "$(json_str "$BACKEND")" "$(json_str "$(arch)")" "$(json_str "$(os_id)")" "$(json_str "$(os_codename)")" \
            "$(json_str "$(platform)")" "$sup" "$inst" "$run" "$(json_str "$ver")"
        ;;
    install)
        ensure_dirs; do_install
        printf '%s\n' "$BACKEND" > "$ACTIVATED" 2>/dev/null || true
        chown_fpp
        printf '{"ok":true,"message":"Client installed.","backend":%s}\n' "$(json_str "$BACKEND")"
        ;;
    repair)
        ensure_dirs; do_install
        printf '%s\n' "$BACKEND" > "$ACTIVATED" 2>/dev/null || true
        chown_fpp
        printf '{"ok":true,"message":"Repair complete. If the player is not connected, click Connect to re-authorize."}\n'
        ;;
    up)
        case "$BACKEND" in tailscale|headscale) ts_up;; zerotier) zt_up;; netbird) nb_up;; esac
        printf '%s\n' "$BACKEND" > "$ACTIVATED" 2>/dev/null || true
        chown_fpp
        ;;
    down)
        case "$BACKEND" in tailscale|headscale) ts_down;; zerotier) zt_leave;; netbird) nb_down;; esac
        ;;
    logout)
        case "$BACKEND" in tailscale|headscale) ts_logout;; zerotier) zt_leave;; netbird) nb_down;; esac
        rm -f "$ACTIVATED" 2>/dev/null || true
        ;;
    status)
        case "$BACKEND" in tailscale|headscale) ts_status;; zerotier) zt_status;; netbird) nb_status;; esac
        ;;
    selfheal)
        # Run at boot by preStart.sh (as root) after an OS upgrade may have wiped
        # the client. Reinstalls what is missing and brings the daemon back up on
        # the persisted node identity. Only acts if the user activated a backend.
        require_root; ensure_dirs
        # Re-lay the root helper + sudoers first (idempotent) so the web UI works
        # after an OS upgrade - without re-running the installer from the hook.
        redeploy_privilege
        if [[ ! -f "$ACTIVATED" ]]; then
            log "selfheal[$BACKEND]: helper ensured; plugin not activated, no VPN to heal"
            printf '{"ok":true,"message":"Helper ensured; nothing else to heal."}\n'; exit 0
        fi
        heal_daemon="$(backend_daemon "$BACKEND")"
        if backend_installed "$BACKEND"; then
            log "selfheal[$BACKEND]: client present; ensuring state persisted and daemon running"
            persist_state "$BACKEND"
            daemon_start "$heal_daemon"
        else
            log "selfheal[$BACKEND]: client missing (post-OS-upgrade); waiting for network then reinstalling"
            wait_online || log "selfheal[$BACKEND]: network not ready; attempting reinstall anyway"
            do_install
        fi
        if [[ "$BACKEND" == "zerotier" && -n "$NETWORKID" ]]; then
            zerotier-cli join "$NETWORKID" >>"$LOG_FILE" 2>&1 || true
        fi
        chown_fpp
        log "selfheal[$BACKEND]: complete"
        printf '{"ok":true,"message":"Self-heal complete.","backend":%s}\n' "$(json_str "$BACKEND")"
        ;;
    depersist)
        # Restore relocated state to the system locations (used on uninstall).
        require_root
        depersist_state
        printf '{"ok":true,"message":"State restored to system locations."}\n'
        ;;
    *)
        die "unknown verb: ${VERB:-<none>}"
        ;;
esac
