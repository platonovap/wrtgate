[English](../en/INSTALL.md) | [Русский](INSTALL.md)

# Установка

## Требования

- **OpenWrt 24.10.x** (`opkg`) или **OpenWrt 25.x** (`apk`).
- **Поддерживаемые архитектуры**: пакеты имеют архитектуру `all`. Зависимости (`openssh-client`, `sshpass`, `socat`, `jshn`, `rpcd`, `luci-base`) доступны в официальных feeds OpenWrt для `x86_64`, `aarch64_*`, `arm_cortex-a*`, `mips_24kc`, `mipsel_24kc`, `mipsel_74kc` и др.
- **Память flash**: сам WrtGate занимает ≤ ~100 КБ, но зависимости (`openssh-client` + `socat` + `sshpass`) требуют около **1.5–2 МБ** свободного места на `/overlay`. На устройствах с 4/8 МБ flash проверьте `df -h /overlay`; `install.sh` выведет предупреждение, если свободно менее ~2 МБ.

## Обычная установка

```sh
wget -qO- https://github.com/platonovap/wrtgate/releases/latest/download/install.sh | sh
```

## Если GitHub заблокирован

### Вариант 1: Зеркало
> **Предупреждение о безопасности:** стороннее зеркало проксирует трафик через внешний сервер. Используйте его осознанно или выбирайте офлайн-установку ниже.

```sh
export GITHUB_MIRROR=https://gh-proxy.com/https://github.com
wget -qO- $GITHUB_MIRROR/platonovap/wrtgate/releases/latest/download/install.sh | sh
```

### Вариант 2: Локальный прокси (например, mixed-порт sing-box)
```sh
export PROXY=http://127.0.0.1:1085
wget -qO- https://github.com/platonovap/wrtgate/releases/latest/download/install.sh | sh
```

### Вариант 3: Офлайн-установка
Скачайте `install.sh` и нужный бандл (`wrtgate-bundle-ipk.tar.gz` для 24.x или `wrtgate-bundle-apk.tar.gz` для 25.x) на ПК и скопируйте на роутер:
```sh
scp wrtgate-bundle-apk.tar.gz install.sh root@192.168.1.1:/tmp/
ssh root@192.168.1.1 'sh /tmp/install.sh --local /tmp/wrtgate-bundle-apk.tar.gz'
```

## Миграция со старого `ssh.sh` / `/root/tunnel.sh`

По умолчанию `install.sh` находит `/root/tunnel.conf` и `/root/tunnel.sh`:
1. Останавливает старый процесс `tunnel.sh` и `ssh`.
2. Удаляет строку автозапуска из `/etc/rc.local`.
3. Переносит `VPS_IP`, `VPS_PORT`, `VPS_USER`, `LOCAL_SOCKS_PORT`, `REMOTE_LUCI_PORT`, `REMOTE_SSH_PORT` в `/etc/config/wrtgate`, а `VPS_PASS` — в `/etc/wrtgate/secret` (`0600`).
4. Переименовывает старые файлы в `*.migrated`.

Чтобы пропустить миграцию, передайте `--no-migrate`.

## Обновление и удаление

```sh
# Обновление
sh install.sh upgrade

# Удаление (с сохранением настроек)
sh install.sh uninstall

# Полное удаление (конфиг, secret, known_hosts, логи)
sh install.sh uninstall --purge

# Также удалить зависимости, поставленные установщиком
sh install.sh uninstall --purge --remove-deps
```
