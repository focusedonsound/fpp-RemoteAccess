<?php
// Shared by index.php, ajax.php and qr.php.
require_once 'common.php';

const FPP_REMOTEACCESS = 'fpp-RemoteAccess';

function fppRemoteAccess_setting($name, $default = '')
{
    $v = ReadSettingFromFile($name, FPP_REMOTEACCESS);
    return ($v === false || $v === '') ? $default : $v;
}

// "0.7.1 (cbdb64e)": the release in VERSION, and the exact commit that's installed.
function fppRemoteAccess_version()
{
    $dir = dirname(__DIR__);
    $commit = trim((string) shell_exec('git -C ' . escapeshellarg($dir) . ' rev-parse --short HEAD 2>/dev/null'));
    return trim((string) @file_get_contents($dir . '/VERSION')) . ($commit != '' ? " ($commit)" : '');
}

// Runs scripts/ctl.sh, which checks every argument. Returns [exit code, output].
function fppRemoteAccess_ctl($args, $stdin = '')
{
    global $pluginDirectory;
    $cmd = array_merge(array('sudo', '-n', $pluginDirectory . '/' . FPP_REMOTEACCESS . '/scripts/ctl.sh'), $args);
    $p = proc_open($cmd, array(array('pipe', 'r'), array('pipe', 'w'), array('file', '/dev/null', 'w')), $pipes);
    if (!is_resource($p)) {
        return array(1, 'Could not run the control script.');
    }
    fwrite($pipes[0], $stdin);
    fclose($pipes[0]);
    $out = stream_get_contents($pipes[1]);
    fclose($pipes[1]);
    return array(proc_close($p), $out);
}

/**
 * One shape for both networks:
 *   installed, foreign  the client is here / but this plugin didn't install it
 *   signedIn            a sign-in is kept, so Connect needs no new approval
 *   active              the network this player is set to use, or ''
 *   busy                '', 'install' or 'login'
 *   step                what an install is doing now
 *   waiting             '' or why it isn't doing anything: 'lock' (another install) or 'retry'
 *   retryIn             minutes until it tries again
 *   state               off | connecting | link | approve | signin | offline | connected
 *   error, link, address, name, nodeId, peers[{name, address, os, online}]
 */
function fppRemoteAccess_status($backend)
{
    list(, $out) = fppRemoteAccess_ctl(array('status', $backend));
    $parts = explode("\n\n", $out, 2);
    $f = array();
    foreach (explode("\n", $parts[0]) as $line) {
        $kv = explode('=', $line, 2);
        if (count($kv) == 2) {
            $f[$kv[0]] = $kv[1];
        }
    }
    $raw = json_decode(isset($parts[1]) ? $parts[1] : '', true);
    $raw = is_array($raw) ? $raw : array();
    $waiting = explode(' ', isset($f['waiting']) ? $f['waiting'] : '');
    $s = array(
        'backend' => $backend,
        'installed' => isset($f['installed']),
        'foreign' => isset($f['installed']) && !isset($f['managed']),
        'signedIn' => isset($f['kept']),
        'active' => isset($f['active']) ? $f['active'] : '',
        'busy' => isset($f['job']) ? 'install' : (isset($f['login']) ? 'login' : ''),
        'step' => isset($f['step']) ? $f['step'] : '',
        'waiting' => $waiting[0],
        'retryIn' => isset($waiting[1]) ? max(1, (int) ceil(((int) $waiting[1] - time()) / 60)) : 0,
        'error' => isset($f['error']) ? $f['error'] : '',
        'state' => 'off', 'link' => '', 'address' => '', 'name' => '', 'nodeId' => '', 'peers' => array()
    );
    $s = ($backend == 'tailscale') ? fppRemoteAccess_tailscale($s, $raw) : fppRemoteAccess_zerotier($s, $raw);
    if ($s['state'] == 'off' && $s['busy'] == 'login') {
        $s['state'] = 'connecting';
    }
    return $s;
}

function fppRemoteAccess_ipv4($list)
{
    foreach (is_array($list) ? $list : array() as $ip) {
        if (strpos($ip, ':') === false) {
            return explode('/', $ip)[0];
        }
    }
    return '';
}

function fppRemoteAccess_tailscale($s, $raw)
{
    $self = isset($raw['Self']) ? $raw['Self'] : array();
    $state = isset($raw['BackendState']) ? $raw['BackendState'] : '';
    $link = isset($raw['AuthURL']) ? $raw['AuthURL'] : '';
    if ($state == 'Running') {
        // "Online" stays true for minutes after the internet is gone. Health has it sooner.
        $health = implode(' ', isset($raw['Health']) ? (array) $raw['Health'] : array());
        $lost = preg_match('/could not connect|not connected|unable to connect|internet connection/i', $health);
        $s['state'] = (!empty($self['Online']) && !$lost) ? 'connected' : 'offline';
        $s['address'] = fppRemoteAccess_ipv4(isset($self['TailscaleIPs']) ? $self['TailscaleIPs'] : null);
        $s['name'] = rtrim(isset($self['DNSName']) ? $self['DNSName'] : '', '.');
        foreach (isset($raw['Peer']) ? (array) $raw['Peer'] : array() as $p) {
            $s['peers'][] = array(
                'name' => isset($p['HostName']) ? $p['HostName'] : '',
                'address' => fppRemoteAccess_ipv4(isset($p['TailscaleIPs']) ? $p['TailscaleIPs'] : null),
                'os' => isset($p['OS']) ? $p['OS'] : '',
                'online' => !empty($p['Online'])
            );
        }
    } elseif ($s['busy'] == 'login' && preg_match('#^https://login\.tailscale\.com/[A-Za-z0-9/_-]+$#', $link)) {
        $s['state'] = 'link';
        $s['link'] = $link;
    } elseif ($state == 'NeedsMachineAuth') {
        $s['state'] = 'approve';
    } elseif ($s['active'] == 'tailscale' && $s['busy'] == '' && in_array($state, array('NoState', 'Starting'), true)) {
        // Started without internet: it's still set up, and connects by itself later.
        $s['state'] = 'offline';
    } elseif ($state == 'Starting') {
        $s['state'] = 'connecting';
    } elseif ($state == 'NeedsLogin' && $s['active'] == 'tailscale' && $s['busy'] == '') {
        $s['state'] = 'signin';
    }
    return $s;
}

function fppRemoteAccess_zerotier($s, $raw)
{
    $info = isset($raw['info']) ? $raw['info'] : array();
    $net = !empty($raw['networks'][0]) ? $raw['networks'][0] : array();
    $s['nodeId'] = isset($info['address']) ? $info['address'] : '';
    if (!$net) {
        return $s;
    }
    $status = isset($net['status']) ? $net['status'] : '';
    $s['name'] = isset($net['name']) ? $net['name'] : '';
    if ($status == 'OK') {
        $s['address'] = fppRemoteAccess_ipv4(isset($net['assignedAddresses']) ? $net['assignedAddresses'] : null);
        $s['state'] = empty($info['online']) ? 'offline' : 'connected';
    } elseif ($status == 'ACCESS_DENIED') {
        $s['state'] = 'approve';
    } elseif ($status == 'NOT_FOUND') {
        $s['state'] = 'connecting';
        $s['error'] = 'ZeroTier can\'t find that network. Check the Network ID.';
    } else {
        $s['state'] = empty($info['online']) ? 'offline' : 'connecting';
    }
    return $s;
}
