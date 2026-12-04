<?php
// Install the official Tailscale client (adds the apt repo for this device's
// distro/arch, installs the package, enables tailscaled). POST-only.
require __DIR__ . '/_lib.php';
ts_require_post();
ts_send_json(ts_ctl_json(['install']));
