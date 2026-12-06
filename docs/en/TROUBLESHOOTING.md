[English](TROUBLESHOOTING.md) | [Русский](../ru/TROUBLESHOOTING.md)

# Troubleshooting

| Symptom | Cause | Solution |
|---|---|---|
| State `auth_failed` (`E_AUTH`) | Incorrect `vps_user` or password; retries stopped to prevent fail2ban ban | Check `vps_user` and re-enter password in LuCI (**Settings**) or `wrtgate passwd`, then click **Connect** |
| State `waiting` with `E_FORWARD` | Old SSH session on VPS is still holding `8088` or `2222` | Ensure `ClientAliveInterval 30` and `ClientAliveCountMax 3` are set on VPS (`setup-vps.sh`); WrtGate will automatically reconnect once the stale socket closes |
| State `proxy_unavailable` (`E_NOPROXY`) | `use_socks=1` but nothing is listening on `socks_host:socks_port` (e.g. `127.0.0.1:1085`) | Start `sing-box` / `forkop` or disable **Use local SOCKS5 proxy** if connecting directly |
| State `hostkey_changed` (`E_HOSTKEY`) | VPS host key changed while `host_key_check=tofu` | Verify the VPS was reinstalled/rekeyed legitimately, then click **Reset Host Key** (or run `wrtgate reset-hostkey`) |
| VPS IP banned by `fail2ban` | Previous repeated failed logins from `ssh.sh` or wrong password | Unban router/VPS exit IP: `fail2ban-client set sshd unbanip <IP>`, or add to `ignoreip` via `setup-vps.sh --fail2ban ignore=<IP>` |
| `opkg`/`apk` fails with no space | Flash `/overlay` is full (< 2 MB free) | Remove unused packages or use a device/extroot with more storage |
| LuCI does not show **WrtGate** menu | Stale LuCI cache or `rpcd` not reloaded | Run `/etc/init.d/rpcd reload && rm -f /tmp/luci-indexcache* /tmp/luci-modulecache/*` and refresh browser |
| Forwarded ports unreachable from PC | VPS firewall or cloud Security Group blocks `8088`/`2222`, or `GatewayPorts` is `no` | Run `setup-vps.sh --status` on VPS, check `ss -ltnp`, and check cloud provider firewall |
