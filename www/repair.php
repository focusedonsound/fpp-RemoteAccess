<?php
// Repair the install after a major FPP OS upgrade (re-adds the repo, reinstalls
// the package, re-enables tailscaled). Node identity is left untouched. POST-only.
require __DIR__ . '/_lib.php';
ts_require_post();
ts_send_json(ts_ctl_json(['repair']));
