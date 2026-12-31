<?php
require_once __DIR__ . '/lib.php';

$raHost = trim(preg_replace('/[^a-z0-9-]+/', '-', strtolower((string) gethostname())), '-');
$raStatus = fppRemoteAccess_status('tailscale');
$raConfig = array(
    'backend' => $raStatus['active'] != '' ? $raStatus['active'] : 'tailscale',
    'name' => fppRemoteAccess_setting('NodeName', $raHost != '' ? substr($raHost, 0, 63) : 'fpp'),
    'network' => fppRemoteAccess_setting('NetworkID'),
    'guideSeen' => fppRemoteAccess_setting('GuideSeen') == '1'
);
?>
<div id="ra" class="container-fluid px-0">
  <div class="d-flex flex-wrap align-items-start gap-2 mb-3">
    <p class="mb-0 flex-fill">Reach this player from anywhere over your own private network. Anyone on that network can
      open this player's web pages, which have no password unless you set one in FPP's settings.</p>
    <div>
      <button type="button" class="buttons" id="raGuide">Setup guide</button>
      <div class="form-text">Version <?= htmlspecialchars(fppRemoteAccess_version()) ?></div>
    </div>
  </div>

  <div class="border rounded p-3 mb-3">
    <label class="form-label" for="raBackend">Network</label>
    <select id="raBackend" class="form-select">
      <option value="tailscale">Tailscale: sign in with a link</option>
      <option value="zerotier">ZeroTier: join by Network ID</option>
    </select>
    <div id="raLocked" class="form-text d-none">Disconnect to use a different network.</div>
  </div>

  <div id="raError" class="alert alert-danger d-none" role="alert"></div>

  <div id="raForeign" class="ra-card border rounded p-3 mb-3 d-none">
    <strong><span class="ra-label"></span> is already on this player</strong>
    <p class="mb-0 mt-2">It was installed by you or by another plugin, so this plugin leaves it alone. To manage it
      here, remove it from this player first.</p>
  </div>

  <div id="raInstall" class="ra-card border rounded p-3 mb-3 d-none">
    <strong><span class="ra-label"></span> isn't installed yet</strong>
    <p class="mt-2">Install downloads it from <span id="raSource"></span>. Nothing connects until you click Connect.</p>
    <div class="d-flex flex-wrap gap-2">
      <button type="button" class="buttons btn-success" data-action="install">Install</button>
      <button type="button" class="buttons ra-active" data-action="disconnect">Disconnect</button>
      <button type="button" class="buttons btn-danger ra-signed" data-action="forget">Sign out</button>
    </div>
  </div>

  <div id="raBusy" class="ra-card border rounded p-3 mb-3">
    <span class="spinner-border spinner-border-sm" aria-hidden="true"></span>
    <strong id="raBusyText" role="status">Checking...</strong> <span id="raBusyTime"></span>
    <p id="raBusyNote" class="mb-0 mt-2"></p>
    <div class="d-flex flex-wrap gap-2 mt-3">
      <button type="button" id="raRetry" class="buttons btn-success d-none" data-action="install">Try again now</button>
      <button type="button" id="raCancel" class="buttons d-none" data-action="disconnect">Cancel</button>
    </div>
  </div>

  <div id="raConnect" class="ra-card border rounded p-3 mb-3 d-none">
    <strong id="raConnectTitle"></strong>
    <div class="ra-tailscale mt-2">
      <label class="form-label" for="raName">Name for this player</label>
      <input id="raName" class="form-control" maxlength="63" autocapitalize="off" spellcheck="false">
      <details class="mt-2">
        <summary>Use an auth key instead of a sign-in link</summary>
        <label class="form-label mt-2" for="raKey">Auth key</label>
        <input id="raKey" type="password" class="form-control" autocomplete="off" placeholder="tskey-auth-...">
        <div class="form-text">Used once, then deleted.</div>
      </details>
    </div>
    <div class="ra-zerotier mt-2">
      <label class="form-label" for="raNetwork">Network ID</label>
      <input id="raNetwork" class="form-control" maxlength="16" autocapitalize="off" spellcheck="false">
      <div class="form-text">The 16 characters shown in ZeroTier Central.</div>
    </div>
    <div class="d-flex flex-wrap gap-2 mt-3">
      <button type="button" class="buttons btn-success" data-action="connect">Connect</button>
      <button type="button" class="buttons" data-action="install">Repair</button>
      <button type="button" class="buttons ra-active" data-action="disconnect">Disconnect</button>
      <button type="button" class="buttons btn-danger ra-signed" data-action="forget">Sign out</button>
    </div>
  </div>

  <div id="raLink" class="ra-card border rounded p-3 mb-3 d-none">
    <strong>Approve this player</strong>
    <p class="mt-2">Open this link on any device and sign in to Tailscale, or scan the code with your phone.
      This page updates by itself.</p>
    <div class="d-flex flex-wrap align-items-center gap-3">
      <img id="raQr" class="img-fluid bg-white rounded" alt="QR code of the sign-in link">
      <div><a id="raLinkUrl" class="text-break" target="_blank" rel="noopener noreferrer"></a></div>
    </div>
    <button type="button" class="buttons mt-3" data-action="disconnect">Cancel</button>
  </div>

  <div id="raOn" class="ra-card border rounded p-3 mb-3 d-none">
    <strong id="raOnTitle"></strong>
    <p id="raOnText" class="mt-2"></p>
    <dl id="raFacts" class="mb-2"></dl>
    <p class="form-text">Using this page over the VPN? Don't use Reinstall or Reinstall All in the Plugin Manager until
      you're on your home network. They turn the VPN off partway, and the plugin may not be put back. Updates are fine.</p>
    <div class="d-flex flex-wrap gap-2">
      <button type="button" class="buttons" data-action="disconnect">Disconnect</button>
      <button type="button" class="buttons" data-action="install">Repair</button>
      <button type="button" class="buttons btn-danger" data-action="forget">Sign out</button>
    </div>
  </div>

  <div id="raPeers" class="ra-card border rounded p-3 mb-3 d-none">
    <strong>Your other devices</strong>
    <div class="table-responsive">
      <table class="table mb-0">
        <thead><tr><th>Device</th><th>Address</th><th>System</th><th>Status</th></tr></thead>
        <tbody></tbody>
      </table>
    </div>
  </div>
</div>

<script>
(function () {
  const config = <?= json_encode($raConfig, JSON_HEX_TAG | JSON_HEX_AMP | JSON_INVALID_UTF8_SUBSTITUTE) ?>;
  const page = 'plugin.php?plugin=fpp-RemoteAccess&nopage=1&page=www/';
  const labels = {tailscale: 'Tailscale', zerotier: 'ZeroTier'};
  const sources = {tailscale: 'pkgs.tailscale.com', zerotier: 'download.zerotier.com'};
  const $id = (id) => document.getElementById(id);
  const show = (el, on) => el.classList.toggle('d-none', !on);
  let backend = config.backend;
  let last = null;       // the latest status
  let timer = null;
  let acting = false;
  let shownLink = '';
  let busyKind = '';     // what the timer is counting
  let busySince = 0;

  async function request(action, fields) {
    const post = fields !== undefined;
    const data = new URLSearchParams(Object.assign({action: action, backend: backend}, fields));
    const r = await fetch(page + 'ajax.php' + (post ? '' : '&' + data), post ? {method: 'POST', body: data} : {cache: 'no-store'});
    if (!r.ok) throw new Error('HTTP ' + r.status);
    return r.json();
  }
  const toast = (text, ok) => $.jGrowl(text, {themeState: ok ? 'success' : 'danger'});

  // Names and addresses come from the network, so they only ever go in as text.
  function fact(name, value) {
    if (!value) return;
    const dt = document.createElement('dt'), dd = document.createElement('dd');
    const button = document.createElement('button');
    dt.textContent = name;
    dd.className = 'text-break';
    dd.append(value + ' ');
    button.type = 'button';
    button.className = 'buttons';
    button.textContent = 'Copy';
    button.addEventListener('click', () => copy(value));
    dd.append(button);
    $id('raFacts').append(dt, dd);
  }
  // navigator.clipboard only exists over HTTPS, and most players use HTTP.
  async function copy(value) {
    let ok = false;
    try {
      await navigator.clipboard.writeText(value);
      ok = true;
    } catch (e) {
      const t = document.createElement('textarea');
      t.value = value;
      document.body.append(t);
      t.select();
      ok = document.execCommand('copy');
      t.remove();
    }
    toast(ok ? 'Copied' : 'Your browser blocked copying. Select the text instead.', ok);
  }

  function showBusy(kind, text, note) {
    if (kind != busyKind) {
      busyKind = kind;
      busySince = Date.now();
    }
    $id('raBusyText').textContent = text;
    $id('raBusyNote').textContent = note || '';
    tick();
  }
  function tick() {
    const s = Math.floor((Date.now() - busySince) / 1000);
    $id('raBusyTime').textContent = busyKind && s > 1 ? Math.floor(s / 60) + ':' + String(s % 60).padStart(2, '0') : '';
  }
  setInterval(tick, 1000);

  function render(s) {
    const text = JSON.stringify(s);
    if (text === last) return;
    last = text;
    const label = labels[backend];
    const own = s.installed && !s.foreign;
    const on = ['connected', 'offline', 'approve'].includes(s.state) || (s.state == 'connecting' && s.busy == '');
    const installing = s.busy == 'install';
    document.querySelectorAll('#ra .ra-label').forEach((e) => { e.textContent = label; });
    document.querySelectorAll('#ra .ra-tailscale').forEach((e) => show(e, backend == 'tailscale'));
    document.querySelectorAll('#ra .ra-zerotier').forEach((e) => show(e, backend == 'zerotier'));
    $id('raSource').textContent = sources[backend];
    $id('raBackend').value = backend;
    $id('raBackend').disabled = s.active != '' || s.busy != '';
    show($id('raLocked'), s.active != '' && s.busy == '');
    $id('raError').textContent = s.error;
    show($id('raError'), s.error != '');

    show($id('raForeign'), s.foreign);
    show($id('raInstall'), !s.installed && !installing);
    const connecting = own && s.state == 'connecting' && s.busy == 'login';
    show($id('raBusy'), installing || connecting);
    show($id('raRetry'), installing && s.waiting == 'retry');
    show($id('raCancel'), connecting || (installing && s.waiting != ''));
    if (installing && s.waiting == 'retry') showBusy('retry', 'Waiting to install ' + label + ' again', 'The last try didn\'t work. The next one is in about ' + s.retryIn + (s.retryIn == 1 ? ' minute' : ' minutes') + ', and at every FPP start.');
    else if (installing) showBusy('install', 'Installing ' + label + ': ' + s.step.toLowerCase() + '...', 'This can take several minutes on a small board. You can leave this page; it keeps going.');
    else if (connecting) showBusy('connect', 'Connecting to ' + label + '...', s.signedIn || backend == 'zerotier' ? '' : 'Waiting for your sign-in link from Tailscale. This can take up to a minute on a small board. If it takes longer, check this player\'s internet connection.');
    else busyKind = '';
    show($id('raConnect'), own && !installing && ['off', 'signin'].includes(s.state));
    $id('raConnectTitle').textContent = s.state == 'signin' ? 'Tailscale needs you to sign this player in again' : 'Connect this player to ' + label;
    document.querySelectorAll('#ra .ra-active').forEach((e) => show(e, s.active == backend));
    document.querySelectorAll('#ra .ra-signed').forEach((e) => show(e, s.signedIn));
    show($id('raLink'), own && !installing && s.state == 'link');
    if (s.link != shownLink) {
      shownLink = s.link;
      $id('raLinkUrl').textContent = s.link;
      if (s.link) {
        $id('raLinkUrl').href = s.link;
        $id('raQr').src = page + 'qr.php&t=' + Date.now();
      }
    }

    show($id('raOn'), own && !installing && on);
    $id('raOnTitle').textContent = {
      connected: 'Connected to ' + label,
      offline: 'Set up, but ' + label + ' can\'t be reached',
      approve: 'Waiting for approval',
      connecting: 'Joining the network...'
    }[s.state] || '';
    $id('raOnText').textContent = {
      connected: 'Open http://' + s.address + '/ on any of your devices that is on the same network.',
      offline: 'Check this player\'s internet connection, and its date and time. It reconnects by itself.',
      approve: backend == 'zerotier' ? 'Authorize this Node ID in ZeroTier Central. This page updates by itself.' : 'Approve this player in the Tailscale admin console.',
    }[s.state] || '';
    $id('raFacts').replaceChildren();
    fact('Address', s.address);
    fact(backend == 'zerotier' ? 'Network' : 'Name', s.name);
    if (backend == 'zerotier') fact('Node ID', s.nodeId);

    show($id('raPeers'), own && s.peers.length > 0);
    $id('raPeers').querySelector('tbody').replaceChildren(...s.peers.map((p) => {
      const tr = document.createElement('tr');
      [p.name, p.address, p.os, p.online ? 'Online' : 'Offline'].forEach((v) => {
        const td = document.createElement('td');
        td.textContent = v;
        tr.append(td);
      });
      return tr;
    }));
  }

  async function refresh() {
    clearTimeout(timer);
    let next = 15000;
    const asked = backend;
    try {
      if (!document.hidden) {
        const s = await request('status');
        if (asked != backend) return;
        if (!acting) render(s);
        if (s.busy != '' || ['connecting', 'link', 'approve'].includes(s.state)) next = 3000;
      }
    } catch (e) {
      last = null;
      $id('raError').textContent = 'This player isn\'t answering. If you were connected over the VPN, use its normal address.';
      show($id('raError'), true);
    }
    clearTimeout(timer);
    timer = setTimeout(refresh, next);
  }

  async function act(action) {
    const fields = {};
    if (action == 'connect') {
      fields.name = $id('raName').value.trim();
      fields.network = $id('raNetwork').value.trim();
      fields.authKey = $id('raKey').value.trim();
    }
    const buttons = document.querySelectorAll('#ra [data-action]');
    acting = true;
    document.querySelectorAll('#ra .ra-card').forEach((e) => show(e, e.id == 'raBusy'));
    show($id('raError'), false);
    show($id('raRetry'), false);
    show($id('raCancel'), false);
    showBusy(action, {
      install: 'Installing ' + labels[backend] + '...',
      connect: 'Connecting to ' + labels[backend] + '...',
      disconnect: 'Disconnecting...',
      forget: 'Signing out...'
    }[action]);
    buttons.forEach((b) => { b.disabled = true; });
    try {
      const r = await request(action, fields);
      if (!r.ok) toast(r.message || 'That didn\'t work.', false);
      else $id('raKey').value = '';
    } catch (e) {
      toast('No answer from this player.', false);
    }
    buttons.forEach((b) => { b.disabled = false; });
    acting = false;
    last = null;
    refresh();
  }

  const warnings = {
    disconnect: 'If you\'re using this page over the VPN, you\'ll lose it now. The sign-in is kept, so you can reconnect from your home network.',
    forget: 'This removes the sign-in from this player, so connecting again means approving it again. If you\'re using this page over the VPN, you\'ll lose it now. On ZeroTier, also delete the player in ZeroTier Central.'
  };
  document.querySelectorAll('#ra [data-action]').forEach((b) => b.addEventListener('click', () => {
    const action = b.dataset.action;
    // Nothing is connected yet in these, so there's nothing to warn about.
    if (!warnings[action] || b.closest('#raLink, #raBusy')) act(action);
    else DisplayConfirmationDialog('raConfirm', b.textContent + '?', warnings[action] + ' Anything else on this player that uses ' + labels[backend] + ' stops working too.', () => act(action), action == 'forget' ? 'btn-danger' : '');
  }));

  $id('raBackend').addEventListener('change', (e) => {
    backend = e.target.value;
    last = null;
    document.querySelectorAll('#ra .ra-card').forEach((c) => show(c, c.id == 'raBusy'));
    show($id('raRetry'), false);
    show($id('raCancel'), false);
    showBusy('check', 'Checking...');
    refresh();
  });

  function guide() {
    DoModalDialog({
      id: 'raGuideDialog',
      title: 'Set up Remote Access',
      class: 'modal-m',
      backdrop: true,
      keyboard: true,
      body: '<ol>'
        + '<li>Create an account with Tailscale or ZeroTier, and install its app on your phone or computer. With ZeroTier, also create a network and join it.</li>'
        + '<li>Choose that network on this page and click <b>Install</b>.</li>'
        + '<li>Click <b>Connect</b>. For ZeroTier, enter your Network ID first.</li>'
        + '<li>Approve this player: with Tailscale, open the link or scan the code. With ZeroTier, authorize its Node ID in ZeroTier Central.</li>'
        + '<li>Open the address shown here from your phone or computer.</li></ol>'
        + '<p class="mb-0">Tailscale asks you to sign in again after 180 days, unless you turn off key expiry for this player in its admin console.</p>',
      buttons: {Close: () => CloseModalDialog('raGuideDialog')}
    });
    if (!config.guideSeen) {
      config.guideSeen = true;
      request('guideSeen', {}).catch(() => {});
    }
  }
  $id('raGuide').addEventListener('click', guide);

  $id('raName').value = config.name;
  $id('raNetwork').value = config.network;
  document.addEventListener('visibilitychange', () => { if (!document.hidden) refresh(); });
  refresh();
  if (!config.guideSeen) $(guide);
})();
</script>
