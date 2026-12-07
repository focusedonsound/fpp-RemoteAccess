<?php
// Read-only platform/arch + per-backend install status for the UI, via the
// control script so every backend is detected the same way. Backend from
// ?backend= (the UI's selector) or saved config.
require __DIR__ . '/_lib.php';
header('Content-Type: application/json');

$cfg     = ts_read_cfg();
$backend = ts_valid_backend($_GET['backend'] ?? ($cfg['backend'] ?? 'tailscale'));

echo json_encode(ts_ctl_json(['detect', '--backend=' . $backend]));
