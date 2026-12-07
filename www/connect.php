<?php
// Connect this player, for whichever backend is selected. POST-only.
//   tailscale : tailscale up (+ optional pre-auth key)
//   headscale : tailscale up --login-server=<url> (+ optional pre-auth key)
//   zerotier  : zerotier-cli join <networkId> (then authorize in the controller)
//   netbird   : netbird up (+ optional --management-url, optional setup key)
// Secrets (auth/setup keys) are written to a mode-600 file in the plugin state
// dir, used ONCE by the root control script, and shredded - never kept in config.
require __DIR__ . '/_lib.php';
ts_require_post();

$cfg      = ts_read_cfg();
$backend  = ts_valid_backend($_POST['backend'] ?? ($cfg['backend'] ?? 'tailscale'));

$hostname    = trim((string)($_POST['hostname'] ?? ''));
$authkey     = trim((string)($_POST['authkey'] ?? ''));          // tskey / netbird setup key
$loginServer = trim((string)($_POST['loginServer'] ?? ''));      // headscale
$mgmtUrl     = trim((string)($_POST['managementUrl'] ?? ''));    // netbird self-hosted
$networkId   = trim((string)($_POST['networkId'] ?? ''));        // zerotier

// Hostname (Tailscale label rules) - used by tailscale/headscale.
if ($hostname !== '') {
    if (!preg_match('/^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$/', $hostname)) {
        ts_send_json(['ok' => false, 'message' => 'Invalid node name. Use letters, digits and hyphens (up to 63 characters).']);
    }
} else {
    $hostname = $cfg['hostname'] ?? 'fpp-player';
}

$args = ['up', '--backend=' . $backend];
$stageKey = '';   // if set, written to a one-time keyfile below

if ($backend === 'tailscale' || $backend === 'headscale') {
    $args[] = '--hostname=' . $hostname;
    if ($backend === 'headscale') {
        if ($loginServer === '') $loginServer = $cfg['loginServer'] ?? '';
        if (!preg_match('#^https://[A-Za-z0-9.\-]+(:\d{1,5})?(/[A-Za-z0-9._~/\-]*)?$#', $loginServer)) {
            ts_send_json(['ok' => false, 'message' => 'Enter your Headscale server URL, e.g. https://headscale.example.com']);
        }
        $args[] = '--loginserver=' . $loginServer;
    } else {
        $loginServer = '';
    }
    if ($authkey !== '') {
        $ok = ($backend === 'headscale')
            ? preg_match('/^[A-Za-z0-9._-]{6,}$/', $authkey)
            : preg_match('/^tskey-[A-Za-z0-9._-]+$/', $authkey);
        if (!$ok) ts_send_json(['ok' => false, 'message' => 'That does not look like a valid pre-auth key.']);
        $stageKey = $authkey;
    }
} elseif ($backend === 'zerotier') {
    if ($networkId === '') $networkId = $cfg['networkId'] ?? '';
    if (!preg_match('/^[0-9a-fA-F]{16}$/', $networkId)) {
        ts_send_json(['ok' => false, 'message' => 'Enter your 16-character ZeroTier Network ID.']);
    }
    $args[] = '--networkid=' . $networkId;
} elseif ($backend === 'netbird') {
    if ($mgmtUrl === '') $mgmtUrl = $cfg['managementUrl'] ?? '';
    if ($mgmtUrl !== '' && !preg_match('#^https?://[A-Za-z0-9.\-]+(:\d{1,5})?(/[A-Za-z0-9._~/\-]*)?$#', $mgmtUrl)) {
        ts_send_json(['ok' => false, 'message' => 'Management URL must look like https://netbird.example.com (or http://host:port).']);
    }
    if ($mgmtUrl !== '') $args[] = '--managementurl=' . $mgmtUrl;
    if ($authkey !== '') {
        if (!preg_match('/^[A-Za-z0-9._-]{6,}$/', $authkey)) {
            ts_send_json(['ok' => false, 'message' => 'That does not look like a valid setup key.']);
        }
        $stageKey = $authkey;
    }
}

// Persist the non-secret choices.
$cfg['backend']       = $backend;
$cfg['hostname']      = $hostname;
$cfg['loginServer']   = $loginServer;
$cfg['managementUrl'] = $mgmtUrl;
$cfg['networkId']     = $networkId;
ts_write_cfg($cfg);

// Stage a one-time key file if we have a secret to pass (tailscale/headscale/netbird).
if ($stageKey !== '') {
    $dir = ts_state();
    @mkdir($dir, 0700, true);
    $keyfile = $dir . '/authkey.' . bin2hex(random_bytes(6));
    if (@file_put_contents($keyfile, $stageKey) === false) {
        ts_send_json(['ok' => false, 'message' => 'Could not stage the key on the player.']);
    }
    @chmod($keyfile, 0600);
    $args[] = '--authkeyfile=' . $keyfile;
}

ts_send_json(ts_ctl_json($args));
