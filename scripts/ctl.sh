#!/bin/bash
# Does the work behind the plugin's page. The page runs it with sudo; preStart.sh
# and fpp_install.sh run "heal". Every argument is checked here.
#
#   status <backend>                       state of a client, for the page
#   install <backend>                      install, or repair, the client
#   connect tailscale <name> [key]         sign in; "key" reads an auth key on stdin
#   connect zerotier <network id>
#   disconnect <backend>                   stop, but keep the sign-in
#   forget <backend>                       sign out, and delete the sign-in
#   heal                                   put back what an FPP OS upgrade removed
#
# Anything slow runs as a systemd unit (run_unit), so neither the page nor fppd
# waits for it, and it isn't stopped along with either of them.

. "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/common.sh"
set -uo pipefail

fail() { printf '%s\n' "$1"; exit 1; }

run_unit() {
    local unit="${REPO}-$1.service"; shift
    systemctl is-active --quiet "$unit" && return 1
    systemctl reset-failed "$unit" 2>/dev/null
    systemd-run --quiet --collect --no-block --unit="$unit" "$CTL" "$@"
}
job_running() { systemctl is-active --quiet "${REPO}-$1.service"; }

require_managed() {
    installed "$1" || fail "$(label "$1") isn't installed yet."
    managed "$1" || fail "$(label "$1") was already on this player, so this plugin leaves it alone."
}
require_no_job() { job_running job && fail "An install is still running. Try again when it has finished."; }

# --- status -----------------------------------------------------------------
lists_locked() { [[ "$(tail -n3 "${RUN_DIR}/apt.log" 2>/dev/null)" == *"Could not get lock /var/lib/apt/lists"* ]]; }

# How far an install is, from apt's own output.
install_step() {
    case "$(grep -oE '^(Hit|Get|Ign|Err|Unpacking|Setting up|Processing|E: Could not get lock)' "${RUN_DIR}/apt.log" 2>/dev/null | tail -n1)" in
        E:*) echo "Waiting for another install to finish" ;;
        Unpacking) echo "Unpacking" ;;
        "Setting up"|Processing) echo "Finishing" ;;
        *) echo "Downloading" ;;
    esac
}

# name=value lines, an empty line, then the client's own JSON.
cmd_status() {
    local b="$1"
    installed "$b" && echo installed=1
    managed "$b" && echo managed=1
    [ -d "${DATA_DIR}/identity/$b" ] && echo kept=1
    echo "active=$(active_backend)"
    job_running job && { echo job=1; echo "step=$(install_step)"; }
    job_running login && echo login=1
    echo "error=$(cat "$ERROR_FILE" 2>/dev/null)"
    echo
    managed "$b" && running "$b" || return 0
    if [ "$b" = tailscale ]; then
        timeout 5 tailscale status --json 2>/dev/null
    else
        printf '{"info":%s,"networks":%s}' \
            "$(timeout 5 zerotier-cli -j info 2>/dev/null || echo null)" \
            "$(timeout 5 zerotier-cli -j listnetworks 2>/dev/null || echo null)"
    fi
}

# --- install ----------------------------------------------------------------
apt_error() {
    if lists_locked; then
        echo "Another install is still running on this player. Try again when it has finished."
    elif grep -qiE 'not valid yet|certificate' "${RUN_DIR}/apt.log"; then
        echo "The download was refused. Check this player's date and time, then try again."
    elif grep -qiE 'could not resolve|temporary failure|connection (failed|timed out)|network is unreachable' "${RUN_DIR}/apt.log"; then
        echo "Couldn't reach $1. Check this player's internet connection."
    else
        echo "$(grep '^E:' "${RUN_DIR}/apt.log" | tail -n1)"
    fi
}

# apt's lock timeout doesn't cover its package lists, so while something else (FPP installing
# a plugin's packages, say) is refreshing them, "update" fails at once. Wait up to 10 minutes.
refresh_lists() {
    local end=$((SECONDS + 600))
    until "${APT[@]}" update >> "${RUN_DIR}/apt.log" 2>&1; do
        # Any other problem may be with a source that isn't ours; the install will tell.
        lists_locked || return 0
        [ "$SECONDS" -lt "$end" ] || return 1
        sleep 5
    done
}

install_client() {
    local b="$1" svc fresh=1 ok
    svc="$(service "$b")"
    if installed "$b"; then
        managed "$b" || { set_error "$(label "$b") was already on this player, so this plugin leaves it alone."; return 1; }
        fresh=
    elif grep -rlqs --exclude="${REPO}-*" "$(host "$b")" /etc/apt/sources.list.d; then
        # Two sources for one address with different keys make every apt run fail.
        set_error "Another package source for $(label "$b") is already set up in /etc/apt/sources.list.d. Remove it first."
        return 1
    fi

    rm -f "${RUN_DIR}/apt.log"
    write_source "$b"
    # Masked, a new client can't start (and contact its maker) before Connect.
    [ -n "$fresh" ] && systemctl mask "$svc" >/dev/null 2>&1
    refresh_lists &&
        "${APT[@]}" install -y --no-install-recommends ${fresh:---reinstall} "$(package "$b")" >> "${RUN_DIR}/apt.log" 2>&1
    ok=$?
    [ -n "$fresh" ] && systemctl unmask "$svc" >/dev/null 2>&1

    if [ "$ok" -ne 0 ]; then
        set_error "$(label "$b") couldn't be installed. $(apt_error "$(host "$b")")"
        installed "$b" || remove_source "$b"
        return 1
    fi
    [ -n "$fresh" ] && restore_identity "$b"
    if [ "$(active_backend)" = "$b" ]; then
        systemctl enable --now "$svc" >/dev/null 2>&1
    else
        systemctl disable --now "$svc" >/dev/null 2>&1
    fi
    clear_error
    log "$(label "$b") is installed"
}

# --- connect ----------------------------------------------------------------
ts_state() { timeout 5 tailscale status --json --peers=false 2>/dev/null | sed -n 's/^ *"BackendState": *"\([A-Za-z]*\)".*/\1/p'; }

login_tailscale() {
    local name="$1" key="${RUN_DIR}/authkey" out="${RUN_DIR}/login.out" state="" args=() i
    systemctl enable --now tailscaled >/dev/null 2>&1
    for i in $(seq 1 20); do
        state="$(ts_state)"
        [ -n "$state" ] && [ "$state" != NoState ] && break
        sleep 1
    done
    if [ -z "$state" ]; then
        set_error "Tailscale didn't start. Try Repair."
        return 1
    fi
    if [ "$state" != NeedsLogin ] && [ ! -f "$key" ]; then
        # Already signed in: only reconnect, so settings made elsewhere are kept.
        # With no internet it connects by itself later, so that's no failure.
        set_active tailscale
        tailscale set --hostname="$name" > "$out" 2>&1 && timeout 900 tailscale up >> "$out" 2>&1
    else
        [ -f "$key" ] && args=(--auth-key="file:$key")
        timeout 900 tailscale up --reset --hostname="$name" --accept-dns=false "${args[@]}" > "$out" 2>&1
    fi
    i=$?
    rm -f "$key"
    if [ "$i" -eq 124 ]; then
        set_error "Nobody approved this player within 15 minutes. Click Connect for a new link."
    elif [ "$i" -ne 0 ]; then
        set_error "Tailscale couldn't connect: $(grep -v '^[[:space:]]*$' "$out" | tail -n1)"
    else
        set_active tailscale
        save_identity tailscale
        clear_error
        log "Connected to Tailscale"
    fi
    rm -f "$out"
    return "$i"
}

login_zerotier() {
    local id="$1" n i
    set_active zerotier "$id"
    systemctl enable --now zerotier-one >/dev/null 2>&1
    for i in $(seq 1 20); do
        zerotier-cli info >/dev/null 2>&1 && break
        sleep 1
    done
    zerotier-cli listnetworks 2>/dev/null | awk 'NR > 1 {print $3}' | while read -r n; do
        [ "$n" = "${id,,}" ] || zerotier-cli leave "$n" >/dev/null 2>&1
    done
    if ! zerotier-cli join "$id" >/dev/null 2>&1; then
        set_error "ZeroTier didn't start. Try Repair."
        return 1
    fi
    sleep 2     # it writes the network's file just after answering
    save_identity zerotier
    clear_error
    log "Joined ZeroTier network $id"
}

cmd_connect() {
    local b="$1" value="$2" other
    require_managed "$b"
    require_no_job
    other="$(active_backend)"
    [ -z "$other" ] || [ "$other" = "$b" ] || fail "Disconnect $(label "$other") first."
    case "$b" in
        tailscale) [[ "$value" =~ ^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$ ]] || fail "Use letters, digits and hyphens in the name, up to 63 characters." ;;
        zerotier)  [[ "$value" =~ ^[0-9a-fA-F]{16}$ ]] || fail "A ZeroTier Network ID is 16 characters, 0-9 and a-f." ;;
    esac
    systemctl stop "${REPO}-login.service" 2>/dev/null
    rm -f "${RUN_DIR}/authkey"
    if [ "$b" = tailscale ] && [ "${3:-}" = key ]; then
        local key
        read -r key
        [[ "$key" =~ ^tskey-[A-Za-z0-9_-]+$ ]] || fail "That isn't a Tailscale auth key. They start with tskey-."
        (umask 077; printf '%s' "$key" > "${RUN_DIR}/authkey")
    fi
    clear_error
    run_unit login login "$b" "$value" || fail "Couldn't start. Try again."
}

# --- disconnect, forget -----------------------------------------------------
cmd_disconnect() {
    local b="$1"
    require_managed "$b"
    require_no_job
    systemctl stop "${REPO}-login.service" 2>/dev/null
    rm -f "${RUN_DIR}/authkey" "$ACTIVE"
    clear_error
    [ "$b" = tailscale ] && timeout 15 tailscale down >/dev/null 2>&1
    systemctl disable --now "$(service "$b")" >/dev/null 2>&1
    log "Disconnected from $(label "$b")"
}

# Signs out as far as the client can. Returns 1 if the network wasn't told.
sign_out() {
    local b="$1" n told=0
    systemctl start "$(service "$b")" 2>/dev/null
    if [ "$b" = tailscale ]; then
        timeout 20 tailscale logout >/dev/null 2>&1 || told=1
    else
        for n in $(zerotier-cli listnetworks 2>/dev/null | awk 'NR > 1 {print $3}'); do
            zerotier-cli leave "$n" >/dev/null 2>&1
        done
    fi
    systemctl disable --now "$(service "$b")" >/dev/null 2>&1
    rm -rf "$(var_dir "$b")"/{tailscaled.state,identity.public,identity.secret,networks.d} "${DATA_DIR}/identity/$b"
    return "$told"
}

cmd_forget() {
    local b="$1"
    require_managed "$b"
    require_no_job
    systemctl stop "${REPO}-login.service" 2>/dev/null
    rm -f "${RUN_DIR}/authkey" "$ACTIVE"
    clear_error
    sign_out "$b" || set_error "Signed out here, but Tailscale couldn't be told. Remove this player in its admin console too."
    log "Signed out of $(label "$b")"
}

# --- heal -------------------------------------------------------------------
# Runs at every FPP start while connected. An FPP OS upgrade removes the client
# and everything else outside media/, so put it back and reconnect.
do_heal() {
    local b wait=30
    b="$(active_backend)"
    if ! installed "$b"; then
        log "$(label "$b") is missing (an FPP OS upgrade removes it), reinstalling it"
        # On a player with no internet: try for as long as it takes, less and less often.
        until install_client "$b"; do
            sleep "$wait"
            wait=$(( wait < 900 ? wait * 2 : 1800 ))
        done
        [ "$b" = zerotier ] && login_zerotier "$(active_network)"
        return 0
    fi
    managed "$b" || return 0
    running "$b" || systemctl enable --now "$(service "$b")" >/dev/null 2>&1
    # Refresh the kept sign-in, but never replace a good one with a signed-out one.
    [ "$b" = zerotier ] || [ "$(ts_state)" = Running ] && save_identity "$b"
}

# Everything is read before anything runs: a Reinstall can delete this file meanwhile.
main() {
    local verb="${1:-}" b="${2:-}"
    [ "$(id -u)" -eq 0 ] || fail "Must run as root."
    make_run_dir
    if [ "$verb" = heal ]; then
        [ -n "$(active_backend)" ] && run_unit job do-heal
        return 0
    fi
    [ "$verb" = do-heal ] && { do_heal; return; }
    case "$b" in tailscale|zerotier) ;; *) fail "Unknown network." ;; esac
    case "$verb" in
        status)     cmd_status "$b" ;;
        install)    clear_error; run_unit job do-install "$b" || fail "An install is already running." ;;
        do-install) install_client "$b" ;;
        connect)    cmd_connect "$b" "${3:-}" "${4:-}" ;;
        login)      "login_$b" "$3" ;;
        disconnect) cmd_disconnect "$b" ;;
        forget)     cmd_forget "$b" ;;
        *)          fail "Unknown action." ;;
    esac
}
[ "${BASH_SOURCE[0]}" = "$0" ] && { main "$@"; exit; }
