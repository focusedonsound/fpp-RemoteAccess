#!/bin/bash
# Shared by the plugin's scripts, which all run as root. Source it.
#
# How it fits together:
# - The VPN client (Tailscale or ZeroTier) is installed from its maker's apt
#   source when the user clicks Install, never by fpp_install.sh.
# - The apt pin file is what marks a client as installed by this plugin. A client
#   that is here without it belongs to someone else, and is never touched.
# - The client keeps its own state in /var/lib. The plugin keeps a copy of the
#   sign-in in plugindata/, which survives an FPP OS upgrade and a Reinstall.
# - ACTIVE holds the network the user connected. It's what heal acts on.

export FPPDIR="${FPPDIR:-/opt/fpp}"
. "${FPPDIR}/scripts/common"

REPO="fpp-RemoteAccess"
PLUGIN_DIR="${PLUGINDIR}/${REPO}"
CTL="${PLUGIN_DIR}/scripts/ctl.sh"
DATA_DIR="${MEDIADIR}/plugindata/${REPO}"
ACTIVE="${DATA_DIR}/active"
RUN_DIR="/dev/shm/${REPO}"
ERROR_FILE="${RUN_DIR}/error"
PLUGIN_LOG="${LOGDIR}/plugin-${REPO}.log"
BACKENDS="tailscale zerotier"

# A clean-up on a player that has no internet mustn't wait for apt's defaults.
APT=(apt-get -o DPkg::Lock::Timeout=120 -o Acquire::http::Timeout=20 -o Acquire::https::Timeout=20)
export DEBIAN_FRONTEND=noninteractive
# The scripts read apt's messages, so they must be in English.
export LC_ALL=C.UTF-8

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> "$PLUGIN_LOG"; }

# The error the page shows. One line, no sign-in links.
set_error() {
    local text
    text="$(printf '%s' "$1" | tr '\n\t' '  ' | sed -E 's#https?://[^ ]+#(link)#g' | cut -c1-300)"
    # The same failure again (heal retrying) isn't worth another log line.
    [ "$text" = "$(cat "$ERROR_FILE" 2>/dev/null)" ] || log "Error: $text"
    printf '%s' "$text" > "$ERROR_FILE"
}
clear_error() { rm -f "$ERROR_FILE"; }

make_run_dir() { install -d -o root -g root -m 0700 "$RUN_DIR"; }

# --- per-backend facts ------------------------------------------------------
label()   { case "$1" in tailscale) echo Tailscale ;; zerotier) echo ZeroTier ;; esac; }
package() { case "$1" in tailscale) echo tailscale ;; zerotier) echo zerotier-one ;; esac; }
service() { case "$1" in tailscale) echo tailscaled ;; zerotier) echo zerotier-one ;; esac; }
host()    { case "$1" in tailscale) echo pkgs.tailscale.com ;; zerotier) echo download.zerotier.com ;; esac; }
var_dir() { case "$1" in tailscale) echo /var/lib/tailscale ;; zerotier) echo /var/lib/zerotier-one ;; esac; }
command_of() { case "$1" in tailscale) echo tailscale ;; zerotier) echo zerotier-cli ;; esac; }

list_file()   { echo "/etc/apt/sources.list.d/${REPO}-$1.list"; }
key_file()    { echo "/etc/apt/keyrings/${REPO}-$1.gpg"; }
pin_file()    { echo "/etc/apt/preferences.d/${REPO}-$1.pref"; }
dropin_file() { echo "/etc/systemd/system/$(service "$1").service.d/${REPO}.conf"; }

installed() { command -v "$(command_of "$1")" >/dev/null 2>&1; }
managed()   { installed "$1" && [ -f "$(pin_file "$1")" ]; }
running()   { systemctl is-active --quiet "$(service "$1")"; }

# Prints the network the user connected, or nothing. The file is owned by fpp (FPP gives it
# all of media/ at every boot), so its content is checked every time.
active_backend() {
    local b
    read -r b _ 2>/dev/null < "$ACTIVE" || return 0
    case "$b" in tailscale|zerotier) ;; *) return 0 ;; esac
    # Someone else's client was installed since (after an OS upgrade, say).
    installed "$b" && ! managed "$b" && return 0
    echo "$b"
}
active_network() {
    local n
    read -r _ n 2>/dev/null < "$ACTIVE" || return 0
    [[ "$n" =~ ^[0-9a-fA-F]{16}$ ]] && echo "$n"
}
set_active() { mkdir -p "$DATA_DIR"; echo "$*" > "$ACTIVE"; }

# --- the kept copy of the sign-in -------------------------------------------
# The files that make this player the same device again on a fresh install.
identity_files() {
    case "$1" in
        tailscale) echo tailscaled.state ;;
        zerotier)  echo identity.public; echo identity.secret
                   (cd "$(var_dir zerotier)" 2>/dev/null && ls networks.d/*.conf 2>/dev/null) ;;
    esac
}

save_identity() {
    local b="$1" from to f
    from="$(var_dir "$b")"; to="${DATA_DIR}/identity/$b"
    ( umask 077
      mkdir -p "$to"
      identity_files "$b" | while read -r f; do
          [ -s "$from/$f" ] || continue
          cmp -s "$from/$f" "$to/$f" && continue
          mkdir -p "$(dirname "$to/$f")"
          cp "$from/$f" "$to/$f.tmp" && mv "$to/$f.tmp" "$to/$f"
      done
      # ZeroTier networks that were left since.
      for f in "$to"/networks.d/*.conf; do
          [ -e "$f" ] && [ ! -e "$from/networks.d/$(basename "$f")" ] && rm -f "$f"
      done )
    # A FAT-formatted media drive can't protect the key, so don't keep it there.
    if [ -n "$(find "${DATA_DIR}/identity" -type f -perm /077 2>/dev/null | head -n1)" ]; then
        rm -rf "${DATA_DIR}/identity"
        log "The media drive can't keep files private, so the sign-in isn't kept for OS upgrades"
    fi
}

# Puts the copy back. The service must be stopped.
restore_identity() {
    local b="$1" from to
    from="${DATA_DIR}/identity/$b"; to="$(var_dir "$b")"
    [ -d "$from" ] || return 0
    mkdir -p "$to"
    cp -r "$from/." "$to/"
    chown -R --reference="$to" "$to"
    log "Put back this player's $(label "$b") sign-in"
}

# --- installing and removing a client ---------------------------------------
write_source() {
    local b="$1" os codename url
    os="$(. /etc/os-release; echo "$ID")"
    codename="$(. /etc/os-release; echo "${VERSION_CODENAME:-}")"
    if [ "$b" = tailscale ]; then
        case "$os" in raspbian|ubuntu) ;; *) os=debian ;; esac
        url="https://pkgs.tailscale.com/stable/$os $codename main"
    else
        url="https://download.zerotier.com/debian/$codename $codename main"
    fi
    mkdir -p /etc/apt/keyrings "$(dirname "$(dropin_file "$b")")"
    install -m 0644 "${PLUGIN_DIR}/apt/$b.gpg" "$(key_file "$b")"
    echo "deb [signed-by=$(key_file "$b")] $url" > "$(list_file "$b")"
    # The source may only ever supply this one package.
    cat > "$(pin_file "$b")" <<EOF
Package: *
Pin: origin $(host "$b")
Pin-Priority: -1

Package: $(package "$b")
Pin: origin $(host "$b")
Pin-Priority: 500
EOF
    if [ "$b" = tailscale ]; then
        # Turns off the client's log upload to Tailscale.
        printf '[Service]\nEnvironment=TS_NO_LOGS_NO_SUPPORT=true\n' > "$(dropin_file "$b")"
        systemctl daemon-reload
    fi
}

remove_source() {
    local b="$1"
    rm -f "$(list_file "$b")" "$(key_file "$b")" "$(pin_file "$b")" "$(dropin_file "$b")" \
        /var/lib/apt/lists/"$(host "$b")"_*
    rmdir "$(dirname "$(dropin_file "$b")")" 2>/dev/null
    systemctl daemon-reload
}

stop_jobs() {
    systemctl stop "${REPO}-login.service" "${REPO}-job.service" 2>/dev/null
    rm -f "${RUN_DIR}/authkey"
}
