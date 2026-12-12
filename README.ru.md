[English](README.md) | [Русский](README.ru.md)

# WrtGate

**WrtGate** — лёгкое приложение для организации постоянного обратного SSH-туннеля с роутера OpenWrt (`24.10.x` с `opkg` и `25.x` с `apk`) к вашему VPS: с веб-интерфейсом LuCI (`en`/`ru`), CLI, автоустановщиком (включая миграцию со старого `tunnel.sh`) и интерактивным скриптом настройки VPS.

## Основные возможности

- **Обратный проброс** веб-панели LuCI (`8088 -> 127.0.0.1:80`) и SSH роутера (`2222 -> 127.0.0.1:22`) на VPS, в том числе через локальный SOCKS5-прокси (`sing-box` / `forkop` на порту `1085`).
- **Защита от бана fail2ban**: экспоненциальный backoff при сетевых сбоях, мгновенная остановка повторов при `E_AUTH` (неверный пароль) или `E_HOSTKEY` (смена ключа в режиме `tofu`), отсутствие обращений к VPS пока недоступен локальный SOCKS5.
- **Минимальная нагрузка**: supervisor на POSIX `sh` / BusyBox `ash` под `procd` (`nice 10`), в состоянии `connected` спит в `wait` (~0% CPU), лог в `tmpfs` с ротацией.
- **Безопасность**: пароль хранится только в `/etc/wrtgate/secret` (`0600`) и никогда не попадает в аргументы процессов, `uci export`, LuCI или логи.
- **Два языка**: `en` и `ru` с мгновенным переключением в LuCI.

## Быстрый старт

### 1. Настройка VPS
```sh
curl -fsSL https://github.com/platonovap/wrtgate/releases/latest/download/setup-vps.sh | sudo bash
```

### 2. Установка на роутер OpenWrt
```sh
wget -qO- https://github.com/platonovap/wrtgate/releases/latest/download/install.sh | sh
```
Либо без вызова `opkg update`/`apk update` и без установки зависимостей:
```sh
wget -qO- https://github.com/platonovap/wrtgate/releases/latest/download/install.sh | sh -s -- --no-update --no-deps
```
После установки откройте в LuCI: **Службы → WrtGate** (`http://<IP-роутера>/cgi-bin/luci/admin/services/wrtgate`).

## Документация

| Раздел | Описание |
|---|---|
| [Установка](docs/ru/INSTALL.md) | Требования, установка/обновление/удаление, зеркало/прокси/офлайн, миграция |
| [Использование](docs/ru/USAGE.md) | Настройка, значения по умолчанию, вкладки LuCI, CLI, логи |
| [Настройка VPS](docs/ru/VPS-SETUP.md) | Опции `setup-vps.sh`, удалённый запуск, ручная настройка sshd/firewall |
| [Устранение неполадок](docs/ru/TROUBLESHOOTING.md) | Симптомы и решения (`E_AUTH`, `E_FORWARD`, fail2ban и др.) |
| [Архитектура](docs/ru/ARCHITECTURE.md) | Автомат состояний, форматы файлов, ubus API, безопасность |

## Лицензия

MIT — см. [LICENSE](LICENSE).
