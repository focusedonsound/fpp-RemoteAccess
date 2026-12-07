<?php
// Repair the install after a major FPP OS upgrade (re-adds the repo, reinstalls
// the package, re-enables the daemon) for the selected network. Node identity is
// left untouched. POST-only.
require __DIR__ . '/_lib.php';
ts_require_post();
$cfg     = ts_read_cfg();
$backend = ts_valid_backend($cfg['backend'] ?? 'tailscale');
ts_send_json(ts_ctl_json(['repair', '--backend=' . $backend]));
