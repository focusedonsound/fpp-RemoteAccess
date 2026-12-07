<?php
// Log the node out / remove this player from the selected network. Reconnecting
// later needs a fresh authorization (ZeroTier leaves the network). POST-only.
require __DIR__ . '/_lib.php';
ts_require_post();
$cfg     = ts_read_cfg();
$backend = ts_valid_backend($cfg['backend'] ?? 'tailscale');
$args    = ['logout', '--backend=' . $backend];
if ($backend === 'zerotier' && !empty($cfg['networkId'])) {
    $args[] = '--networkid=' . $cfg['networkId'];
}
ts_send_json(ts_ctl_json($args));
