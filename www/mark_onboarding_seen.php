<?php
// Remember that the operator has seen the setup walkthrough, so it doesn't
// auto-open every visit. POST-only; it still stays reachable from the header
// "Setup guide" button. Writing a UI preference (not a show-affecting action),
// but POST-gated for consistency with the other endpoints.
require __DIR__ . '/_lib.php';
ts_require_post();
$cfg = ts_read_cfg();
if (!isset($cfg['ui']) || !is_array($cfg['ui'])) $cfg['ui'] = [];
$cfg['ui']['onboardingSeen'] = true;
ts_write_cfg($cfg);
ts_send_json(['ok' => true]);
