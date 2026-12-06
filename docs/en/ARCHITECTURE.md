[English](ARCHITECTURE.md) | [Русский](../ru/ARCHITECTURE.md)

# Architecture

## Overview

```
LuCI (main.js + i18n.js) ──ubus──▶ rpcd (/usr/libexec/rpcd/wrtgate)
                                          │
CLI (/usr/bin/wrtgate) ───────────────────┼──▶ UCI (/etc/config/wrtgate) & /etc/wrtgate/secret
                                          │
procd (/etc/init.d/wrtgate) ──▶ supervisor.sh ──▶ sshpass -f secret ssh -F ssh_config ──▶ [socat SOCKS5] ──▶ VPS
                                     ▲
hotplug (90-wrtgate, SIGUSR1) ───────┘
```

## File Layout on Router

- `/etc/config/wrtgate` — UCI configuration (preserved across `sysupgrade` via `/lib/upgrade/keep.d/wrtgate`).
- `/etc/wrtgate/` (`0700`) — `secret` (`0600`), `known_hosts` (for `tofu`), `deps-installed`.
- `/var/run/wrtgate/` (`0700`, tmpfs) — `status` (atomic `key=value`), `ssh_config`, `connected` marker, `ssh.err`.
- `/var/log/wrtgate.log` & `.1` (tmpfs) — event log with size-based rotation (`log_max_kb`, default 64 KB).

## Supervisor State Machine

1. Loads and validates UCI config (`validate_config` rejects unsafe characters, invalid ports/hosts, equal remote ports).
2. If `enabled=0` → `stopped` (`isleep_forever`, 0% CPU).
3. If `vps_host` or `secret` missing → `unconfigured` (`isleep_forever`).
4. If `use_socks=1` and `/proc/net/tcp{,6}` shows local SOCKS port is not listening (`0A`) → `proxy_unavailable` (sleeps 10s, 0 VPS requests).
5. Launches `sshpass -f /etc/wrtgate/secret ssh -F /var/run/wrtgate/ssh_config -N -T wrtgate-target`.
6. Confirms connection when `LocalCommand` creates `/var/run/wrtgate/connected` and process stays alive ≥ 5s → `connected` (`wait $pid`, 0% CPU).
7. On exit: classifies error (`E_AUTH`, `E_HOSTKEY`, `E_FORWARD`, `E_NETWORK`, `E_UNKNOWN`), cleans up orphan `ssh`/`socat` processes by `-F /var/run/wrtgate/ssh_config` marker.
   - `E_AUTH` / `E_HOSTKEY` → stops retrying until `SIGHUP` (config change / manual connect / host key reset).
   - Other errors → exponential backoff (`backoff_min` to `backoff_max` + 0–10% jitter).

## ubus API (`wrtgate`)

- Read: `status`, `get_log`, `version`
- Write: `connect`, `disconnect`, `restart`, `set_password`, `clear_log`, `reset_hostkey`
- Passwords are write-only and never returned by `status`, `config`, or logs.
