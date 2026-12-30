#!/bin/bash
# Removes everything this plugin added, and signs this player out. Safe to run twice.
. "$(dirname "$(readlink -f "$0")")/ctl.sh"
set +u

stop_jobs

# On a Reinstall fpp_install.sh runs next, so the connection is left alone: it may
# be how the user is reaching this player.
if [ "${FPP_PLUGIN_REINSTALL:-0}" = "1" ]; then
    b="$(active_backend)"
    [ -n "$b" ] && managed "$b" && save_identity "$b"
    echo "Reinstall: the VPN connection and settings are kept."
    exit 0
fi

for b in $BACKENDS; do
    if managed "$b"; then
        echo "Removing $(label "$b")..."
        sign_out "$b" || echo "Tailscale couldn't be told. Remove this player in its admin console too."
        "${APT[@]}" purge -y "$(package "$b")" || echo "apt couldn't remove $(package "$b"). It's stopped and signed out."
        rm -rf "$(var_dir "$b")" "/var/cache/$(package "$b")" /var/cache/apt/archives/"$(package "$b")"_*.deb
    fi
    # Also when an OS upgrade already took the client. Never touches a client
    # that this plugin didn't install.
    remove_source "$b"
done

rm -rf "$DATA_DIR" "$RUN_DIR"
rm -f "${CFGDIR}/plugin.${REPO}"
log "Uninstalled"
echo "Removed."
exit 0
