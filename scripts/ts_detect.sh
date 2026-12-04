#!/bin/bash
# Print platform/arch/distro + Tailscale install status as JSON.
# Read-only, no root required (safe to run as the fpp web user).
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=./ts_lib.sh
source "${HERE}/ts_lib.sh"
ts_detect_json
