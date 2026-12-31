# Remote Access for FPP

Reach your [FPP](https://github.com/FalconChristmas/fpp) show player from anywhere by joining it to your own
private [Tailscale](https://tailscale.com) or [ZeroTier](https://zerotier.com) network. You don't need port
forwarding or a static IP address, and it works on mobile and shared connections.

You need your own Tailscale or ZeroTier account. This is an independent plugin, not affiliated with or endorsed
by Tailscale Inc. or ZeroTier, Inc.

## Set it up

Needs FPP 10.6 or later. Install **Remote Access** from FPP's Plugin Manager, then open
**Status/Control > Remote Access**:

1. Choose Tailscale or ZeroTier, and click **Install**.
2. Click **Connect**. For ZeroTier, enter your Network ID first.
3. Approve the player. With Tailscale, open the link or scan the code. With ZeroTier, authorize its Node ID in
   ZeroTier Central.
4. Open the address shown on the page from any device on the same network.

## Good to know

- **Who can reach the player:** every device and person on that network can open FPP's web pages. FPP has no
  password unless you set one.
- **When it runs:** the connection starts at every boot and stays up while FPP is stopped, so you can still get in
  to fix things. **Disconnect** stops it and keeps the sign-in. **Sign out** deletes the sign-in too.
- **FPP OS upgrades** remove the VPN client. If the player was connected, the plugin reinstalls it at the next
  start and reconnects with the same sign-in. This needs internet, and can take several minutes on a small board.
- **Don't use Reinstall or Reinstall All over the VPN.** Do it from your home network. A Reinstall removes the VPN
  client and turns the connection off partway, so the plugin may not be put back until you do it again at home.
  Afterwards, click **Connect** or restart FPP; it's the same device, with no new approval. Updates keep the
  connection.
- **The sign-in is a private key.** A copy is in `plugindata/fpp-RemoteAccess/`. FPP's settings backup doesn't
  include it, but a File Copy of `plugindata` does, so keep that private. It only works on the player it came
  from: another player that gets the copy stays disconnected until you click Connect on it.
- **Tailscale sign-ins expire**, after 180 days by default. The page then asks you to connect again. You can turn
  off key expiry for the player in Tailscale's admin console.
- **Reaching other controllers** on your show network through the player isn't supported.
- **Already have Tailscale or ZeroTier on the player?** If this plugin didn't install it, the plugin leaves it alone.
- **Shared with something else?** Disconnect and Sign out also stop anything else on the player that uses the same
  Tailscale, such as a Funnel link. Uninstalling leaves Tailscale in place if the `fpp-tailscale` plugin is
  installed, or if a Tailscale Serve or Funnel link is set up.
- **Uninstalling** otherwise signs the player out and removes the client. If you're connected through the VPN at the time,
  you lose that connection.

If something goes wrong, the page shows the reason, and the log is `plugin-fpp-RemoteAccess.log`.

## License

[PolyForm Noncommercial License 1.0.0](LICENSE): free for hobby, personal and other noncommercial use.
