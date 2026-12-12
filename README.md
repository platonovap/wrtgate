[English](README.md) | [Русский](README.ru.md)

# WrtGate

**WrtGate** is a lightweight reverse SSH tunnel manager for OpenWrt routers (`24.10.x` with `opkg` and `25.x` with `apk`), featuring a LuCI web interface (`en`/`ru`), CLI, automatic installer with migration from legacy `tunnel.sh`, and an interactive VPS setup script.

## Key Features

- **Reverse SSH forwarding** of router LuCI (`8088 -> 127.0.0.1:80`) and SSH (`2222 -> 127.0.0.1:22`) to your VPS, optionally through a local SOCKS5 proxy (e.g., `sing-box` / `forkop` on port `1085`).
- **Fail2ban-safe reconnects**: exponential backoff on network errors, immediate stop on `E_AUTH` (invalid credentials) or `E_HOSTKEY` (host key mismatch in `tofu` mode), and zero VPS attempts while local SOCKS5 is unavailable.
- **Minimal resource footprint**: POSIX `sh` / BusyBox `ash` supervisor under `procd` (`nice 10`), `wait`-blocked when connected (~0% CPU), logs in `tmpfs` with size rotation.
- **Security**: password stored only in `/etc/wrtgate/secret` (`0600`), never exposed via CLI, `uci export`, LuCI, or logs.
- **Bilingual UI & CLI**: `en` and `ru` with instant switching in LuCI.

## Quick Start

### 1. Prepare your VPS
```sh
curl -fsSL https://github.com/platonovap/wrtgate/releases/latest/download/setup-vps.sh | sudo bash
```

### 2. Install on OpenWrt Router
```sh
wget -qO- https://github.com/platonovap/wrtgate/releases/latest/download/install.sh | sh
```
Or skip `opkg update`/`apk update` and dependency installation:
```sh
wget -qO- https://github.com/platonovap/wrtgate/releases/latest/download/install.sh | sh -s -- --no-update --no-deps
```
Then open LuCI: **Services → WrtGate** (`http://<router-ip>/cgi-bin/luci/admin/services/wrtgate`).

## Documentation

| Document | Description |
|---|---|
| [Installation](docs/en/INSTALL.md) | Requirements, install/upgrade/uninstall, mirror/proxy/offline, migration |
| [Usage](docs/en/USAGE.md) | Initial setup, defaults, LuCI tabs, CLI, logs |
| [VPS Setup](docs/en/VPS-SETUP.md) | `setup-vps.sh` options, remote run, manual sshd/firewall config |
| [Troubleshooting](docs/en/TROUBLESHOOTING.md) | Common errors (`E_AUTH`, `E_FORWARD`, fail2ban, etc.) |
| [Architecture](docs/en/ARCHITECTURE.md) | State machine, file formats, ubus API, security |

## License

MIT — see [LICENSE](LICENSE).
