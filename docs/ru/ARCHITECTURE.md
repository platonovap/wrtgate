[English](../en/ARCHITECTURE.md) | [Русский](ARCHITECTURE.md)

# Архитектура

## Схема взаимодействия

```
LuCI (main.js + i18n.js) ──ubus──▶ rpcd (/usr/libexec/rpcd/wrtgate)
                                          │
CLI (/usr/bin/wrtgate) ───────────────────┼──▶ UCI (/etc/config/wrtgate) и /etc/wrtgate/secret
                                          │
procd (/etc/init.d/wrtgate) ──▶ supervisor.sh ──▶ sshpass -f secret ssh -F ssh_config ──▶ [socat SOCKS5] ──▶ VPS
                                     ▲
hotplug (90-wrtgate, SIGUSR1) ───────┘
```

## Файлы на роутере

- `/etc/config/wrtgate` — конфиг UCI (сохраняется при `sysupgrade` через `/lib/upgrade/keep.d/wrtgate`).
- `/etc/wrtgate/` (`0700`) — `secret` (`0600`), `known_hosts` (для `tofu`), `deps-installed`.
- `/var/run/wrtgate/` (`0700`, tmpfs) — `status` (атомарно `key=value`), `ssh_config`, маркер `connected`, `ssh.err`.
- `/var/log/wrtgate.log` и `.1` (tmpfs) — журнал событий с ротацией по размеру (`log_max_kb`, по умолчанию 64 КБ).

## Алгоритм `supervisor.sh`

1. Загружает и валидирует UCI (`validate_config` отсекает небезопасные символы, невалидные порты/хосты, совпадение портов).
2. Если `enabled=0` → `stopped` (`isleep_forever`, 0% CPU).
3. Если нет `vps_host` или `secret` → `unconfigured` (`isleep_forever`).
4. Если `use_socks=1` и `/proc/net/tcp{,6}` не показывает слушающий (`0A`) локальный порт SOCKS → `proxy_unavailable` (пауза 10 с, 0 обращений к VPS).
5. Запускает `sshpass -f /etc/wrtgate/secret ssh -F /var/run/wrtgate/ssh_config -N -T wrtgate-target`.
6. Подтверждает подключение, если `LocalCommand` создал `/var/run/wrtgate/connected` и процесс жив ≥ 5 с → `connected` (`wait $pid`, 0% CPU).
7. При завершении классифицирует ошибку (`E_AUTH`, `E_HOSTKEY`, `E_FORWARD`, `E_NETWORK`, `E_UNKNOWN`) и зачищает осиротевшие процессы `ssh`/`socat` по маркеру `-F /var/run/wrtgate/ssh_config`.
   - `E_AUTH` / `E_HOSTKEY` → остановка повторов до `SIGHUP` (смена настроек / ручной запуск / сброс ключа).
   - Остальные ошибки → экспоненциальный backoff (`backoff_min`..`backoff_max` + 0–10% джиттер).

## ubus API (`wrtgate`)

- Чтение: `status`, `get_log`, `version`
- Запись: `connect`, `disconnect`, `restart`, `set_password`, `clear_log`, `reset_hostkey`
- Пароль работает только на запись и никогда не возвращается в `status`, `config` или логах.
