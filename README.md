# Tailscale VPN for FPP (`fpp-Tailscale`)

Reach your [Falcon Player (FPP)](https://github.com/FalconChristmas/fpp) show player from
anywhere — **no port forwarding, no static IP, no router changes** — by joining it to your
own private [Tailscale](https://tailscale.com) network (your *tailnet*) straight from the
FPP web UI.

Click **Connect**, authorize the player once (a login link **and a scannable QR code** appear
right on the page), and from then on the player stays reachable at a stable tailnet address
from any of your own signed-in devices. Works even behind CGNAT or a landlord's router.

> **Not affiliated with Tailscale Inc.** This is an independent community plugin that installs
> and manages the official Tailscale client. It is **not affiliated with, sponsored by, or
> endorsed by Tailscale Inc.** "Tailscale" is a trademark of Tailscale Inc. You need a (free)
> Tailscale account — the plugin joins your **existing** tailnet; it does not create an account
> for you.

## What it does

- **One-click install** of the official Tailscale client, with the correct apt repository
  chosen automatically for your device (Raspberry Pi, BeagleBone Black, PocketBeagle /
  PocketBeagle 2 / Industrial, Armbian, Debian, Ubuntu — detected by Debian architecture, not
  guessed by board).
- **Browser-friendly authorization**: a login link plus a QR code you can scan with your phone
  while standing at the player. No SSH, no typing keys.
- **Live status**: this node's tailnet address and name (with copy buttons), online state, and
  your other devices.
- **Disconnect / Reconnect / Log out**, and a **Repair install** button to recover after a
  major FPP OS upgrade.
- **Advanced**: paste a pre-auth key to enroll non-interactively. The key is used once and
  **never stored** on the player.

No inbound port is ever opened on your player. All connectivity is Tailscale's standard
outbound, coordinated, end-to-end-encrypted (WireGuard) mesh — reachable only by devices on
**your** Tailscale account.

## How it works

The plugin is a thin, safe management layer around the official `tailscale` / `tailscaled`
client:

- The FPP web UI (running as the unprivileged `fpp` user) talks to a single, **root-owned**
  control script (`/usr/local/sbin/fpp-tailscale-ctl`) through one tightly-scoped
  `sudoers` rule. That script is the only thing the web user may run as root, and it
  re-validates every action and argument. Tailscale needs root for install / up / down.
- Page ⇄ endpoint traffic is same-origin PHP (FPP sends a strict `connect-src 'self'` CSP),
  so the browser never talks to a daemon port directly.
- The secret you enter to authorize the node (login or pre-auth key) is used **once** and is
  not written to disk by the plugin. What keeps the player on your tailnet afterward is the
  node identity that `tailscaled` manages in `/var/lib/tailscale` — so you never re-enter a
  code to connect from outside.

## Good to know

- **Key expiry:** node keys expire per your Tailscale account setting (default **180 days**).
  When that happens, just click **Connect** again. For an always-on show player you can
  **disable key expiry** for the node in the Tailscale admin console.
- **OS upgrades:** a major FPP OS upgrade can remove the client and its state. Use **Repair
  install**, then **Connect** if a re-authorization is needed.
- **Other VPNs:** if the player also runs another WireGuard/VPN tunnel, the two can fight over
  routes. Run only one at a time.
- **Telemetry:** the plugin configures `tailscaled` with `--no-logs-no-support`, which disables
  uploading the client's logs to Tailscale.
- **Backups stay safe:** the node's private key lives only in `/var/lib/tailscale` (managed by
  `tailscaled`), never in `plugindata/`, so your WireGuard key is never copied into an FPP
  config backup. After a major OS upgrade that wipes it, one click (**Repair** → **Connect**)
  re-enrolls the player.
- **Uninstalling** the plugin leaves the Tailscale client installed and the node on your
  tailnet (you stay in control from the admin console) and keeps your settings in
  `plugindata/fpp-Tailscale/`.

## Roadmap

- **Subnet router for your show network** — advertise the player's private show segment so
  every pixel controller behind it is reachable over the tailnet (pairs with a guided
  show-network setup).

## License

[PolyForm Noncommercial License 1.0.0](./LICENSE) — free for hobby, personal, and
noncommercial show use.

---

*Part of the Iconic Lightshows family of FPP plugins.*
