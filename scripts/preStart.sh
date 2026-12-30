#!/bin/bash
# FPP waits for this at every start, so it only hands over to a systemd unit.
. "$(dirname "$(readlink -f "$0")")/common.sh"

[ -f "$ACTIVE" ] && "$CTL" heal
exit 0
