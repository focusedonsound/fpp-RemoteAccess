<?php
// Connect this player to the tailnet. Two paths:
//   - interactive (default): starts `tailscale up`; the page then polls status
//     for the login URL / QR and waits for authorization.
//   - pre-auth key (advanced): authenticates non-interactively. The key is
//     written to a mode-600 file in the plugin state dir, used ONCE by the root
//     control script, and shredded immediately - never persisted in config.
// POST-only.
require __DIR__ . '/_lib.php';
ts_require_post();

$hostname = trim((string)($_POST['hostname'] ?? ''));
$authkey  = trim((string)($_POST['authkey'] ?? ''));

// Validate / default the hostname (Tailscale label rules).
if ($hostname !== '') {
    if (!preg_match('/^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$/', $hostname)) {
        ts_send_json(['ok' => false, 'message' => 'Invalid node name. Use letters, digits and hyphens (up to 63 characters).']);
    }
} else {
    $cfg = ts_read_cfg();
    $hostname = $cfg['hostname'] ?? 'fpp-player';
}

// Persist the chosen hostname (not a secret).
$cfg = ts_read_cfg();
$cfg['hostname'] = $hostname;
ts_write_cfg($cfg);

$args = ['up', '--hostname=' . $hostname];

if ($authkey !== '') {
    if (!preg_match('/^tskey-[A-Za-z0-9._-]+$/', $authkey)) {
        ts_send_json(['ok' => false, 'message' => 'That does not look like a Tailscale auth key (they start with "tskey-").']);
    }
    $dir = ts_state();
    @mkdir($dir, 0700, true);
    $keyfile = $dir . '/authkey.' . bin2hex(random_bytes(6));
    if (@file_put_contents($keyfile, $authkey) === false) {
        ts_send_json(['ok' => false, 'message' => 'Could not stage the auth key on the player.']);
    }
    @chmod($keyfile, 0600);
    $args[] = '--authkeyfile=' . $keyfile;
}

ts_send_json(ts_ctl_json($args));
