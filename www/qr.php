<?php
// Render a QR code (SVG) for a Tailscale login URL so the operator can scan it
// with a phone standing at the player. Read-only; only encodes a validated
// Tailscale authorization URL (qrencode never fetches it - it just draws text).
$data = (string)($_GET['data'] ?? '');

$ok = preg_match('#^https://login\.tailscale\.com/[A-Za-z0-9/_\-]+$#', $data)
   || preg_match('#^https://[A-Za-z0-9.\-]+/a/[A-Za-z0-9]+$#', $data);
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
