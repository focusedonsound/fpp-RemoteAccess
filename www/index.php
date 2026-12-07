<?php
// fpp-RemoteAccess - "Remote Access" status/connect page (Tailscale + Headscale).
$cfg      = (function () {
    $f = (getenv('MEDIADIR') ?: '/home/fpp/media') . '/plugindata/fpp-RemoteAccess/remoteaccess.json';
    $c = is_file($f) ? json_decode(@file_get_contents($f), true) : [];
    return is_array($c) ? $c : [];
})();
$hostname = $cfg['hostname'] ?? 'fpp-player';
$h = fn($s) => htmlspecialchars((string)$s, ENT_QUOTES);

$tsVersion = '';
$root = dirname(__DIR__);
if (is_file($root . '/VERSION')) {
    $v = trim((string)@file_get_contents($root . '/VERSION'));
    if ($v !== '') $tsVersion = 'v' . ltrim($v, 'v');
}
?>
<style>
  /* Served inside FPP chrome (wrap=1): use FPP's Bootstrap 5.3 tokens so the
     page matches FPP's theme in light and dark. Only layout helpers scoped here. */
  #tsWrap{
    --ts-ink:var(--bs-body-color,#1f2430);
    --ts-muted:var(--bs-secondary-color,#6b7280);
    --ts-line:var(--fpp-border,var(--bs-border-color,#dee2e6));
    --ts-card:var(--fpp-bg-card,var(--bs-body-bg,#fff));
    --ts-bg:var(--fpp-bg-page,var(--bs-tertiary-bg,#f8f9fa));
    --ts-brand:var(--bs-primary,#3b5bdb);
    --ts-good:var(--bs-success,#1e9e63);
    --ts-bad:var(--bs-danger,#d6455b);
    max-width:860px; margin:0 auto; padding:6px 2px 48px; color:var(--ts-ink);
  }
  #tsWrap .ts-head{display:flex; align-items:center; gap:12px; margin-bottom:4px}
  #tsWrap .ts-logo{width:34px;height:34px;flex:0 0 auto}
  #tsWrap h2{margin:0; font-size:1.3rem; line-height:1.1}
  #tsWrap .ts-ver{font-size:.75rem; color:var(--ts-muted); font-weight:600}
  #tsWrap .ts-sub{color:var(--ts-muted); font-size:.85rem; line-height:1.45; margin:.35rem 0 .2rem}
  #tsWrap .ts-card{border:1px solid var(--ts-line); border-radius:var(--bs-border-radius,.55rem); padding:16px 18px; background:var(--ts-card); margin:0 0 14px}
  #tsWrap .ts-row{display:flex; align-items:center; gap:10px; flex-wrap:wrap}
  #tsWrap .ts-kv{display:grid; grid-template-columns:auto 1fr auto; gap:8px 14px; align-items:center; margin:6px 0}
  #tsWrap .ts-k{color:var(--ts-muted); font-size:.78rem; text-transform:uppercase; letter-spacing:.03em; font-weight:700}
  #tsWrap .ts-mono{font-family:var(--bs-font-monospace,monospace); word-break:break-all}
  #tsWrap .ts-pill{display:inline-flex; align-items:center; gap:6px; font-size:.78rem; font-weight:700; padding:3px 10px; border-radius:999px; border:1px solid var(--ts-line)}
  #tsWrap .ts-dot{width:9px;height:9px;border-radius:50%}
  #tsWrap .ts-on{color:var(--ts-good)} #tsWrap .ts-on .ts-dot{background:var(--ts-good)}
  #tsWrap .ts-off{color:var(--ts-muted)} #tsWrap .ts-off .ts-dot{background:var(--ts-muted)}
  #tsWrap .ts-qr{display:flex; gap:18px; align-items:center; flex-wrap:wrap}
  #tsWrap .ts-qr img{width:180px;height:180px;background:#fff;border-radius:10px;padding:8px;border:1px solid var(--ts-line)}
  #tsWrap table.ts-peers{width:100%; border-collapse:collapse; font-size:.86rem; margin-top:6px}
  #tsWrap table.ts-peers th,#tsWrap table.ts-peers td{text-align:left; padding:6px 8px; border-bottom:1px solid var(--ts-line)}
  #tsWrap table.ts-peers th{color:var(--ts-muted); font-size:.72rem; text-transform:uppercase; letter-spacing:.03em}
  #tsWrap .ts-note{font-size:.8rem; color:var(--ts-muted); line-height:1.5}
  #tsWrap .ts-adv summary{cursor:pointer; font-size:.82rem; color:var(--ts-muted); font-weight:600}
  #tsWrap .ts-msg{font-size:.85rem; margin-top:10px}
  #tsWrap .ts-msg.err{color:var(--ts-bad)} #tsWrap .ts-msg.ok{color:var(--ts-good)}
  #tsWrap .ts-spin{display:inline-block;width:14px;height:14px;border:2px solid var(--ts-line);border-top-color:var(--ts-brand);border-radius:50%;animation:tsspin .8s linear infinite;vertical-align:-2px}
  @keyframes tsspin{to{transform:rotate(360deg)}}
  #tsWrap .ts-btn-copy{font-size:.72rem;padding:2px 8px}

  /* Setup walkthrough overlay. */
  #tsWiz{position:fixed; inset:0; z-index:1080; display:none; align-items:center; justify-content:center; background:rgba(10,12,18,.55); padding:16px}
  #tsWiz.open{display:flex}
  #tsWiz .ts-wiz-card{background:var(--fpp-bg-card,var(--bs-body-bg,#fff)); color:var(--bs-body-color,#1f2430); border:1px solid var(--bs-border-color,#dee2e6); border-radius:14px; max-width:520px; width:100%; max-height:92vh; overflow:auto; box-shadow:0 18px 50px rgba(0,0,0,.4)}
  #tsWiz .ts-wiz-top{display:flex; align-items:center; gap:12px; padding:16px 18px 6px}
  #tsWiz .ts-wiz-top svg{width:30px;height:30px;flex:0 0 auto}
  #tsWiz .ts-wiz-top h3{margin:0; font-size:1.1rem}
  #tsWiz .ts-wiz-x{margin-left:auto; border:none; background:none; font-size:1.4rem; line-height:1; color:var(--bs-secondary-color,#6b7280); cursor:pointer}
  #tsWiz .ts-wiz-dots{display:flex; gap:7px; padding:4px 18px 0}
  #tsWiz .ts-wiz-dots i{width:22px; height:5px; border-radius:3px; background:var(--bs-border-color,#dee2e6)}
  #tsWiz .ts-wiz-dots i.on{background:var(--bs-primary,#3b5bdb)}
  #tsWiz .ts-wiz-dots i.done{background:var(--bs-success,#1e9e63)}
  #tsWiz .ts-wiz-body{padding:14px 18px 4px}
  #tsWiz .ts-wiz-step{font-size:.72rem; font-weight:700; letter-spacing:.05em; text-transform:uppercase; color:var(--bs-secondary-color,#6b7280)}
  #tsWiz .ts-wiz-h{font-size:1.15rem; font-weight:700; margin:4px 0 8px; display:flex; align-items:center; gap:8px}
  #tsWiz .ts-wiz-tick{color:var(--bs-success,#1e9e63); font-size:1rem}
  #tsWiz .ts-wiz-txt{font-size:.92rem; line-height:1.55; color:var(--bs-body-color,#1f2430)}
  #tsWiz .ts-wiz-txt a{font-weight:600}
  #tsWiz .ts-wiz-foot{display:flex; align-items:center; gap:10px; padding:14px 18px 18px}
  #tsWiz .ts-wiz-foot .spacer{flex:1 1 auto}
  #tsWiz .ts-wiz-skip{font-size:.8rem; color:var(--bs-secondary-color,#6b7280); background:none; border:none; cursor:pointer; text-decoration:underline}
</style>

<div id="tsWrap">
  <div class="ts-head">
    <svg class="ts-logo" viewBox="0 0 128 128" aria-hidden="true" style="flex:0 0 auto"><rect width="128" height="128" rx="28" fill="#181b22"/><g stroke="#ffffff" stroke-opacity=".16" stroke-width="3"><line x1="64" y1="64" x2="36" y2="36"/><line x1="64" y1="64" x2="64" y2="36"/><line x1="64" y1="64" x2="92" y2="36"/><line x1="64" y1="64" x2="36" y2="64"/><line x1="64" y1="64" x2="92" y2="64"/><line x1="64" y1="64" x2="36" y2="92"/><line x1="64" y1="64" x2="64" y2="92"/><line x1="64" y1="64" x2="92" y2="92"/></g><g><circle cx="36" cy="36" r="13" fill="#1e9be0"/><circle cx="64" cy="36" r="13" fill="#2bb34b"/><circle cx="92" cy="36" r="13" fill="#f5dd00"/><circle cx="36" cy="64" r="13" fill="#e8833a"/><circle cx="64" cy="64" r="13" fill="#e2281c"/><circle cx="92" cy="64" r="13" fill="#e8833a"/><circle cx="36" cy="92" r="13" fill="#f5dd00"/><circle cx="64" cy="92" r="13" fill="#2bb34b"/><circle cx="92" cy="92" r="13" fill="#1e9be0"/></g></svg>
    <div style="flex:1 1 auto">
      <h2>Remote Access <span class="ts-ver"><?= $h($tsVersion) ?></span></h2>
    </div>
    <button class="btn btn-outline-secondary btn-sm" onclick="tsWizOpen(0)" style="flex:0 0 auto">&#9873; Setup guide</button>
  </div>
  <div class="ts-sub">Reach this player from anywhere over your own private mesh network &mdash; no port forwarding, no static IP. Pick your network below, authorize the player once, and it stays reachable at a stable address from your signed-in devices.</div>

  <div class="ts-card" style="margin:12px 0">
    <div class="ts-kv">
      <label class="ts-k" for="tsBackend">Network type</label>
      <select id="tsBackend" class="form-control" style="max-width:340px" onchange="tsBackendChange()">
        <option value="tailscale"<?= ($cfg['backend'] ?? 'tailscale')==='tailscale'?' selected':'' ?>>Tailscale &mdash; hosted, easiest</option>
        <option value="headscale"<?= ($cfg['backend'] ?? '')==='headscale'?' selected':'' ?>>Headscale &mdash; self-hosted Tailscale control</option>
        <option value="zerotier"<?= ($cfg['backend'] ?? '')==='zerotier'?' selected':'' ?>>ZeroTier</option>
        <option value="netbird"<?= ($cfg['backend'] ?? '')==='netbird'?' selected':'' ?>>NetBird</option>
      </select>
      <span></span>
    </div>
    <div id="tsBackendHint" class="ts-note" style="margin-top:6px"></div>
  </div>

  <div id="tsBody">
    <div class="ts-card"><span class="ts-spin"></span> Loading status&hellip;</div>
  </div>
</div>

<div id="tsWiz" role="dialog" aria-modal="true" onclick="if(event.target===this)tsWizClose()">
  <div class="ts-wiz-card">
    <div class="ts-wiz-top">
      <svg viewBox="0 0 128 128" aria-hidden="true"><rect width="128" height="128" rx="28" fill="#181b22"/><g><circle cx="36" cy="36" r="13" fill="#1e9be0"/><circle cx="64" cy="36" r="13" fill="#2bb34b"/><circle cx="92" cy="36" r="13" fill="#f5dd00"/><circle cx="36" cy="64" r="13" fill="#e8833a"/><circle cx="64" cy="64" r="13" fill="#e2281c"/><circle cx="92" cy="64" r="13" fill="#e8833a"/><circle cx="36" cy="92" r="13" fill="#f5dd00"/><circle cx="64" cy="92" r="13" fill="#2bb34b"/><circle cx="92" cy="92" r="13" fill="#1e9be0"/></g></svg>
      <h3>Set up Remote Access</h3>
      <button class="ts-wiz-x" aria-label="Close" onclick="tsWizClose()">&times;</button>
    </div>
    <div class="ts-wiz-dots" id="tsWizDots"></div>
    <div class="ts-wiz-body" id="tsWizBody"></div>
    <div class="ts-wiz-foot">
      <button class="ts-wiz-skip" onclick="tsWizSkip()">Skip &amp; don&rsquo;t show again</button>
      <span class="spacer"></span>
      <button class="btn btn-outline-secondary" id="tsWizBack" onclick="tsWizNav(-1)">Back</button>
      <button class="btn btn-primary" id="tsWizNext" onclick="tsWizNav(1)">Next</button>
    </div>
  </div>
</div>

<script>
const TS_PLUGIN = 'fpp-RemoteAccess';
const tsUrl = (p) => 'plugin.php?plugin=' + TS_PLUGIN + '&nopage=1&page=www/' + p;
const esc = (s) => String(s == null ? '' : s).replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
let tsDefaultHost = <?= json_encode($hostname) ?>;
let tsBackend = <?= json_encode($cfg['backend'] ?? 'tailscale') ?>;
let tsLoginServer = <?= json_encode($cfg['loginServer'] ?? '') ?>;
let tsManagementUrl = <?= json_encode($cfg['managementUrl'] ?? '') ?>;
let tsNetworkId = <?= json_encode($cfg['networkId'] ?? '') ?>;
let tsOnboardingSeen = <?= !empty($cfg['ui']['onboardingSeen']) ? 'true' : 'false' ?>;
let tsPolling = false, tsConnecting = false, tsLastState = '';
let tsStatus = null;        // latest /status.php result, for the wizard's live ticks
let tsWizStep = 0, tsWizAutoChecked = false;

const TS_LABEL = {tailscale:'Tailscale', headscale:'Headscale', zerotier:'ZeroTier', netbird:'NetBird'};
const TS_HINT = {
  tailscale:'Hosted by Tailscale (free account). The simplest option &mdash; nothing to run yourself.',
  headscale:'Uses the Tailscale client pointed at your own self-hosted Headscale control server.',
  zerotier:'Join by Network ID, then authorize this node in your ZeroTier controller (my.zerotier.com or self-hosted).',
  netbird:'Open-source WireGuard mesh. Sign in via your identity provider, or use a setup key; self-hosters can set a management URL.'
};
function tsSetHint(){ const el=document.getElementById('tsBackendHint'); if(el) el.innerHTML = TS_HINT[tsBackend] || ''; }

async function tsGet(file){
  let u = tsUrl(file);
  if (file === 'status.php' || file === 'detect.php') u += '&backend=' + encodeURIComponent(tsBackend);
  const r = await fetch(u, {cache:'no-store'}); return r.json();
}
async function tsPost(file, body){
  const r = await fetch(tsUrl(file), {method:'POST', cache:'no-store', body: body || null});
  try { return await r.json(); } catch(e){ return {ok:false, message:'unexpected response'}; }
}

function pill(online){
  return online
    ? '<span class="ts-pill ts-on"><span class="ts-dot"></span>online</span>'
    : '<span class="ts-pill ts-off"><span class="ts-dot"></span>offline</span>';
}
function copyBtn(val){
  return '<button class="btn btn-outline-secondary ts-btn-copy" onclick="tsCopy(this,'+JSON.stringify(val)+')">Copy</button>';
}
function tsCopy(btn, val){
  navigator.clipboard && navigator.clipboard.writeText(val);
  const o = btn.textContent; btn.textContent = 'Copied'; setTimeout(()=>btn.textContent=o, 1200);
}

function renderNotInstalled(d){
  const sup = d && d.supported;
  const plat = d ? (d.platform || '') : '';
  const arch = d ? (d.arch || '') : '';
  const label = TS_LABEL[tsBackend] || 'the VPN client';
  const clientNote = (tsBackend === 'headscale')
    ? 'The installer adds the official Tailscale client (Headscale reuses it).'
    : 'The installer adds the official ' + esc(label) + ' client for this system.';
  let warn = sup ? '' :
    '<div class="ts-msg err">This device/OS (' + esc(arch) + ') may not have a ' + esc(label) + ' package. Install will report if it cannot proceed.</div>';
  return '<div class="ts-card">'
    + '<div class="ts-row" style="justify-content:space-between">'
    +   '<strong>' + esc(label) + ' is not installed on this player yet</strong>'
    +   '<span class="ts-pill ts-off"><span class="ts-dot"></span>not installed</span>'
    + '</div>'
    + '<div class="ts-note" style="margin:10px 0">Detected: <strong>' + esc(plat || 'this device') + '</strong>'
    +   (arch ? ' &middot; ' + esc(arch) : '') + (d && d.codename ? ' &middot; ' + esc(d.osId) + ' ' + esc(d.codename) : '')
    +   '. ' + clientNote + '</div>'
    + warn
    + '<button id="tsInstall" class="btn btn-primary" onclick="tsDoInstall()">Install ' + esc(label) + '</button>'
    + '<span id="tsInstallMsg" class="ts-msg"></span>'
    + '</div>' + cardNotes();
}

function renderConnect(st){
  const be = tsBackend;
  const label = TS_LABEL[be] || 'your network';
  const authUrl = st.authUrl || '';
  const joinHint = st.joinHint || '';

  let authBlock = '';
  if (authUrl){
    authBlock = '<div class="ts-card" style="margin-top:12px"><strong>Authorize this player</strong>'
      + '<div class="ts-note" style="margin:8px 0">Open this link on any device signed in to your ' + esc(label) + ' account, or scan the code with your phone:</div>'
      + '<div class="ts-qr"><img alt="QR code" src="' + esc(tsUrl('qr.php')) + '&data=' + encodeURIComponent(authUrl) + '">'
      + '<div><a class="btn btn-primary" href="' + esc(authUrl) + '" target="_blank" rel="noopener">Open login link</a>'
      + '<div class="ts-mono ts-note" style="margin-top:8px">' + esc(authUrl) + '</div>'
      + '<div class="ts-note" style="margin-top:8px"><span class="ts-spin"></span> Waiting for you to authorize&hellip; this page updates automatically.</div>'
      + '</div></div></div>';
  } else if (joinHint){
    authBlock = '<div class="ts-card" style="margin-top:12px"><strong>One more step</strong>'
      + '<div class="ts-note" style="margin:8px 0">' + esc(joinHint) + '</div>'
      + '<div class="ts-note"><span class="ts-spin"></span> Waiting for authorization&hellip; this page updates automatically.</div></div>';
  } else if (tsConnecting){
    authBlock = '<div class="ts-card" style="margin-top:12px"><span class="ts-spin"></span> Starting&hellip;</div>';
  }

  let fields = '';
  if (be === 'tailscale' || be === 'headscale'){
    if (be === 'headscale'){
      fields += '<div class="ts-kv" style="margin-top:12px">'
        + '<label class="ts-k" for="tsLogin">Headscale server</label>'
        + '<input id="tsLogin" class="form-control" style="max-width:360px" placeholder="https://headscale.example.com" value="' + esc(tsLoginServer) + '" spellcheck="false" autocapitalize="off">'
        + '<span></span></div>';
    }
    fields += '<div class="ts-kv"' + (be==='headscale'?'':' style="margin-top:12px"') + '>'
      + '<label class="ts-k" for="tsHost">Node name</label>'
      + '<input id="tsHost" class="form-control" style="max-width:280px" value="' + esc(tsDefaultHost) + '" spellcheck="false">'
      + '<span></span></div>'
      + '<div class="ts-note" style="margin:2px 0 12px">How the player appears in your device list.</div>';
  } else if (be === 'zerotier'){
    fields += '<div class="ts-kv" style="margin-top:12px">'
      + '<label class="ts-k" for="tsNet">Network ID</label>'
      + '<input id="tsNet" class="form-control" style="max-width:320px" placeholder="16-hex, e.g. 8056c2e21c000001" value="' + esc(tsNetworkId) + '" spellcheck="false" autocapitalize="off" maxlength="16">'
      + '<span></span></div>'
      + '<div class="ts-note" style="margin:2px 0 12px">Your ZeroTier network’s 16-character ID. After joining, authorize this node in your ZeroTier controller.</div>';
  } else if (be === 'netbird'){
    fields += '<div class="ts-kv" style="margin-top:12px">'
      + '<label class="ts-k" for="tsMgmt">Management URL</label>'
      + '<input id="tsMgmt" class="form-control" style="max-width:360px" placeholder="(optional) https://netbird.example.com" value="' + esc(tsManagementUrl) + '" spellcheck="false" autocapitalize="off">'
      + '<span></span></div>'
      + '<div class="ts-note" style="margin:2px 0 12px">Leave blank for NetBird’s hosted service; set it only if you self-host NetBird.</div>';
  }

  let adv = '';
  if (be !== 'zerotier'){
    const keyLabel = (be === 'netbird') ? 'setup key' : 'pre-auth key';
    adv = '<details class="ts-adv" style="margin-top:14px"><summary>Advanced: use a ' + keyLabel + ' instead</summary>'
      + '<div class="ts-note" style="margin:8px 0">Paste a ' + keyLabel + ' from your ' + esc(label) + ' console to enroll without the login link. The key is used once and never stored on the player.</div>'
      + '<input id="tsKey" class="form-control" style="max-width:420px" placeholder="' + (be==='netbird'?'setup key':'tskey-auth-...') + '" spellcheck="false" autocomplete="off"></details>';
  }

  const connectLabel = (be === 'zerotier') ? 'Join network' : 'Connect';

  return '<div class="ts-card">'
    + '<div class="ts-row" style="justify-content:space-between">'
    +   '<strong>Connect this player via ' + esc(label) + '</strong>'
    +   '<span class="ts-pill ts-off"><span class="ts-dot"></span>not connected</span>'
    + '</div>'
    + fields
    + '<button id="tsConnect" class="btn btn-primary" onclick="tsDoConnect()">' + connectLabel + '</button>'
    + '<span id="tsConnectMsg" class="ts-msg"></span>'
    + adv
    + '</div>'
    + authBlock + cardNotes();
}

function renderConnected(st){
  const label = TS_LABEL[tsBackend] || 'your network';
  let peers = '';
  if (st.peers && st.peers.length){
    peers = '<div class="ts-card"><strong>Your ' + esc(label) + ' devices</strong>'
      + '<table class="ts-peers"><thead><tr><th>Device</th><th>Address</th><th>OS</th><th></th></tr></thead><tbody>';
    st.peers.forEach(p => {
      peers += '<tr><td>' + esc(p.name || p.ip) + '</td><td class="ts-mono">' + esc(p.ip) + '</td><td>' + esc(p.os) + '</td><td>' + pill(p.online) + '</td></tr>';
    });
    peers += '</tbody></table></div>';
  }
  const name = st.name || '';
  const ip = st.ip || '';
  const idRow = (st.nodeId && tsBackend === 'zerotier')
    ? '<span class="ts-k">Node ID</span><span class="ts-mono">' + esc(st.nodeId) + '</span>' + copyBtn(st.nodeId) : '';
  return '<div class="ts-card">'
    + '<div class="ts-row" style="justify-content:space-between">'
    +   '<strong>This player is connected via ' + esc(label) + '</strong>' + pill(true)
    + '</div>'
    + '<div class="ts-kv" style="margin-top:12px">'
    +   (ip ? '<span class="ts-k">Address</span><span class="ts-mono">' + esc(ip) + '</span>' + copyBtn(ip) : '')
    +   (name ? '<span class="ts-k">Name</span><span class="ts-mono">' + esc(name) + '</span>' + copyBtn(name) : '')
    +   idRow
    + '</div>'
    + (ip ? '<div class="ts-note" style="margin:8px 0 14px">Reach this player at the address or name above from any device on your ' + esc(label) + ' network &mdash; the FPP UI at <span class="ts-mono">http://' + esc(ip) + '/</span>, or SSH.</div>' : '')
    + '<div class="ts-row">'
    +   '<button class="btn btn-outline-secondary" onclick="tsSimplePost(\'disconnect.php\',this,\'Disconnecting\')">Disconnect</button>'
    +   '<button class="btn btn-outline-secondary" onclick="tsSimplePost(\'repair.php\',this,\'Repairing\')">Repair install</button>'
    +   '<button class="btn btn-outline-danger" onclick="tsDoLogout(this)">Log out / remove</button>'
    + '</div>'
    + '<span id="tsActMsg" class="ts-msg"></span>'
    + '</div>' + peers + cardNotes();
}

function cardNotes(){
  const be = tsBackend;
  let keyNote = '';
  if (be === 'tailscale' || be === 'headscale'){
    keyNote = 'Node keys expire per your setting (Tailscale default 180 days); when that happens, just click Connect again. For an always-on show player you can disable key expiry for this node in your admin console. ';
  } else if (be === 'netbird'){
    keyNote = 'If your NetBird setup uses expiring keys, you may need to re-authorize periodically &mdash; just click Connect again. ';
  } else if (be === 'zerotier'){
    keyNote = 'If the node ever shows &ldquo;not authorized&rdquo;, approve it again in your ZeroTier controller. ';
  }
  return '<div class="ts-card" style="background:var(--ts-bg)"><div class="ts-note">'
    + '<strong>Good to know.</strong> '
    + keyNote
    + 'A major FPP OS upgrade can remove the client &mdash; use <em>Repair install</em>, then Connect if needed. '
    + 'If this player also runs another WireGuard/VPN tunnel, the two can fight over routes; run only one at a time.'
    + '</div></div>';
}

async function tsDoInstall(){
  const btn = document.getElementById('tsInstall'), msg = document.getElementById('tsInstallMsg');
  btn.disabled = true; msg.className = 'ts-msg'; msg.innerHTML = ' <span class="ts-spin"></span> Installing (this can take a minute)&hellip;';
  const fd = new FormData(); fd.append('backend', tsBackend);
  const d = await tsPost('install.php', fd);
  msg.className = 'ts-msg ' + (d.ok ? 'ok' : 'err'); msg.textContent = ' ' + (d.message || (d.ok ? 'Installed.' : 'Install failed.'));
  btn.disabled = false;
  if (d.ok) tsRefresh();
}

async function tsDoConnect(){
  const btn = document.getElementById('tsConnect'), msg = document.getElementById('tsConnectMsg');
  const be  = tsBackend;
  const fd  = new FormData(); fd.append('backend', be);
  const err = (m) => { msg.className = 'ts-msg err'; msg.textContent = ' ' + m; };

  if (be === 'tailscale' || be === 'headscale'){
    const host = ((document.getElementById('tsHost')||{}).value || '').trim();
    fd.append('hostname', host);
    if (be === 'headscale'){
      const ls = ((document.getElementById('tsLogin')||{}).value || '').trim();
      if (!/^https:\/\/[A-Za-z0-9.\-]+/.test(ls)){ err('Enter your Headscale server URL (https://...).'); return; }
      fd.append('loginServer', ls);
    }
    const key = ((document.getElementById('tsKey')||{}).value || '').trim();
    if (key) fd.append('authkey', key);
  } else if (be === 'zerotier'){
    const nid = ((document.getElementById('tsNet')||{}).value || '').trim();
    if (!/^[0-9a-fA-F]{16}$/.test(nid)){ err('Enter your 16-character ZeroTier Network ID.'); return; }
    fd.append('networkId', nid);
  } else if (be === 'netbird'){
    const m = ((document.getElementById('tsMgmt')||{}).value || '').trim();
    if (m && !/^https?:\/\/[A-Za-z0-9.\-]+/.test(m)){ err('Management URL must look like https://netbird.example.com.'); return; }
    if (m) fd.append('managementUrl', m);
    const key = ((document.getElementById('tsKey')||{}).value || '').trim();
    if (key) fd.append('authkey', key);
  }

  btn.disabled = true; msg.className = 'ts-msg'; msg.innerHTML = ' <span class="ts-spin"></span> Starting&hellip;';
  tsConnecting = true;
  const d = await tsPost('connect.php', fd);
  if (!d.ok){ err(d.message || 'Could not start.'); btn.disabled = false; tsConnecting = false; return; }
  msg.className = 'ts-msg ok'; msg.textContent = ' ' + (d.message || 'Started.');
  tsRefresh();
}

function tsBackendChange(){
  tsBackend = (document.getElementById('tsBackend')||{}).value || 'tailscale';
  tsSetHint();
  tsConnecting = false;
  tsLastState = '';     // force a fresh render for the newly selected backend
  tsRender();
}

async function tsSimplePost(file, btn, verb){
  const msg = document.getElementById('tsActMsg');
  btn.disabled = true; if (msg){ msg.className='ts-msg'; msg.innerHTML = ' <span class="ts-spin"></span> ' + verb + '&hellip;'; }
  const d = await tsPost(file);
  if (msg){ msg.className = 'ts-msg ' + (d.ok?'ok':'err'); msg.textContent = ' ' + (d.message||''); }
  btn.disabled = false; tsRefresh();
}
async function tsDoLogout(btn){
  if (!confirm('Log this player out of your tailnet? You will need to authorize it again to reconnect.')) return;
  tsConnecting = false;
  tsSimplePost('logout.php', btn, 'Logging out');
}

// ---- Setup walkthrough ----------------------------------------------------
function tsWizFlags(){
  const s = tsStatus || {};
  const installed  = !!s.installed;
  const connecting = !!(s.authUrl || s.joinHint);
  const connected  = s.state === 'connected';
  return {installed, connecting, connected};
}
function tsWizSteps(){
  const f = tsWizFlags();
  return [
    { tag:'Step 1 of 5', title:'You&rsquo;ll need a Tailscale account (or a Headscale server)', done:false,
      html:'This plugin joins the player to a private mesh network. Most people use <strong>Tailscale</strong> (free hosted account); advanced users can point it at their own <strong>Headscale</strong> server instead. You won&rsquo;t type a password here &mdash; when you authorize the player in Step 4, a link opens the sign-in page.'
         + '<div class="ts-note" style="margin-top:10px">Already set up? Skip ahead.</div>' },
    { tag:'Step 2 of 5', title:'Pick your network &amp; install the client', done:f.installed,
      html:'Choose your network at the top &mdash; <strong>Tailscale</strong> (easiest), <strong>Headscale</strong>, <strong>ZeroTier</strong> or <strong>NetBird</strong> &mdash; then click <strong>Install</strong>. '
         + 'It adds the official client for your device (<span id="tsWizPlat">this device</span>); no typing, just one button.'
         + (f.installed ? '<div class="ts-note" style="margin-top:10px">&#10003; Already installed on this player.</div>' : '') },
    { tag:'Step 3 of 5', title:'Enter your network details &amp; Connect', done:(f.connecting||f.connected),
      html:'Fill in what your network needs &mdash; a node name (Tailscale/Headscale), your Headscale server URL, a ZeroTier <strong>Network ID</strong>, or a NetBird management URL &mdash; then click <strong>Connect</strong>.' },
    { tag:'Step 4 of 5', title:'Authorize this player', done:f.connected,
      html:'A <strong>login link</strong> and a <strong>QR code</strong> will appear. Open the link on any device, or scan the QR with your phone, '
         + 'sign in to your Tailscale or Headscale account, and approve this device. That&rsquo;s a one-time step &mdash; you won&rsquo;t do it again to connect from outside.' },
    { tag:'Step 5 of 5', title:'You&rsquo;re set', done:f.connected,
      html:'Reach this player from any device signed in to your network &mdash; open the FPP UI in a browser or SSH in &mdash; from anywhere, no port forwarding.<br><br>'
         + '<div class="ts-note"><strong>Keep in mind:</strong> node keys expire (Tailscale default 180 days) &mdash; just click Connect again, or disable key expiry for this node in your admin console. After a major FPP OS upgrade, use <em>Repair install</em>.</div>' },
  ];
}
function tsWizRender(){
  const steps = tsWizSteps();
  if (tsWizStep < 0) tsWizStep = 0;
  if (tsWizStep >= steps.length) tsWizStep = steps.length - 1;
  const s = steps[tsWizStep];
  let dots = '';
  steps.forEach((st, i) => { dots += '<i class="' + (i === tsWizStep ? 'on' : (st.done ? 'done' : '')) + '"></i>'; });
  document.getElementById('tsWizDots').innerHTML = dots;
  document.getElementById('tsWizBody').innerHTML =
    '<div class="ts-wiz-step">' + s.tag + '</div>'
    + '<div class="ts-wiz-h">' + s.title + (s.done ? ' <span class="ts-wiz-tick">&#10003;</span>' : '') + '</div>'
    + '<div class="ts-wiz-txt">' + s.html + '</div>';
  document.getElementById('tsWizBack').style.visibility = tsWizStep === 0 ? 'hidden' : 'visible';
  document.getElementById('tsWizNext').textContent = (tsWizStep === steps.length - 1) ? 'Done' : 'Next';
  // Fill the detected platform label if we have it.
  const plat = document.getElementById('tsWizPlat');
  if (plat) {
    if (window.tsPlatform) plat.textContent = window.tsPlatform;
    else tsGet('detect.php').then(d => { window.tsPlatform = (d && d.platform) || ''; const el = document.getElementById('tsWizPlat'); if (el && window.tsPlatform) el.textContent = window.tsPlatform; });
  }
}
function tsWizOpen(step){ if (typeof step === 'number') tsWizStep = step; document.getElementById('tsWiz').classList.add('open'); tsWizRender(); }
function tsWizClose(){ document.getElementById('tsWiz').classList.remove('open'); }
function tsWizNav(d){ const n = tsWizSteps().length; if (tsWizStep + d >= n) { tsWizClose(); return; } tsWizStep = Math.max(0, tsWizStep + d); tsWizRender(); }
async function tsWizSkip(){ tsOnboardingSeen = true; await tsPost('mark_onboarding_seen.php'); tsWizClose(); }
function tsWizSuggestStep(){ const f = tsWizFlags(); if (!f.installed) return 0; if (f.connected) return 4; return f.connecting ? 3 : 2; }

async function tsRender(){
  const st = await tsGet('status.php');
  tsStatus = st;
  if (document.getElementById('tsWiz').classList.contains('open')) tsWizRender();
  const body = document.getElementById('tsBody');
  if (!st.installed){
    const d = await tsGet('detect.php');
    const tag = 'notinstalled:' + tsBackend;
    if (tsLastState !== tag){ body.innerHTML = renderNotInstalled(d); tsLastState = tag; }
    return;
  }
  if (st.state === 'connected'){
    tsConnecting = false;
    body.innerHTML = renderConnected(st); tsLastState = 'connected:' + tsBackend;
    return;
  }
  // Not connected: show connect card (+ auth URL / QR / join hint when available).
  // Re-render on meaningful changes, but don't clobber what the user is typing.
  const sig = 'connect:' + tsBackend + ':' + (st.authUrl?'u':'') + (st.joinHint?'j':'') + (tsConnecting?'c':'');
  if (tsLastState !== sig){
    const hostInput = document.getElementById('tsHost'); if (hostInput) tsDefaultHost = hostInput.value;
    const lsInput   = document.getElementById('tsLogin'); if (lsInput) tsLoginServer = lsInput.value;
    const mgmtInput = document.getElementById('tsMgmt'); if (mgmtInput) tsManagementUrl = mgmtInput.value;
    const netInput  = document.getElementById('tsNet'); if (netInput) tsNetworkId = netInput.value;
    body.innerHTML = renderConnect(st); tsLastState = sig;
  }
}

function tsRefresh(){ tsRender(); }
(async function loop(){
  tsSetHint();
  await tsRender();
  // First-visit: open the walkthrough at the most useful step.
  if (!tsOnboardingSeen && !tsWizAutoChecked) { tsWizAutoChecked = true; tsWizOpen(tsWizSuggestStep()); }
  setInterval(tsRender, 2500);
})();
</script>
