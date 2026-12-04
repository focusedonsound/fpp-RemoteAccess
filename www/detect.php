<?php
// Read-only platform/arch/distro + install-status detection for the UI.
require __DIR__ . '/_lib.php';
header('Content-Type: application/json');

// ts_detect.sh is read-only and runs fine as the fpp web user.
$script = dirname(__DIR__) . '/scripts/ts_detect.sh';
if (is_file($script)) {
    $out = []; $rc = 1;
    exec('bash ' . escapeshellarg($script) . ' 2>/dev/null', $out, $rc);
    $j = json_decode(trim(implode("\n", $out)), true);
    if (is_array($j)) { echo json_encode($j); exit; }
}
// Fallback via the privileged path if the helper could not run.
echo json_encode(ts_ctl_json(['detect']));
