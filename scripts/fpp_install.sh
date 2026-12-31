#!/bin/bash
# Also run by every update. Connects nothing: that starts with the buttons on the
# plugin's page. An update leaves a running connection alone.
set -e
. "$(dirname "$(readlink -f "$0")")/common.sh"

mkdir -p "$DATA_DIR"
chown fpp:fpp "$DATA_DIR"
touch "$PLUGIN_LOG"
chown fpp:fpp "$PLUGIN_LOG"

# After a Reinstall, puts back the client the user had connected, in the background
# and stopped. Connect, or the next FPP start, connects it again.
"$CTL" restore

echo "Installed. Open Status/Control > Remote Access to connect this player."
