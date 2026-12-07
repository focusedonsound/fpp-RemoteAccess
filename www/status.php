<?php
// Live status for the UI, normalized across all backends by the control script:
//   { installed, running, state (connected|needs-auth|joining|disconnected|unknown),
//     ip, name, nodeId, authUrl, joinHint, peers:[{name,ip,os,online}] }
// Backend comes from ?backend= (the UI's selector) or the saved config.
require __DIR__ . '/_lib.php';
header('Content-Type: application/json');

$cfg     = ts_read_cfg();
$backend = ts_valid_backend($_GET['backend'] ?? ($cfg['backend'] ?? 'tailscale'));

$args = ['status', '--backend=' . $backend];
if ($backend === 'zerotier' && !empty($cfg['networkId'])) {
    $args[] = '--networkid=' . $cfg['networkId'];
}

echo json_encode(ts_ctl_json($args));
