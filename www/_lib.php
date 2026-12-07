<?php
// Shared helpers for the fpp-RemoteAccess PHP endpoints.

const TS_REPO      = 'fpp-RemoteAccess';
const TS_SBIN_CTL  = '/usr/local/sbin/fpp-remoteaccess-ctl';

// The supported backends. Tailscale/Headscale share the tailscale client.
function ts_valid_backend($b) {
    $b = is_string($b) ? trim($b) : '';
    return in_array($b, ['tailscale', 'headscale', 'zerotier', 'netbird'], true) ? $b : 'tailscale';
}

function ts_media()   { return getenv('MEDIADIR') ?: '/home/fpp/media'; }
function ts_cfg_dir() { return ts_media() . '/plugindata/' . TS_REPO; }
function ts_cfg_file(){ return ts_cfg_dir() . '/remoteaccess.json'; }
function ts_state()   { return ts_media() . '/plugins/' . TS_REPO . '/state'; }

function ts_send_json($arr, $code = 200) {
    http_response_code($code);
    header('Content-Type: application/json');
    echo json_encode($arr);
    exit;
}

// FPP has no login by default, so any state-changing action must be POST-only:
// a plain <img>/<iframe> on some other open page could otherwise trigger a GET.
function ts_require_post() {
    if (($_SERVER['REQUEST_METHOD'] ?? 'GET') !== 'POST') {
        ts_send_json(['ok' => false, 'message' => 'POST required'], 405);
    }
}

function ts_read_cfg() {
    $f = ts_cfg_file();
    $c = is_file($f) ? json_decode(@file_get_contents($f), true) : [];
    return is_array($c) ? $c : [];
}

function ts_write_cfg($cfg) {
    $f = ts_cfg_file();
    @file_put_contents($f, json_encode($cfg, JSON_PRETTY_PRINT | JSON_UNESCAPED_SLASHES));
    @chmod($f, 0600);
}

// Run the privileged control script via the scoped sudoers rule. $args is a
// list of already-trusted tokens (verb + validated flags); each is shell-quoted.
// Returns [rc, stdout_string].
function ts_ctl($args) {
    $cmd = 'sudo -n ' . escapeshellarg(TS_SBIN_CTL);
    foreach ($args as $a) { $cmd .= ' ' . escapeshellarg($a); }
    $cmd .= ' 2>/dev/null';
    $out = []; $rc = 1;
    exec($cmd, $out, $rc);
    return [$rc, trim(implode("\n", $out))];
}

// Decode the control script's JSON reply, tolerating a non-zero rc.
function ts_ctl_json($args) {
    list($rc, $out) = ts_ctl($args);
    $j = json_decode($out, true);
    if (!is_array($j)) {
        return ['ok' => false, 'message' => $out !== '' ? $out : 'the control script did not respond (is the plugin installed as root?)'];
    }
    return $j;
}

function ts_binary() {
    foreach (['/usr/bin/tailscale', '/usr/local/bin/tailscale'] as $p) {
        if (is_file($p)) return $p;
    }
    $w = trim((string)@shell_exec('command -v tailscale 2>/dev/null'));
    return $w !== '' ? $w : '';
}

function ts_installed() { return ts_binary() !== ''; }

function ts_service_running() {
    $out = []; $rc = 1;
    exec('systemctl is-active --quiet tailscaled 2>/dev/null', $out, $rc);
    return $rc === 0;
}

// Raw `tailscale status --json`. After enrollment the node's operator is fpp, so
// this read works without sudo; fall back to the sudo path if it is denied.
function ts_status_raw() {
    $bin = ts_binary();
    if ($bin !== '') {
        $out = []; $rc = 1;
        exec(escapeshellarg($bin) . ' status --json 2>/dev/null', $out, $rc);
        $s = trim(implode("\n", $out));
        $j = json_decode($s, true);
        if (is_array($j) && !empty($j)) return $j;
    }
    list($rc, $out) = ts_ctl(['status']);
    $j = json_decode($out, true);
    return is_array($j) ? $j : [];
}

// Origin (scheme://host[:port]) of the configured Headscale/custom login server,
// or '' for the default Tailscale backend. Used to validate/scrape its login URLs.
function ts_login_server() {
    $cfg = ts_read_cfg();
    $ls = isset($cfg['loginServer']) ? trim((string)$cfg['loginServer']) : '';
    return ($ls !== '' && preg_match('#^https?://[A-Za-z0-9.\-]+(:\d{1,5})?#', $ls, $m)) ? $m[0] : '';
}

// Last-resort login-URL recovery: scrape the detached `tailscale up` output.
function ts_scrape_auth_url() {
    $f = ts_state() . '/up.out';
    if (!is_file($f)) return '';
    $txt = (string)@file_get_contents($f);
    if (preg_match('#https://login\.tailscale\.com/[A-Za-z0-9/_\-]+#', $txt, $m)) return $m[0];
    // Headscale / custom control server: match a URL on the configured origin.
    $origin = ts_login_server();
    if ($origin !== '') {
        $q = preg_quote($origin, '#');
        if (preg_match('#' . $q . '/[A-Za-z0-9/_\-]+#', $txt, $m)) return $m[0];
    }
    if (preg_match('#https://[A-Za-z0-9.\-]+/a/[A-Za-z0-9]+#', $txt, $m)) return $m[0];
    return '';
}
