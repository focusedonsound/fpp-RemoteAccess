<?php
// Disconnect this player from the selected network (keeps the node's identity
// where the client supports it; reconnect without re-authorizing). POST-only.
require __DIR__ . '/_lib.php';
ts_require_post();
$cfg     = ts_read_cfg();
$backend = ts_valid_backend($cfg['backend'] ?? 'tailscale');
$args    = ['down', '--backend=' . $backend];
if ($backend === 'zerotier' && !empty($cfg['networkId'])) {
    $args[] = '--networkid=' . $cfg['networkId'];
}
ts_send_json(ts_ctl_json($args));
