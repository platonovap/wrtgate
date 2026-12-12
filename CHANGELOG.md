# Changelog

All notable changes to this project will be documented in this file.

## [1.0.3] - 2026-12-12

### Added
- **Mobile connection profile (`profile = mobile` by default)**: added connection profile presets (`mobile`, `standard`, `custom`) across UCI config, CLI (`wrtgate profile [mobile|standard|show]`, `wrtgate set profile ...`), rpcd `status`, and LuCI Settings/Advanced tabs.
- **Mobile network optimizations**:
  - Updated default timings to `keepalive_count=5`, `connect_timeout=30`, `backoff_min=5`, `backoff_max=60` and enabled `IPQoS none` (`ipqos_none=1`) in generated SSH config.
  - Added fast retry cap (`<= 15s` for the first 12 attempts) on `E_FORWARD`.
  - Protected live/connecting SSH sessions from `SIGUSR1` (`hotplug ifup`) interruptions in `supervisor.sh`.
  - Refined `E_AUTH` error matching (`Permission denied(, please try again| \()`) so non-auth permission errors do not halt retries permanently.
- **VPS stale session reaper (`vps/setup-vps.sh`)**: added `wrtgate-reaper.service` (`/usr/local/sbin/wrtgate-reaper`) to clean up dead sshd tunnel sessions holding forwarded ports after silent mobile link drops, with clean upgrade/uninstall/status support.
- **Seamless upgrades**: `wrtgate` `postinst` automatically migrates untouched pre-1.0.3 defaults to the `mobile` profile while preserving custom settings, and `install.sh` restarts the active service on upgrade.

### Fixed
- **Packaging (`Makefile`, `.github/workflows/build.yml`)**: moved `PKGARCH:=all` inside `define Package/wrtgate` and set `LUCI_PKGARCH:=all` in `luci-app-wrtgate` so `.ipk` builds produce architecture-independent `*_all.ipk` packages compatible with `aarch64_cortex-a53`, `x86_64`, and all other OpenWrt targets.
- **CI/CD build speed (`build.yml`)**: cleared `tmp/.packagedeps` after `make defconfig` to prevent compiling base C dependencies (`libubox`/`rpcd`) for pure-script packages, cutting build time drastically.

## [1.0.2] - 2026-12-12

### Added
- **Installer (`install.sh`)**: added `--no-update` (skip `opkg update` / `apk update`) and `--no-deps` (install without pulling dependencies) flags, documented in `README`, `README.ru.md`, and `INSTALL.md`.
- **rpcd & LuCI**: added runtime dependency checks (`missing_deps` in `wrtgate status` for `openssh-client`, `sshpass`, `socat`), visible warning banner in LuCI Status/Settings tabs, and explicit error handling when `set_password` fails.

### Fixed
- **CI/CD (`build.yml`, `build-bundles.sh`)**: ensured `CONFIG_PACKAGE_wrtgate=m` and `CONFIG_PACKAGE_luci-app-wrtgate=m` are preserved after `make defconfig` and verified that both individual `.ipk` / `.apk` package files are built and published.

## [1.0.1] - 2026-12-06

### Fixed
- **LuCI**: fixed `RPC call to uci/apply failed with ubus code 5` when saving settings with no UCI changes (e.g., updating only the password) by checking `uci.changes()`, calling `uci.apply()` without rollback timer, and ignoring code 5 (`No data`).
- **rpcd**: added `log_msg` entry when VPS password is updated.
- **CI/CD**: replaced full-feed `gh-action-sdk` run with direct `openwrt/sdk` container build + `luci.mk` cache, skipping dependency rebuilds to reduce build time from 25+ minutes to ~1–2 minutes.

## [1.0.0] - 2026-12-06

### Added
- Core `wrtgate` package: POSIX `sh` / BusyBox `ash` supervisor under `procd`, `common.sh`, `init.d/wrtgate`, `hotplug.d/iface/90-wrtgate`, `keep.d/wrtgate`, CLI `/usr/bin/wrtgate`, and `rpcd` ubus plugin.
- `luci-app-wrtgate` package: LuCI JS web interface (`Status`, `Settings`, `Advanced`, `Log` tabs), instant `en`/`ru` i18n, ACL, and menu entry.
- `install.sh`: automated OpenWrt `opkg` (24.10.x) and `apk` (25.x) installer with `GITHUB_MIRROR`, `--proxy`, `--local`, legacy `/root/tunnel.*` migration, and `--purge` / `--remove-deps` uninstall.
- `vps/setup-vps.sh`: interactive and non-interactive VPS setup for Debian, Ubuntu, and RHEL-family (`sshd` `Match User`, firewall, SELinux, fail2ban, `--remote`, `--status`, `--uninstall`, `--dry-run`).
- GitHub Actions workflows (`build.yml`, `ci.yml`, `release.yml`) and release bundle scripts without checksum files.
- Bilingual documentation (`README.md`, `README.ru.md`, `docs/en/*`, `docs/ru/*`).
