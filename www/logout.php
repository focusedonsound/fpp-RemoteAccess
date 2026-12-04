<?php
// Log the node out: removes this player from the tailnet. Reconnecting later
// needs a fresh authorization. POST-only.
require __DIR__ . '/_lib.php';
ts_require_post();
ts_send_json(ts_ctl_json(['logout']));
