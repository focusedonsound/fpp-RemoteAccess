# fpp-RemoteAccess — Design

> Renamed from **fpp-Tailscale** (2026-12-04) when broadened to a multi-backend
> remote-access plugin. Tailscale is the flagship backend; **Headscale** is supported
> via the same client (`--login-server`). ZeroTier / NetBird are roadmap. Historical
> references to "fpp-Tailscale" / "tailnet" below predate the rename.

**Repo:** `fpp-Tailscale` (focusedonsound)
**Plugin display name:** "Tailscale VPN"
**Branding:** Iconic Lightshows umbrella ("Tailscale VPN by Iconic Lightshows")
**Status:** Spec draft — 2026-12-04, build decisions resolved. NOT built.
**Test box:** 192.168.0.106 (PocketBeagle — weakest target, AM3358/~512MB; validate tailscaled footprint here first).
**Monetization:** None. Fully free, no premium tier. (Keeps fpp-data listing clean under §10.)

> **Disclaimer (ships in README + plugin page):** Not affiliated with, sponsored by, or
> endorsed by Tailscale Inc. "Tailscale" is a registered trademark of Tailscale Inc. This
> plugin is a community integration that installs and manages the official Tailscale client.

---

## 1. Purpose

Let a non-technical FPP show owner stand up a Tailscale node on their player from the FPP
web UI — no SSH, no port-forwarding, no manual key management — to reach the player's FPP
UI (and SSH) from anywhere, including behind CGNAT or a landlord's router.

The VPN itself is not the value; Tailscale's Linux client already does all of it. The value
is **approachable + recoverable** install/auth/status from the FPP UI, matching the posture
of fpp-ShowNetworkSetup and CrowdPlay.

### Why Tailscale over raw WireGuard
WG-Home (Nick's existing tunnel) needs manual key management — fine for self, not
shippable to strangers. Tailscale's zero-config NAT traversal is what makes this
community-distributable.

---

## 2. v1 scope (remote management access)

**In:**
- One-click install: add Tailscale apt repo (pinned per arch), install `tailscale` +
  `tailscaled`, enable the daemon.
- **Auth via login URL** (primary): "Connect" runs `tailscale up --timeout=0`, plugin
  scrapes the `https://login.tailscale.com/...` URL, renders it as a clickable link **and a
  QR code** (phone-friendly at the Pi). Page polls `tailscale status --json` until
  `BackendState: Running`.
- **Auth via pre-auth key** (secondary): paste-a-key path for advanced users / fleet setup.
  **Consumed once at enrollment, never persisted** (decided 2026-12-04). The human secret
  (login URL or key) authorizes the node once; the node identity that keeps the box on the
  tailnet lives in `/var/lib/tailscale` and `tailscaled` manages it — no code re-entered per
  connection. Users re-auth ONLY on node-key expiry or a major OS upgrade wipe.
- **Status panel:** this node's tailnet IP + MagicDNS name (copy buttons), online/offline
  state, peer list.
- **Controls:** Connect / Disconnect / Reconnect / Logout.
- **Hostname** field (defaults to FPP hostname) for sensible tailnet naming.
- **Repair install** button + reinstall hook (OS-upgrade survival, see §5).

**Out (backlog):**
- **Subnet router for the show network** — advertise the private `eth0` show segment
  (ShowNetworkSetup Config #2) so all pixel controllers behind the player are reachable over
  the tailnet. This is the obvious next headline feature; deferred only to keep v1 small.
- Tailscale SSH (FPP already has SSH), Funnel/Serve (public exposure = footgun for a show
  box), exit nodes, ACL/tag management.
- MagicDNS display is cheap — may pull a read-only slice of it into v1 status panel.

---

## 3. Architecture

- **`www/tailscale.php`** — same-origin PHP proxy. **Required**: FPP pages send CSP
  `connect-src 'self'` (port 80 only), so the browser cannot talk to the daemon directly.
  The page calls the proxy; the proxy shells out to the `tailscale` CLI. (Same pattern as
  CrowdPlay; see reference_fpp_csp_connect_src.)
- **Privilege:** the FPP web user is unprivileged. All privileged ops (`up`, `down`,
  `logout`, apt install, repair) go through `sudo` with a **tightly-scoped sudoers drop-in**
  — allowlist the exact `tailscale`/`tailscaled`/install commands, no blanket sudo.
- **Plugin plumbing:** `pluginInfo.json` + FPP menu entry; `fpp_install.sh` /
  `fpp_uninstall.sh` hooks.
- **Hardware/platform detection (install script):** Tailscale selects its package by Debian
  **architecture, not board model**, so install detects and adapts rather than hard-coding a
  board:
  - `dpkg --print-architecture` → `armhf` | `arm64` (chooses the package).
  - `/etc/os-release` → distro (`debian`/`raspbian`) + `VERSION_CODENAME` (bullseye/bookworm/…)
    to add the matching Tailscale apt repo.
  - FPP platform string (`$FPPPLATFORM` / `/etc/fpp/platform`) → friendly label for the UI /
    logs only ("PocketBeagle", "Raspberry Pi 4").
  - Board→arch coverage: Pi 3B+/4/5 = `armhf` **or** `arm64` (per FPP image, detected);
    PocketBeagle + BBB = `armhf` (AM3358); PocketBeagle 2 + PocketBeagle Industrial = `arm64`
    (TI AM62). Never assumed — always detected.
  - **Fail clean:** unsupported arch/distro/codename → stop with a clear message, no
    half-install.
- **jq note:** if any JSON munging uses FPP's jq 1.6, avoid `{field}` shorthand (compile
  error) — use explicit `{key: .field}`. (reference_fpp_jq16_shorthand)

---

## 4. Auth flow (login URL) — detail

1. User clicks **Connect**.
2. Proxy runs `tailscale up --timeout=0 --hostname=<field>` (non-blocking / backgrounded),
   captures stderr for the login URL.
3. Page shows the URL as a link + QR code; "waiting for authorization…" state.
4. Page polls proxy → `tailscale status --json`; flips to Connected on
   `BackendState: Running`, then shows IP / MagicDNS name / peers.
5. Pre-auth-key path: user pastes key → `tailscale up --authkey=<key> --hostname=<field>`,
   skip the URL step.

---

## 5. Recoverable by design (OS-upgrade survival)

FPP OS upgrades have wiped plugin installs before (tally, 2026-10-11); power loss has
corrupted state (MegaTree `.git`). Both the apt-installed binary and `/var/lib/tailscale`
state are vulnerable.

- `fpp_install.sh` is idempotent and re-runnable (reinstall hook).
- **Repair install** button in the UI re-runs repo+package install without losing the node
  identity where possible.
- **State persistence (decided 2026-12-04):** accept that a major OS upgrade means one
  re-auth. Do NOT try to persist/restore `/var/lib/tailscale` (brittle across Tailscale
  versions). Make recovery a one-click "Reconnect" with a clear banner — recoverable, not
  unbreakable.
- **Node-key expiry (decided 2026-12-04):** expose both options (keep expiry / disable for
  this node), **default = 180 days** (Tailscale default) unless the user changes it. Surface
  an "expiring soon / re-auth" banner, and document the admin-console "disable key expiry"
  option for always-on show boxes.
- Warn (don't auto-detect in v1) about running Tailscale alongside an existing WireGuard
  tunnel on the same box — route-fighting risk.

---

## 6. Distribution

- fpp-data community listing. Free — no price/payment/subscription refs anywhere (§10).
- README + plugin page carry the trademark disclaimer (§ top).
- Arch support: arm / arm64 (Pi, BBB). Pin the apt repo per arch.

---

## 7. Open questions

Resolved 2026-12-04: state persistence (accept re-auth, §5), key expiry (both, default 180,
§5), auth-key storage (use-once, never persisted, §2), hardware detection (arch-based, §3),
test box (.106).

Remaining — I'll resolve by spike/testing, not decisions:
1. Login-URL capture: prefer polling `tailscale status --json` for the auth URL over scraping
   `tailscale up` stderr — confirm the field on the client version FPP ships (spike on .106).
2. Minimum Tailscale version / client channel to pin (stable).
3. Logout semantics — `tailscale logout` vs. `down` (identity kept vs. dropped); expose both.
4. Exact scoped sudoers allowlist (show Nick the drop-in for review).
5. tailscaled resource footprint on the PocketBeagle (.106) — confirm acceptable on ~512MB.

Prerequisite stated up front in onboarding: the plugin joins an EXISTING tailnet; it cannot
create a Tailscale account. User needs a (free) Tailscale account + admin console access.
