[English](../en/VPS-SETUP.md) | [Русский](VPS-SETUP.md)

# Настройка VPS (`vps/setup-vps.sh`)

Скрипт `setup-vps.sh` готовит VPS на базе Debian, Ubuntu или RHEL-семейства (RHEL, CentOS Stream, Rocky, AlmaLinux, Fedora) к приёму обратных SSH-пробросов от WrtGate.

- **Не меняет порт `sshd`** (безопасно для Ubuntu 22.10+/24.04 с `ssh.socket`).
- **Сначала** разрешает текущий порт `sshd` в firewall, и только затем открывает порты пробросов.
- Пишет блок `Match User` в `/etc/ssh/sshd_config.d/50-wrtgate.conf` (или `# BEGIN wrtgate` в конец `sshd_config`), проверяет через `sshd -t` и делает `reload` без разрыва текущих сессий.

## Способы запуска

```sh
# 1. Напрямую на VPS (интерактивно, чтение из /dev/tty)
curl -fsSL https://github.com/platonovap/wrtgate/releases/latest/download/setup-vps.sh | sudo bash

# 2. Напрямую на VPS через зеркало GitHub
curl -fsSL https://gh-proxy.com/https://github.com/platonovap/wrtgate/releases/latest/download/setup-vps.sh | sudo bash

# 3. Удалённый запуск с вашего ПК на VPS (скрипт сам копирует себя и запускает с tty)
./setup-vps.sh --remote root@203.0.113.10 -p 22

# 4. Вручную
scp setup-vps.sh root@VPS:/tmp/ && ssh -t root@VPS 'bash /tmp/setup-vps.sh'
```

## Опции CLI

```
--non-interactive              Без интерактивных вопросов
--user <name>                  Пользователь SSH (по умолчанию: root)
--create-user                  Создать выделенного пользователя с nologin
--password-prompt              Запросить пароль
--password-random              Сгенерировать случайный пароль (выводится один раз)
--luci-port <8088>             Порт проброса LuCI
--ssh-fwd-port <2222>          Порт проброса SSH
--allow-from <CIDR[,CIDR...]>  Ограничить доступ к пробросам по IP/CIDR
--firewall auto|ufw|firewalld|iptables|nftables|none
--fail2ban skip|show|ignore=<IP,...>
--lang en|ru  --yes  --dry-run
--status                       Показать состояние sshd, портов, firewall, fail2ban
--uninstall                    Откатить изменения WrtGate на VPS
--remote [user@]host [-p port]
```

## Безопасность

> [!WARNING]
> По умолчанию проброшенные порты слушают `0.0.0.0` (доступны из интернета). Рекомендуется указать `--allow-from <ваш-IP/CIDR>` или ограничить доступ в Security Groups облачного провайдера.
> Выделенный пользователь (`--user wrtgate --create-user`) получает `PermitListen` и `PermitTTY no`, что запрещает ему интерактивный shell на VPS.

## Минимальная ручная настройка

Добавьте в `/etc/ssh/sshd_config` (или `/etc/ssh/sshd_config.d/50-wrtgate.conf`):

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
Затем выполните `sshd -t && systemctl reload ssh` (или `sshd` на RHEL) и откройте TCP-порты `8088`, `2222` в firewall (а на RHEL с SELinux enforcing — `semanage port -a -t ssh_port_t -p tcp 8088`).
