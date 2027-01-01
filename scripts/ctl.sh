#!/bin/bash
# Does the work behind the plugin's page. The page runs it with sudo; preStart.sh
# runs "heal" and fpp_install.sh "restore". Every argument is checked here.
#
#   status <backend>                       state of a client, for the page
#   install <backend>                      install, or repair, the client
#   connect tailscale <name> [key]         sign in; "key" reads an auth key on stdin
#   connect zerotier <network id>
#   disconnect <backend>                   stop, but keep the sign-in
#   cancel <backend>                       stop waiting: for a sign-in, or for an install
#   forget <backend>                       sign out, and delete the sign-in
#   heal                                   put back what an FPP OS upgrade removed, and reconnect
#   restore                                put it back, without connecting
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
    unfinished "$1" && fail "Installing $(label "$1") didn't finish. Click Install."
    return 0
}
require_no_job() { job_running job && fail "An install is still running. Try again when it has finished."; return 0; }

# Stops a job that's only waiting. Returns 1 if it's running apt.
stop_waiting_job() {
    lock_apt -w 2 || { unlock_apt; return 1; }
    systemctl stop "${REPO}-job.service" 2>/dev/null
    rm -f "$WAITING"
    unlock_apt
}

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
    # One whose install didn't finish counts as not installed: Install finishes it.
    installed "$b" && ! unfinished "$b" && echo installed=1
    managed "$b" && echo managed=1
    has_identity "$b" && echo kept=1
    echo "active=$(active_backend)"
    job_running job && { echo job=1; echo "step=$(install_step)"; echo "waiting=$(cat "$WAITING" 2>/dev/null)"; }
    job_running login && echo login=1
    echo "error=$(cat "${RUN_DIR}/error-$b" 2>/dev/null)"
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
    local end=$((SECONDS + 600)) ok
    while true; do
        lock_apt
        "${APT[@]}" update >> "${RUN_DIR}/apt.log" 2>&1; ok=$?
        unlock_apt
        # Any other problem may be with a source that isn't ours; the install will tell.
        [ "$ok" -eq 0 ] || ! lists_locked && return 0
        [ "$SECONDS" -lt "$end" ] || return 1
        echo lock > "$WAITING"
        sleep 5
        rm -f "$WAITING"
    done
}

# Installs or repairs a client, and finishes an install that was cut short. "stopped"
# leaves it stopped, even if the user had connected it.
install_client() {
    local b="$1" stopped="${2:-}" svc fresh=1 again=() ok
    svc="$(service "$b")"
    if installed "$b"; then
        managed "$b" || { set_error "$b" "$(label "$b") was already on this player, so this plugin leaves it alone."; return 1; }
        unfinished "$b" || fresh=
    elif grep -rlqs --exclude="${REPO}-*" "$(host "$b")" /etc/apt/sources.list.d; then
        # Two sources for one address with different keys make every apt run fail.
        set_error "$b" "Another package source for $(label "$b") is already set up in /etc/apt/sources.list.d. Remove it first."
        return 1
    fi

    rm -f "${RUN_DIR}/apt.log"
    write_source "$b"
    refresh_lists; ok=$?
    lock_apt
    if [ "$ok" -eq 0 ]; then
        # Masked, a new client can't start (and contact its maker) before Connect.
        [ -n "$fresh" ] && { systemctl mask "$svc" >/dev/null 2>&1; sync; }
        repair_dpkg >> "${RUN_DIR}/apt.log"
        gone "$b" || again=(--reinstall)
        "${APT[@]}" install -y --no-install-recommends "${again[@]}" "$(package "$b")" >> "${RUN_DIR}/apt.log" 2>&1
        ok=$?
    fi
    if [ "$ok" -ne 0 ]; then
        set_error "$b" "$(label "$b") couldn't be installed. $(apt_error "$(host "$b")")"
        # If part of it is here, the mask and the pin stay, for the next try.
        gone "$b" && { unmask "$b"; remove_source "$b"; }
        unlock_apt
        return 1
    fi
    if [ -n "$fresh" ]; then
        restore_identity "$b"
        sync
        unmask "$b"
    fi
    if [ -z "$stopped" ] && [ "$(active_backend)" = "$b" ]; then
        systemctl enable --now "$svc" >/dev/null 2>&1
    else
        systemctl disable --now "$svc" >/dev/null 2>&1
    fi
    clear_error "$b"
    unlock_apt
    log "$(label "$b") is installed"
}

cmd_install() {
    local b="$1" job
    job=(do-install "$b")
    # "Try again now": the waiting job starts over.
    [ -f "$WAITING" ] && stop_waiting_job
    [ "$(active_backend)" = "$b" ] && needs_install "$b" && job=(do-heal)
    clear_error "$b"
    run_unit job "${job[@]}" || fail "An install is already running."
}

# --- connect ----------------------------------------------------------------
ts_state() { timeout 5 tailscale status --json --peers=false 2>/dev/null | sed -n 's/^ *"BackendState": *"\([A-Za-z]*\)".*/\1/p'; }

# A new sign-in that isn't approved ends with the client stopped, which also ends its
# link. It's enabled at boot only once it's signed in.
login_tailscale() {
    local name="$1" key="${RUN_DIR}/authkey" out="${RUN_DIR}/login.out" state="" args=() rc=0 i
    systemctl start tailscaled >/dev/null 2>&1
    for i in $(seq 1 20); do
        state="$(ts_state)"
        [ -n "$state" ] && [ "$state" != NoState ] && break
        sleep 1
    done
    if [ -z "$state" ]; then
        [ "$(active_backend)" = tailscale ] || systemctl disable --now tailscaled >/dev/null 2>&1
        set_error tailscale "Tailscale didn't start. Try Repair."
        return 1
    fi
    if [ "$state" != NeedsLogin ] && [ ! -f "$key" ]; then
        # Already signed in: only reconnect, so settings made elsewhere are kept.
        # With no internet it connects by itself later, so don't wait for that.
        tailscale set --hostname="$name" > "$out" 2>&1 && timeout 30 tailscale up >> "$out" 2>&1
        rc=$?
        state="$(ts_state)"
        [ "$rc" -eq 124 ] && [ "$state" != NeedsLogin ] && rc=0
    fi
    if [ "$state" = NeedsLogin ] || [ -f "$key" ]; then
        [ -f "$key" ] && args=(--auth-key="file:$key")
        timeout 900 tailscale up --reset --hostname="$name" --accept-dns=false "${args[@]}" > "$out" 2>&1
        rc=$?
        state="$(ts_state)"
        # Signed in, but waiting for the internet or for an admin's approval.
        [ "$rc" -eq 124 ] && case "$state" in Running|Starting|NeedsMachineAuth) rc=0 ;; esac
    fi
    rm -f "$key"
    if [ "$rc" -eq 0 ]; then
        set_active tailscale
        systemctl enable tailscaled >/dev/null 2>&1
        save_identity tailscale
        clear_error tailscale
        log "Tailscale is set up"
    else
        case "$state" in
            Running|Starting|NeedsMachineAuth) ;;       # an earlier sign-in still works
            *) systemctl disable --now tailscaled >/dev/null 2>&1 ;;
        esac
        if [ "$rc" -ne 124 ]; then
            set_error tailscale "Tailscale couldn't connect: $(grep -v '^[[:space:]]*$' "$out" | tail -n1)"
        elif grep -q 'https://' "$out"; then
            set_error tailscale "Nobody approved this player within 15 minutes. Click Connect for a new link."
        else
            set_error tailscale "Couldn't reach Tailscale. Check this player's internet connection, then click Connect."
        fi
    fi
    rm -f "$out"
    return "$rc"
}

login_zerotier() {
    local id="$1" n i
    systemctl start zerotier-one >/dev/null 2>&1
    for i in $(seq 1 20); do
        zerotier-cli info >/dev/null 2>&1 && break
        sleep 1
    done
    if ! zerotier-cli join "$id" >/dev/null 2>&1; then
        [ "$(active_backend)" = zerotier ] || systemctl disable --now zerotier-one >/dev/null 2>&1
        set_error zerotier "ZeroTier didn't start. Try Repair."
        return 1
    fi
    set_active zerotier "$id"
    systemctl enable zerotier-one >/dev/null 2>&1
    zerotier-cli listnetworks 2>/dev/null | awk 'NR > 1 {print $3}' | while read -r n; do
        [ "$n" = "${id,,}" ] || zerotier-cli leave "$n" >/dev/null 2>&1
    done
    sleep 2     # it writes the network's file just after answering
    save_identity zerotier
    clear_error zerotier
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
    clear_error "$b"
    run_unit login login "$b" "$value" || fail "Couldn't start. Try again."
}

# --- disconnect, cancel, forget ---------------------------------------------
# Also ends a sign-in that isn't approved yet, or a reinstall that's waiting.
cmd_disconnect() {
    local b="$1"
    [ "$(active_backend)" = "$b" ] || job_running job || require_managed "$b"
    systemctl stop "${REPO}-login.service" 2>/dev/null
    rm -f "${RUN_DIR}/authkey"
    own_data && rm -f "$ACTIVE"
    clear_error "$b"
    # A job that can't be stopped now leaves the client stopped when it's done.
    if ready "$b" && stop_waiting_job; then
        [ "$b" = tailscale ] && timeout 15 tailscale down >/dev/null 2>&1
        systemctl disable --now "$(service "$b")" >/dev/null 2>&1
    elif ! ready "$b"; then
        stop_waiting_job
    fi
    log "Disconnected from $(label "$b")"
}

# The page's Cancel. What's being cancelled can have just ended, or be a Repair of a
# client that works, so this only disconnects if nothing is connected yet.
cmd_cancel() {
    local b="$1"
    if job_running job && ready "$b"; then
        stop_waiting_job || fail "It's too late to cancel: $(label "$b") is being installed now."
        clear_error "$b"
        log "Cancelled the repair of $(label "$b")"
    elif job_running job || job_running login; then
        cmd_disconnect "$b"
    fi
}

# Signs out as far as the client can. Returns 1 if the network wasn't told.
sign_out() {
    local b="$1" n told=0
    if ready "$b"; then
        systemctl start "$(service "$b")" 2>/dev/null
        if [ "$b" = tailscale ]; then
            timeout 20 tailscale logout >/dev/null 2>&1 || told=1
        else
            for n in $(zerotier-cli listnetworks 2>/dev/null | awk 'NR > 1 {print $3}'); do
                zerotier-cli leave "$n" >/dev/null 2>&1
            done
        fi
        systemctl disable --now "$(service "$b")" >/dev/null 2>&1
    elif has_identity "$b"; then
        told=1
    fi
    rm -rf "$(var_dir "$b")"/{tailscaled.state,identity.public,identity.secret,networks.d} "${DATA_DIR}/identity/$b"
    return "$told"
}

cmd_forget() {
    local b="$1"
    # The kept sign-in can be deleted while the client is missing or incomplete, too.
    if ! has_identity "$b" || { installed "$b" && ! unfinished "$b"; }; then require_managed "$b"; fi
    require_no_job
    systemctl stop "${REPO}-login.service" 2>/dev/null
    rm -f "${RUN_DIR}/authkey"
    [ "$(active_backend)" = "$b" ] && rm -f "$ACTIVE"
    clear_error "$b"
    sign_out "$b" || set_error "$b" "Signed out here, but $(label "$b") couldn't be told. Remove this player in its admin console too."
    log "Signed out of $(label "$b")"
}

# --- heal, restore ----------------------------------------------------------
# Keeps the copy current, but never replaces a good one with a signed-out one.
refresh_identity() {
    running "$1" || return 0
    if [ "$1" = zerotier ] || [ "$(ts_state)" = Running ]; then save_identity "$1"; fi
}
needs_install() { ! ready "$1" || package_broken "$1"; }

# Runs at every FPP start while connected. An FPP OS upgrade removes the client and
# everything else outside media/, so put it back and reconnect.
do_heal() {
    local b wait=30
    rm -f "$RECONNECT"
    b="$(active_backend)"
    [ -n "$b" ] || return 0
    if needs_install "$b"; then
        log "$(label "$b") is missing or incomplete (an FPP OS upgrade removes it), reinstalling it"
        # On a player with no internet: try for as long as it takes, less and less often.
        until install_client "$b"; do
            # The user cancelled, or someone else's client was installed meanwhile.
            [ "$(active_backend)" = "$b" ] || { clear_error "$b"; return 0; }
            echo "retry $(($(date +%s) + wait))" > "$WAITING"
            sleep "$wait"
            rm -f "$WAITING"
            wait=$(( wait < 900 ? wait * 2 : 1800 ))
        done
        [ "$(active_backend)" = zerotier ] && login_zerotier "$(active_network)"
        return 0
    fi
    running "$b" || systemctl enable --now "$(service "$b")" >/dev/null 2>&1
    refresh_identity "$b"
}

# For fpp_install.sh, which may not connect anything: after a Reinstall, puts the
# client and its sign-in back, stopped. Connect or the next FPP start does the rest.
cmd_restore() {
    local b
    # 0.7.2 and older didn't note whose data it is. With the client here, it's ours.
    if [ ! -f "$MACHINE" ] && read -r b _ 2>/dev/null < "$ACTIVE"; then
        case "$b" in tailscale|zerotier) ready "$b" && this_machine > "$MACHINE" ;; esac
    fi
    # An uninstall left Tailscale for something else that uses it, still connected.
    [ -f "$ACTIVE" ] || { ready tailscale && running tailscale && [ "$(ts_state)" = Running ] && set_active tailscale; }
    b="$(active_backend)"
    [ -n "$b" ] || return 0
    rm -f "$RECONNECT"
    if needs_install "$b"; then run_unit job do-restore; else refresh_identity "$b"; fi
}

do_restore() {
    local b
    b="$(active_backend)"
    [ -n "$b" ] && install_client "$b" stopped
    # Must stay last: see cmd_heal.
    if [ -f "$RECONNECT" ]; then do_heal; fi
}

# If a job is running, it may be do_restore, which leaves the client stopped. The note
# makes it connect. If it was past looking for the note, it ends at once, so try again.
cmd_heal() {
    local i
    [ -n "$(active_backend)" ] || return 0
    [ -f "$WAITING" ] && stop_waiting_job
    run_unit job do-heal && return 0
    touch "$RECONNECT"
    for i in 1 2 3; do
        sleep 1
        run_unit job do-heal && return 0
    done
    return 0
}

# Everything is read before anything runs: a Reinstall can delete this file meanwhile.
main() {
    local verb="${1:-}" b="${2:-}"
    [ "$(id -u)" -eq 0 ] || fail "Must run as root."
    make_run_dir
    case "$verb" in
        heal)       cmd_heal; return 0 ;;
        do-heal)    do_heal; return ;;
        restore)    cmd_restore; return 0 ;;
        do-restore) do_restore; return ;;
    esac
    case "$b" in tailscale|zerotier) ;; *) fail "Unknown network." ;; esac
    case "$verb" in
        status)     cmd_status "$b" ;;
        install)    cmd_install "$b" ;;
        do-install) install_client "$b" ;;
        connect)    cmd_connect "$b" "${3:-}" "${4:-}" ;;
        login)      "login_$b" "$3" ;;
        disconnect) cmd_disconnect "$b" ;;
        cancel)     cmd_cancel "$b" ;;
        forget)     cmd_forget "$b" ;;
        *)          fail "Unknown action." ;;
    esac
}
[ "${BASH_SOURCE[0]}" = "$0" ] && { main "$@"; exit; }
