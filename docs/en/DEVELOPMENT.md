[English](DEVELOPMENT.md) | [Русский](../ru/DEVELOPMENT.md)

# Development

## Repository Structure

- `packages/wrtgate/` — core package (`common.sh`, `supervisor.sh`, `init.d`, `hotplug`, `rpcd`, CLI, UCI).
- `packages/luci-app-wrtgate/` — LuCI JS UI (`main.js`, `i18n.js`), `menu.d`, `acl.d`.
- `install.sh` — OpenWrt installer/upgrader/uninstaller.
- `vps/setup-vps.sh` — VPS setup script (Bash 4+).
- `scripts/` — `set-version.sh`, `build-bundles.sh`, `check-i18n.sh`.
- `tests/` — unit and mocked integration tests.
- `.github/workflows/` — `build.yml`, `ci.yml`, `release.yml`.

## Running Tests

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

## Building with OpenWrt SDK

In CI, `openwrt/gh-action-sdk` builds both `24.10` (`.ipk`) and `25.12` (`.apk`) with `FEED_DIR=packages` and `PACKAGES="wrtgate luci-app-wrtgate"`.

## Adding a New Language

1. Add a language key (e.g. `de`) to `dictionaries` in `packages/luci-app-wrtgate/htdocs/luci-static/resources/wrtgate/i18n.js`.
2. Add the option in `main.js` (`oLang.value(...)`) and `validate_value` in `common.sh`.
3. Run `sh scripts/check-i18n.sh` to verify key parity.

## Manual Verification Checklist (Real Hardware)

- [ ] **Not executed**: Install `.ipk` on real OpenWrt 24.10.x router and `.apk` on OpenWrt 25.x router.
- [ ] **Not executed**: Verify LuCI UI rendering, instant language switch, and `poll` pause when tab is hidden.
- [ ] **Not executed**: Verify E2E tunnel with real `sing-box` SOCKS5 (`1085`) and VPS (`setup-vps.sh` on Debian/Ubuntu/RHEL).
- [ ] **Not executed**: Measure actual RSS and CPU in `connected` state on target router.
