<?php
// Install the selected backend's client (adds its apt repo for this device's
// distro/arch, installs the package, enables the daemon). POST-only.
require __DIR__ . '/_lib.php';
ts_require_post();

$cfg     = ts_read_cfg();
$backend = ts_valid_backend($_POST['backend'] ?? ($cfg['backend'] ?? 'tailscale'));

// Remember the chosen backend so status/detect follow it afterwards.
$cfg['backend'] = $backend;
ts_write_cfg($cfg);

ts_send_json(ts_ctl_json(['install', '--backend=' . $backend]));
