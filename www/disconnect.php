<?php
// Disconnect from the tailnet (keeps the node's identity; reconnect without
// re-authorizing). POST-only.
require __DIR__ . '/_lib.php';
ts_require_post();
ts_send_json(ts_ctl_json(['down']));
