#!/bin/bash
# Also run by every update. Installs no VPN client and connects nothing: that
# starts with the buttons on the plugin's page.
set -e
. "$(dirname "$(readlink -f "$0")")/common.sh"

mkdir -p "$DATA_DIR"
chown fpp:fpp "$DATA_DIR"
touch "$PLUGIN_LOG"
chown fpp:fpp "$PLUGIN_LOG"

# After an FPP OS upgrade, "Reinstall All Plugins" can come before the client is
# back. Does nothing unless the user had connected this player.
"$CTL" heal

echo "Installed. Open Status/Control > Remote Access to connect this player."
