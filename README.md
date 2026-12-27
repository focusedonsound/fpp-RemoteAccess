# Remote Access for FPP (`fpp-RemoteAccess`)

Reach your [Falcon Player (FPP)](https://github.com/FalconChristmas/fpp) show player from
anywhere — **no port forwarding, no static IP, no router changes** — by joining it to your
own private mesh network straight from the FPP web UI.

Pick your network — **[Tailscale](https://tailscale.com)** (free, hosted),
**[Headscale](https://headscale.net)** (self-hosted Tailscale control), **[ZeroTier](https://zerotier.com)**
or **[NetBird](https://netbird.io)** — click **Install**, then **Connect**, and authorize the
player once (a login link **and a scannable QR code** appear right on the page; ZeroTier joins
by Network ID). From then on the player stays reachable at a stable address from any of your own
signed-in devices. Works even behind CGNAT or a landlord's router.

> **Independent community plugin.** This installs and manages the official, open-source client
> for whichever network you choose. It is **not affiliated with, sponsored by, or endorsed by**
> Tailscale Inc., ZeroTier Inc., or NetBird; their names are trademarks of their respective
> owners. You bring your **own** account or self-hosted server — the plugin joins your existing
> network; it does not create an account for you.

## Networks supported

| Backend | Control server | Best for |
|---|---|---|
| **Tailscale** | Tailscale's hosted coordination servers | Almost everyone — free account, nothing to run |
| **Headscale** | Your own self-hosted Headscale server (you enter its URL) | Self-hosters who want Tailscale's client on their own control plane |
| **ZeroTier** | my.zerotier.com or a self-hosted controller | Fans of ZeroTier's Network-ID model; authorize the node in your controller |
| **NetBird** | NetBird's hosted service or your own (optional management URL) | Open-source WireGuard mesh with SSO/setup-key enrollment |

Tailscale and Headscale share the **same** official `tailscale`/`tailscaled` client — Headscale
just points it at your server with `--login-server`. ZeroTier (`zerotier-one`) and NetBird
(`netbird`) are separate clients the plugin installs and drives behind one uniform UI.

## What it does

- **One-click install** of the chosen network's official client, with the correct apt
  repository chosen automatically for your device (Raspberry Pi, BeagleBone Black, PocketBeagle /
  PocketBeagle 2 / Industrial, Armbian, Debian, Ubuntu — detected by Debian architecture, not
  guessed by board).
- **Pick your network** — Tailscale, Headscale, ZeroTier or NetBird — right at the top.
- **Browser-friendly authorization**: a login link plus a QR code you can scan with your phone
  while standing at the player (ZeroTier joins by Network ID, then you authorize the node in your
  controller). No SSH, no typing keys.
- **Live status**: this node's address and name (with copy buttons), online state, and your
  other devices.
- **Survives FPP OS upgrades automatically** — the node identity is kept on the media partition,
  so on the next boot the player re-installs the client and reconnects itself **with no
  re-authorization**. A manual **Repair install** button remains as a fallback.
- **Disconnect / Reconnect / Log out.**
- **Advanced**: paste a pre-auth key (Tailscale/Headscale) or setup key (NetBird) to enroll
  non-interactively. The key is used once and **never stored** on the player.

No inbound port is ever opened on your player. All connectivity is the client's standard
outbound, coordinated, end-to-end-encrypted (WireGuard) mesh — reachable only by devices on
**your** account/network.

## How it works

The plugin is a thin, safe management layer around each network's official client:

- The FPP web UI (running as the unprivileged `fpp` user) talks to a single, **root-owned**
  control script (`/usr/local/sbin/fpp-remoteaccess-ctl`) through one tightly-scoped
  `sudoers` rule. That script is the only thing the web user may run as root, and it
  re-validates every action and argument. Clients need root for install / up / down.
- One uniform UI, backend-specific under the hood: **Tailscale/Headscale** use the
  `tailscale`/`tailscaled` client (Headscale just adds `--login-server=<your-server>`),
  **ZeroTier** uses `zerotier-one` (`zerotier-cli join <network-id>`), and **NetBird** uses the
  `netbird` client (`netbird up`, optional `--management-url`). Each client's status is
  normalized to one shape so the page stays identical.
- Page ⇄ endpoint traffic is same-origin PHP (FPP sends a strict `connect-src 'self'` CSP),
  so the browser never talks to a daemon port directly.
- Any secret you enter to authorize the node (login URL, pre-auth key, or NetBird setup key) is
  used **once** and is not written to disk by the plugin. What keeps the player connected
  afterward is the node identity each client manages in its own state dir — so you never re-enter
  a code to connect from outside. The plugin relocates that state dir onto FPP's **media
  partition** (via a symlink) so it survives an OS re-image, and a root boot script
  (`scripts/preStart.sh`, which FPP runs on every start) re-installs the client and restarts it
  on the saved identity after an upgrade. The private key is kept in a **root-only** directory and
  is excluded from FPP's config backup.

## Good to know

- **Key expiry / authorization:** Tailscale/Headscale node keys expire per your setting
  (Tailscale default **180 days**) — just click **Connect** again, or disable key expiry for the
  node. ZeroTier nodes stay authorized until you deauthorize them in your controller; NetBird
  follows your setup-key / SSO policy.
- **OS upgrades (handled automatically):** an FPP *Upgrade OS* re-images the OS and wipes the
  client package — but the node identity is preserved on the media partition, so on the next boot
  the player re-installs the client and reconnects **on the same identity, with no
  re-authorization**. The only case needing a one-time re-auth is a *full* re-image (e.g. 32-bit →
  64-bit, or a fresh SD flash) that also wipes the media partition.
- **Other VPNs:** if the player also runs another WireGuard/VPN tunnel, the two can fight over
  routes. Run only one at a time.
- **Telemetry:** for Tailscale/Headscale the plugin configures `tailscaled` with
  `--no-logs-no-support`, which disables uploading the client's logs.
- **Backups stay safe:** the node's private key lives in a root-only state dir on the media
  partition (`plugins/fpp-RemoteAccess/state/identity/`), never in `plugindata/` or the config
  directory, so it is **not** copied into FPP's configuration backup (the small, shareable one).
  A full "File Copy" backup that clones the entire media partition will contain it, as any
  whole-disk backup would — keep that backup private.
- **Uninstalling** the plugin leaves the client installed and the node on your network (you
  stay in control from the admin console) and keeps your settings in
  `plugindata/fpp-RemoteAccess/`.

## Roadmap

- **Subnet router for your show network** — advertise the player's private show segment so
  every pixel controller behind it is reachable over the mesh (pairs with a guided
  show-network setup).

## License

[PolyForm Noncommercial License 1.0.0](./LICENSE) — free for hobby, personal, and
noncommercial show use.

---

*Part of the Iconic Lightshows family of FPP plugins.*
