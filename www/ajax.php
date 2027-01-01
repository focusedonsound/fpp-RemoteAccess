<?php
// The page's requests: status by GET, everything that changes something by POST.
// FPP itself refuses POSTs sent by other websites (its Apache configuration).
require_once __DIR__ . '/lib.php';

(function () {
    header('Content-Type: application/json');
    header('Cache-Control: no-store');
    $post = ($_SERVER['REQUEST_METHOD'] == 'POST');
    $in = $post ? $_POST : $_GET;
    $text = function ($name) use ($in) {
        return (isset($in[$name]) && is_string($in[$name])) ? trim($in[$name]) : '';
    };
    $action = $text('action');
    $backend = $text('backend');

    if ($action == 'guideSeen' && $post) {
        WriteSettingToFile('GuideSeen', '1', FPP_REMOTEACCESS);
        echo '{"ok":true}';
        return;
    }
    if (!in_array($backend, array('tailscale', 'zerotier'), true)) {
        http_response_code(400);
        echo '{"ok":false,"message":"Unknown network."}';
        return;
    }
    if ($action == 'status') {
        echo json_encode(fppRemoteAccess_status($backend), JSON_INVALID_UTF8_SUBSTITUTE);
        return;
    }
    if (!$post || !in_array($action, array('install', 'connect', 'disconnect', 'cancel', 'forget'), true)) {
        http_response_code($post ? 400 : 405);
        echo '{"ok":false,"message":"Unknown action."}';
        return;
    }

    $args = array($action, $backend);
    $key = '';
    if ($action == 'connect') {
        $value = $text($backend == 'tailscale' ? 'name' : 'network');
        $args[] = $value;
        // The key goes to the script on stdin, so it's never on a command line.
        if ($backend == 'tailscale' && ($key = $text('authKey')) !== '') {
            $args[] = 'key';
        }
    }
    list($rc, $out) = fppRemoteAccess_ctl($args, $key . "\n");
    if ($rc == 0 && $action == 'connect') {
        // Saved only now that the script has accepted it.
        WriteSettingToFile($backend == 'tailscale' ? 'NodeName' : 'NetworkID', $value, FPP_REMOTEACCESS);
    }
    echo json_encode(array('ok' => $rc == 0, 'message' => trim($out)), JSON_INVALID_UTF8_SUBSTITUTE);
})();
