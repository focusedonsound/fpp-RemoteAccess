<?php
// The current Tailscale sign-in link as a QR code. Takes no input.
require_once __DIR__ . '/lib.php';

(function () {
    $s = fppRemoteAccess_status('tailscale');
    $svg = ($s['link'] == '') ? '' : (string) shell_exec('qrencode -t SVG -m 2 -o - ' . escapeshellarg($s['link']) . ' 2>/dev/null');
    if ($svg == '') {
        http_response_code(404);
        return;
    }
    header('Content-Type: image/svg+xml');
    header('Cache-Control: no-store');
    echo $svg;
})();
