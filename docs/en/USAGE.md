[English](USAGE.md) | [Русский](../ru/USAGE.md)

# Usage

## Default Values

| Setting | Default | Description |
|---|---|---|
| `vps_port` | `22` | SSH port on the VPS |
| `vps_user` | `root` | SSH username on the VPS |
| `use_socks` | `1` | Route SSH through local SOCKS5 proxy |
| `socks_host` | `127.0.0.1` | Local SOCKS5 bind address |
| `socks_port` | `1085` | Local SOCKS5 port |
| `remote_luci_port` | `8088` | Port on VPS forwarded to router LuCI (`127.0.0.1:80`) |
| `remote_ssh_port` | `2222` | Port on VPS forwarded to router SSH (`127.0.0.1:22`) |

## LuCI Web Interface

Open **Services → WrtGate** (`/cgi-bin/luci/admin/services/wrtgate`).

1. **Settings** tab: enter **VPS Host / IP** and **VPS Password**, adjust ports if needed, select UI language (`Auto`, `English`, `Русский`), and click **Save & Apply**.
2. **Status** tab: click **Connect** to enable and start the tunnel. When `connected`, you will see:
   - Connection uptime, session count, and status badge.
   - Direct access endpoints: `http://<VPS>:8088` and `ssh -p 2222 root@<VPS>` (with **Copy** button).
3. **Advanced** tab: local forwarding ports, `remote_bind`, `host_key_check` (`off` or `tofu`), keepalive, timeouts, backoff limits, and log settings.
4. **Log** tab: view the last 200 lines from `/var/log/wrtgate.log`, refresh, clear, or download as a file.

## States & Error Codes

| State | Meaning |
|---|---|
| `stopped` | Disabled (`enabled=0`) |
| `unconfigured` | Missing `vps_host` or password in `/etc/wrtgate/secret` |
| `proxy_unavailable` | `use_socks=1` and local SOCKS5 port is not listening (polled every 10s, zero VPS attempts) |
| `connecting` | SSH process started, waiting for tunnel confirmation |
| `connected` | Tunnel established and active |
| `waiting` | Waiting for exponential backoff timer before next retry |
| `auth_failed` | `E_AUTH`: wrong login/password — retries stopped until config/password changes |
| `hostkey_changed` | `E_HOSTKEY`: VPS host key changed in `tofu` mode — click **Reset Host Key** |

## CLI Reference

```sh
wrtgate status [--json]        # Show status (human-readable or JSON)
wrtgate start                  # Enable and start service
wrtgate stop                   # Disable and stop service
wrtgate restart                # Restart service
wrtgate log [-n N] [-f]        # View or follow log
wrtgate log --clear            # Clear log
wrtgate config                 # Show UCI settings (password hidden)
wrtgate set <key> <value>      # Validate and update UCI option
wrtgate passwd                 # Set VPS password interactively (stty -echo)
wrtgate reset-hostkey          # Remove saved host key (/etc/wrtgate/known_hosts)
wrtgate version | help
```
