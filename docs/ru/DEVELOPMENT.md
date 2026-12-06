[English](../en/DEVELOPMENT.md) | [Русский](DEVELOPMENT.md)

# Разработка

## Структура репозитория

- `packages/wrtgate/` — ядро (`common.sh`, `supervisor.sh`, `init.d`, `hotplug`, `rpcd`, CLI, UCI).
- `packages/luci-app-wrtgate/` — интерфейс LuCI (`main.js`, `i18n.js`), `menu.d`, `acl.d`.
- `install.sh` — установщик/обновление/удаление для OpenWrt.
- `vps/setup-vps.sh` — скрипт настройки VPS (Bash 4+).
- `scripts/` — `set-version.sh`, `build-bundles.sh`, `check-i18n.sh`.
- `tests/` — unit-тесты и тесты с моками.
- `.github/workflows/` — `build.yml`, `ci.yml`, `release.yml`.

## Запуск тестов

```sh
sh tests/test_common.sh
sh tests/test_supervisor.sh
sh tests/test_rpcd.sh
sh tests/test_install.sh
sh scripts/check-i18n.sh
node --check packages/luci-app-wrtgate/htdocs/luci-static/resources/wrtgate/i18n.js
node --check packages/luci-app-wrtgate/htdocs/luci-static/resources/view/wrtgate/main.js
bash -n vps/setup-vps.sh
```

## Сборка через OpenWrt SDK

В CI `openwrt/gh-action-sdk` собирает обе ветки: `24.10` (`.ipk`) и `25.12` (`.apk`) с `FEED_DIR=packages` и `PACKAGES="wrtgate luci-app-wrtgate"`.

## Добавление нового языка

1. Добавьте секцию языка (например, `de`) в `dictionaries` в `packages/luci-app-wrtgate/htdocs/luci-static/resources/wrtgate/i18n.js`.
2. Добавьте пункт в `main.js` (`oLang.value(...)`) и в `validate_value` в `common.sh`.
3. Запустите `sh scripts/check-i18n.sh` для проверки паритета ключей.

## Ручной чек-лист проверки (на реальном оборудовании)

- [ ] **Не выполнено**: установка `.ipk` на реальный роутер OpenWrt 24.10.x и `.apk` на OpenWrt 25.x.
- [ ] **Не выполнено**: проверка интерфейса LuCI, мгновенного переключения языка и паузы `poll` при скрытии вкладки.
- [ ] **Не выполнено**: проверка E2E-туннеля через реальный `sing-box` SOCKS5 (`1085`) и VPS (`setup-vps.sh` на Debian/Ubuntu/RHEL).
- [ ] **Не выполнено**: замер фактического RSS и CPU в состоянии `connected` на целевом роутере.
