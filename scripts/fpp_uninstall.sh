#!/bin/bash
# Removes everything this plugin added, and signs this player out. Safe to run twice.
# On a Reinstall the client goes too, but the settings and the kept sign-in stay.
. "$(dirname "$(readlink -f "$0")")/ctl.sh"
set +u

reinstall=
[ "${FPP_PLUGIN_REINSTALL:-0}" = "1" ] && reinstall=1

# What else on this player uses this Tailscale. Must run before it's stopped.
tailscale_used_by() {
    [ -d "${PLUGINDIR}/fpp-tailscale" ] && { echo "the plugin fpp-tailscale"; return; }
    running tailscale || return
    grep -qE '"(TCP|Web|AllowFunnel|Services|Foreground)"' <<< "$(timeout 5 tailscale serve status --json 2>/dev/null)" &&
        echo "a Tailscale Serve or Funnel link"
}

stop_jobs

kept=
for b in $BACKENDS; do
    # The pin file marks the client as this plugin's. No pin, not ours.
    if [ -f "$(pin_file "$b")" ]; then
        user=
        [ "$b" = tailscale ] && user="$(tailscale_used_by)"
        [ -n "$reinstall" ] && ready "$b" && refresh_identity "$b"
        if [ -n "$user" ] && installed "$b"; then
            echo "$(label "$b") and its package source stay installed, because $user uses it. It's still signed in."
            unmask "$b"
            kept=1
            continue
        fi
        echo "Removing $(label "$b")..."
        if [ -z "$reinstall" ]; then
            sign_out "$b" || echo "$(label "$b") couldn't be told. Remove this player in its admin console too."
        fi
        systemctl disable --now "$(service "$b")" >/dev/null 2>&1
        repair_dpkg
        "${APT[@]}" purge -y "$(package "$b")" ||
            dpkg --purge --force-remove-reinstreq "$(package "$b")"
        if ! gone "$b"; then
            # The package's own script starts it again when a removal fails.
            systemctl disable --now "$(service "$b")" >/dev/null 2>&1
            # The pin stays, so that this can be tried again.
            echo "$(package "$b") couldn't be removed. It's stopped. To try again, install this plugin and uninstall it."
            [ -n "$reinstall" ] && unfinished "$b" && restore_identity "$b"
            unmask "$b"
            kept=1
            continue
        fi
        rm -rf "$(var_dir "$b")" "/var/cache/$(package "$b")" /var/cache/apt/archives/"$(package "$b")"_*.deb
        unmask "$b"
    fi
    remove_source "$b"
done

rm -rf "$RUN_DIR"
if [ -n "$reinstall" ]; then
    log "Removed for a Reinstall"
    [ -z "$kept" ] && echo "The VPN is off. The settings and sign-in are kept: click Connect afterwards, or restart FPP."
    exit 0
fi
rm -rf "$DATA_DIR"
rm -f "${CFGDIR}/plugin.${REPO}"
log "Uninstalled"
[ -z "$kept" ] && echo "Removed."
exit 0
