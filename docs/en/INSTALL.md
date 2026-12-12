[English](INSTALL.md) | [Русский](../ru/INSTALL.md)

# Installation

## Requirements

- **OpenWrt 24.10.x** (`opkg`) or **OpenWrt 25.x** (`apk`).
- **Supported architectures**: packages are `all` (architecture-independent). Runtime dependencies (`openssh-client`, `sshpass`, `socat`, `jshn`, `rpcd`, `luci-base`) are available in official OpenWrt feeds for `x86_64`, `aarch64_*`, `arm_cortex-a*`, `mips_24kc`, `mipsel_24kc`, `mipsel_74kc`, and others.
- **Flash space**: WrtGate itself is small (≤ ~100 KB), but `openssh-client` + `socat` + `sshpass` require roughly **1.5–2 MB** of free `/overlay` space. On 4 MB / 8 MB flash devices, check `df -h /overlay` before installing; `install.sh` warns if free space is below ~2 MB.

## Standard Installation

```sh
wget -qO- https://github.com/platonovap/wrtgate/releases/latest/download/install.sh | sh
```

## If GitHub Is Blocked

### Option 1: Mirror
> **Security note:** Third-party GitHub mirrors proxy downloads through an external server. Use only mirrors you trust, or prefer the offline method below.

```sh
export GITHUB_MIRROR=https://gh-proxy.com/https://github.com
wget -qO- $GITHUB_MIRROR/platonovap/wrtgate/releases/latest/download/install.sh | sh
```

### Option 2: Local Proxy (e.g. sing-box mixed port)
```sh
export PROXY=http://127.0.0.1:1085
wget -qO- https://github.com/platonovap/wrtgate/releases/latest/download/install.sh | sh
```

### Option 3: Offline Installation
Download `install.sh` and the packages (`wrtgate_<ver>-r1_all.ipk` + `luci-app-wrtgate_<ver>-r1_all.ipk` or `wrtgate-bundle-ipk.tar.gz` for 24.x; `wrtgate-bundle-apk.tar.gz` for 25.x) on your PC, then copy to the router:
```sh
# OpenWrt 24.x (directly from .ipk)
scp wrtgate_1.0.3-r1_all.ipk luci-app-wrtgate_1.0.3-r1_all.ipk install.sh root@192.168.1.1:/tmp/
ssh root@192.168.1.1 'sh /tmp/install.sh --local /tmp/wrtgate_1.0.3-r1_all.ipk'

# OpenWrt 25.x (or .tar.gz bundle)
scp wrtgate-bundle-apk.tar.gz install.sh root@192.168.1.1:/tmp/
ssh root@192.168.1.1 'sh /tmp/install.sh --local /tmp/wrtgate-bundle-apk.tar.gz'
```

### Option 4: Skip `opkg update` / `apk update` and Dependencies
If package indexes are already up to date, OpenWrt feeds are unreachable, or dependencies are pre-installed, pass `--no-update` and/or `--no-deps`:
```sh
# Skip package index update
wget -qO- https://github.com/platonovap/wrtgate/releases/latest/download/install.sh | sh -s -- --no-update

# Skip index update and dependency installation
wget -qO- https://github.com/platonovap/wrtgate/releases/latest/download/install.sh | sh -s -- --no-update --no-deps

# Combined with a local bundle
sh /tmp/install.sh --local /tmp/wrtgate-bundle-ipk.tar.gz --no-update --no-deps
```
> **Note:** When installed with `--no-deps`, the LuCI UI will warn you if any required runtime dependencies (`openssh-client`, `sshpass`, `socat`) are missing.

## Migration from Legacy `ssh.sh` / `/root/tunnel.sh`

By default, `install.sh` detects `/root/tunnel.conf` and `/root/tunnel.sh`:
1. Stops the old `tunnel.sh` and `ssh` processes.
2. Removes the startup line from `/etc/rc.local`.
3. Imports `VPS_IP`, `VPS_PORT`, `VPS_USER`, `LOCAL_SOCKS_PORT`, `REMOTE_LUCI_PORT`, `REMOTE_SSH_PORT` into `/etc/config/wrtgate`, and `VPS_PASS` into `/etc/wrtgate/secret` (`0600`).
4. Renames the old files to `*.migrated`.

Pass `--no-migrate` to skip migration.

## Upgrade & Uninstall

```sh
# Upgrade
sh install.sh upgrade

# Uninstall (keeps config)
sh install.sh uninstall

# Uninstall and remove config, secret, known_hosts, logs
sh install.sh uninstall --purge

# Also remove dependencies installed by WrtGate
sh install.sh uninstall --purge --remove-deps
```
