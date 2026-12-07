<?php
// Render a QR code (SVG) for a login URL so the operator can scan it with a
// phone standing at the player. Read-only; only encodes a validated Tailscale
// or configured-Headscale authorization URL (qrencode never fetches it - it
// just draws text).
require __DIR__ . '/_lib.php';
$data = (string)($_GET['data'] ?? '');

$ok = preg_match('#^https://login\.tailscale\.com/[A-Za-z0-9/_\-]+$#', $data)
   || preg_match('#^https://[A-Za-z0-9.\-]+/a/[A-Za-z0-9]+$#', $data);
// Also allow a URL on the configured Headscale/custom login server.
if (!$ok) {
    $origin = ts_login_server();
    if ($origin !== '') {
        $q = preg_quote($origin, '#');
        $ok = (bool)preg_match('#^' . $q . '/[A-Za-z0-9/_\-]+$#', $data);
    }
}
// NetBird's login URL points at the user's own identity provider (any host), so
// accept a generic https URL for that backend. qrencode only draws the text; it
// never fetches it, and the user opens it in their own browser.
if (!$ok) {
    $cfg = ts_read_cfg();
    if (($cfg['backend'] ?? '') === 'netbird') {
        $ok = (bool)preg_match('#^https://[A-Za-z0-9.\-]+(:\d{1,5})?/[A-Za-z0-9./_%:?=&#~\-]*$#', $data);
    }
}
if (!$ok) {
    http_response_code(400);
    header('Content-Type: text/plain');
    echo 'invalid url';
    exit;
}

$bin = trim((string)@shell_exec('command -v qrencode 2>/dev/null'));
if ($bin === '') {
    http_response_code(501);
    header('Content-Type: text/plain');
    echo 'qrencode not installed';
    exit;
}

$svg = (string)@shell_exec(escapeshellarg($bin) . ' -t SVG -s 6 -m 2 -o - ' . escapeshellarg($data) . ' 2>/dev/null');
if ($svg === '') {
    http_response_code(500);
    header('Content-Type: text/plain');
    echo 'qr generation failed';
    exit;
}
header('Content-Type: image/svg+xml');
header('Cache-Control: no-store');
echo $svg;
