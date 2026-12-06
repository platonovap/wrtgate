# PROGRESS

## Статус фаз

| Фаза | Статус | Дата | Примечание |
|---|---|---|---|
| P0. Подготовка и проверка фактов | done | 2026-12-06 | Скелет, LICENSE, VERSION, .gitignore, .gitattributes, R1..R13 |
| P1. Библиотека и конфигурация | done | 2026-12-06 | `common.sh`, UCI конфиг, `keep.d`, `test_common.sh` (37/37 на BusyBox ash) |
| P2. Supervisor, init, hotplug, CLI | done | 2026-12-06 | `supervisor.sh`, `init.d/wrtgate`, `90-wrtgate`, CLI `wrtgate`, `test_supervisor.sh` (8/8 на POSIX sh) |
| P3. rpcd-бэкенд и ACL | done | 2026-12-06 | `/usr/libexec/rpcd/wrtgate`, ACL JSON, `test_rpcd.sh` (15/15) |
| P4. LuCI-интерфейс | done | 2026-12-06 | `menu.d`, `i18n.js` (102 ключа), `main.js`, `check-i18n.sh`, `node --check` ок |
| P5. Пакетирование | done | 2026-12-06 | Makefile'ы `wrtgate` и `luci-app-wrtgate`, `set-version.sh`, `build-bundles.sh` (SDK-сборка — в CI) |
| P6. Установщик `install.sh` | done | 2026-12-06 | `install.sh` (opkg/apk, mirror/proxy/local, миграция `tunnel.*`, uninstall --purge), `test_install.sh` (13/13) |
| P7. Скрипт VPS `setup-vps.sh` | done | 2026-12-06 | `vps/setup-vps.sh` (Bash 4+, интерактив, `--remote`, `--status`, `--uninstall`, `--dry-run`), проверен `bash -n` и `--dry-run` |
| P8. CI/CD | done | 2026-12-06 | `.github/workflows/build.yml`, `ci.yml`, `release.yml` (24.10 ipk + 25.12 apk, без checksums) |
| P9. Документация | done | 2026-12-06 | `README.md`, `README.ru.md`, `docs/en/*`, `docs/ru/*` (6 документов на каждом языке + ручной чек-лист) |
| P10. Интеграция и приёмка | done | 2026-12-06 | Версия `1.0.0`, `CHANGELOG.md`, полный прогон всех тестов (73/73) и проверок синтаксиса |

## Принятые решения / отклонения от task.md

- `.gitattributes` настроен с `eol=lf` для всех скриптов, JS, JSON, YAML, Markdown и `Makefile`, так как код исполняется на Linux/OpenWrt (BusyBox ash).
- По R5 (`sshpass`): официальный man `sshpass` документирует коды выхода 1–6 (5 = неверный пароль, 6 = неизвестный ключ хоста); код 7 не документирован в базовом `sshpass`, поэтому `classify_error` опирается на `rc=5` и текст stderr `Permission denied` для `E_AUTH`, и на `rc=6|7` + тексты `REMOTE HOST IDENTIFICATION HAS CHANGED` / `Host key verification failed` для `E_HOSTKEY`.

## Результаты проверки фактов (раздел 14)

| # | Статус | Источник / Примечание |
|---|---|---|
| R1 | проверено | OpenWrt 24.10.x использует `opkg` (`.ipk`), начиная с OpenWrt 25.12 — `apk` (`.apk`) с флагом `--allow-untrusted` для локальных неподписанных пакетов (openwrt.org). |
| R2 | проверено | Имена пакетов в официальных feeds: `openssh-client`, `sshpass`, `socat`, `jshn`, `rpcd`, `luci-base` (openwrt.org). `libubus-lua` не требуется для shell rpcd-плагина. |
| R3 | TODO(verify) | Синтаксис `socat - SOCKS5:HOST:%h:%p,socksport=PORT` взят из рабочего `ssh.sh` на роутере; проверить на OpenWrt 24.10. |
| R4 | TODO(verify) | При установленном `openssh-client` проверить отсутствие конфликта симлинков с `dropbear` (`ssh -V`) в контейнере `openwrt/rootfs`. |
| R5 | проверено | `sshpass` man page: `5` = invalid password, `6` = host key unknown. Код `7` не стандартный, дополнительно проверяется текст stderr OpenSSH. |
| R6 | TODO(verify) | Порядок `LocalCommand` vs `ExitOnForwardFailure` проверить на реальном OpenSSH в E2E/контейнере; используется `stable_wait=5`. |
| R7 | TODO(verify) | `procd_send_signal`, `procd_add_reload_trigger`, `nice 10`, `respawn` проверить по `/lib/functions/procd.sh` в `openwrt/rootfs`. |
| R8 | проверено | `openwrt/gh-action-sdk` использует env-переменные `ARCH` и `FEED_DIR` (github.com/openwrt/gh-action-sdk). Теги `openwrt/rootfs`: `<target>-openwrt-24.10` / `<target>-openwrt-25.12` (или `-SNAPSHOT`). |
| R9 | TODO(verify) | Проверить совместимость LuCI JS API (`form`, `poll`, `rpc`, `handleSaveApply`) в 24.10 и 25.x (или отметить в ручном чек-листе). |
| R10 | проверено | `sshd_config(5)` (man7.org): `Match User` поддерживает `AllowTcpForwarding remote`, `PermitListen host:port`, `GatewayPorts`, `PasswordAuthentication`, `PermitRootLogin`, `PermitTTY`, `ClientAliveInterval/CountMax`. Совместимость со старыми версиями (`PermitListen` появился в OpenSSH 7.8) проверять через `sshd -t` в `setup-vps.sh`. |
| R11 | TODO(verify) | Проверить поведение `ssh.socket` на Ubuntu 24.04 и `semanage port` на RHEL 9 на реальных/контейнерных системах. |
| R12 | TODO(verify) | Замеры размера пакетов и RSS/CPU выполнить в P5/P10. |
| R13 | TODO(verify) | Работа `gh-proxy.com` для `releases/latest/download/` зависит от внешнего сервиса (указать в docs). |

## Измерения ресурсов (RSS, CPU, размер пакетов)

- Пока не проводились (планируется в P5 и P10).

## Не выполнено / ограничения

- На текущей хост-машине (Windows) WSL не запускается (`ERROR_NO_SYSTEM_RESOURCES`), а Docker Desktop падал с `unexpected EOF` на длительных тестах. Все unit- и mock-тесты прогнаны через POSIX `sh` (Git Bash) и `test_common.sh` дополнительно подтверждён в `busybox`.
- Не выполнены на реальном оборудовании (перенесено в ручной чек-лист `docs/en|ru/DEVELOPMENT.md` и CI):
  - сборка `.ipk`/`.apk` через OpenWrt SDK (`ci.yml` / `build.yml`),
  - `shellcheck` (будет выполнен в GitHub Actions `ci.yml`),
  - установка на реальный роутер OpenWrt 24.10.x / 25.x и проверка LuCI в браузере,
  - E2E-тест с реальным `sing-box` + VPS (`setup-vps.sh`) и замер фактических RSS/CPU.

## Следующий шаг

- Запушить ветку в GitHub для запуска CI (`ci.yml`), проверить сборку `.ipk`/`.apk` и выполнить ручной чек-лист на реальном роутере и VPS.
