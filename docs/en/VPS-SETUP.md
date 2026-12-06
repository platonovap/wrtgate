[English](VPS-SETUP.md) | [Русский](../ru/VPS-SETUP.md)

# VPS Setup (`vps/setup-vps.sh`)

`setup-vps.sh` prepares a Debian, Ubuntu, or RHEL-family (RHEL, CentOS Stream, Rocky, AlmaLinux, Fedora) VPS to accept reverse SSH port forwards from WrtGate.

- **Does not change your sshd listening port** (safe with Ubuntu 22.10+/24.04 `ssh.socket`).
- Opens your existing `sshd` port in the firewall **before** adding WrtGate rules.
- Writes `Match User` configuration to `/etc/ssh/sshd_config.d/50-wrtgate.conf` (or a `# BEGIN wrtgate` block at the end of `/etc/ssh/sshd_config`), validates with `sshd -t`, and reloads `ssh`/`sshd` without dropping active sessions.

## Remote & Interactive Launch

```sh
# 1. Directly on the VPS (interactive, reads from /dev/tty)
curl -fsSL https://github.com/platonovap/wrtgate/releases/latest/download/setup-vps.sh | sudo bash

# 2. Directly on the VPS via GitHub mirror
curl -fsSL https://gh-proxy.com/https://github.com/platonovap/wrtgate/releases/latest/download/setup-vps.sh | sudo bash

# 3. From your PC to a remote VPS (copies script and runs with tty)
./setup-vps.sh --remote root@203.0.113.10 -p 22

# 4. Manual copy & run
scp setup-vps.sh root@VPS:/tmp/ && ssh -t root@VPS 'bash /tmp/setup-vps.sh'
```

## CLI Options

```
--non-interactive              Use options / defaults without prompts
--user <name>                  Tunnel SSH user (default: root)
--create-user                  Create dedicated nologin user
--password-prompt              Prompt for user password
--password-random              Generate random password (printed once)
--luci-port <8088>             Remote LuCI forwarded port
--ssh-fwd-port <2222>          Remote SSH forwarded port
--allow-from <CIDR[,CIDR...]>  Restrict source IPs allowed to access forwarded ports
--firewall auto|ufw|firewalld|iptables|nftables|none
--fail2ban skip|show|ignore=<IP,...>
--lang en|ru  --yes  --dry-run
--status                       Show sshd effective config, listening ports, firewall, fail2ban
--uninstall                    Revert WrtGate sshd and firewall changes
--remote [user@]host [-p port]
```

## Security Notes

> [!WARNING]
> By default, forwarded ports listen on `0.0.0.0` (accessible from the internet). Use `--allow-from <your-IP/CIDR>` or your cloud provider's Security Groups to restrict who can reach ports `8088` and `2222`.
> Using a dedicated user (`--user wrtgate --create-user`) adds `PermitListen` and `PermitTTY no`, preventing interactive shell access on the VPS.

## Minimal Manual Configuration

If you prefer to configure your VPS manually, add to `/etc/ssh/sshd_config` (or `/etc/ssh/sshd_config.d/50-wrtgate.conf`):

```sshconfig
Match User wrtgate
    GatewayPorts clientspecified
    AllowTcpForwarding remote
    PasswordAuthentication yes
    PermitListen 0.0.0.0:8088 0.0.0.0:2222
    PermitTTY no
    X11Forwarding no
    AllowAgentForwarding no
    ClientAliveInterval 30
    ClientAliveCountMax 3
```
Then run `sshd -t && systemctl reload ssh` (or `sshd` on RHEL), and allow TCP ports `8088` and `2222` in your firewall (and SELinux `semanage port -a -t ssh_port_t -p tcp 8088` on RHEL enforcing).
