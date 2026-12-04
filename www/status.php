<?php
// Live status for the UI: installed?, service running?, backend state, this
// node's tailnet address/name, peers, and (while authorizing) the login URL.
// Read-only -> safe as GET.
require __DIR__ . '/_lib.php';
header('Content-Type: application/json');

$res = [
    'installed'      => ts_installed(),
    'serviceRunning' => ts_service_running(),
    'backendState'   => 'Unknown',
    'ipv4'           => '',
    'dnsName'        => '',
    'hostName'       => '',
    'self'           => null,
    'peers'          => [],
    'authUrl'        => '',
];

if (!$res['installed']) { echo json_encode($res); exit; }

$st = ts_status_raw();

$res['backendState'] = $st['BackendState'] ?? 'Unknown';

$first_v4 = function($ips) {
    foreach ((array)$ips as $ip) { if (strpos($ip, ':') === false) return $ip; }
    return is_array($ips) && count($ips) ? $ips[0] : '';
};
$clean_dns = fn($d) => rtrim((string)$d, '.');

if (!empty($st['Self']) && is_array($st['Self'])) {
    $s = $st['Self'];
    $res['ipv4']     = $first_v4($s['TailscaleIPs'] ?? []);
    $res['dnsName']  = $clean_dns($s['DNSName'] ?? '');
    $res['hostName'] = $s['HostName'] ?? '';
    $res['self'] = [
        'online'   => $s['Online'] ?? false,
        'ipv4'     => $res['ipv4'],
        'dnsName'  => $res['dnsName'],
        'hostName' => $res['hostName'],
    ];
}

if (!empty($st['Peer']) && is_array($st['Peer'])) {
    foreach ($st['Peer'] as $p) {
        $res['peers'][] = [
            'hostName' => $p['HostName'] ?? '',
            'dnsName'  => $clean_dns($p['DNSName'] ?? ''),
            'ipv4'     => $first_v4($p['TailscaleIPs'] ?? []),
            'online'   => $p['Online'] ?? false,
            'os'       => $p['OS'] ?? '',
        ];
    }
    usort($res['peers'], fn($a, $b) => ($b['online'] <=> $a['online']) ?: strcmp($a['hostName'], $b['hostName']));
}

// Login URL while the node still needs authorization.
if (($res['backendState'] === 'NeedsLogin') || empty($res['ipv4'])) {
    $url = $st['AuthURL'] ?? '';
    if ($url === '') $url = ts_scrape_auth_url();
    $res['authUrl'] = $url;
}

echo json_encode($res);
