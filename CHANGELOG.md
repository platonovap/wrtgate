# Changelog

All notable changes to this project will be documented in this file.

## [1.0.0] - 2026-12-06

### Added
- Core `wrtgate` package: POSIX `sh` / BusyBox `ash` supervisor under `procd`, `common.sh`, `init.d/wrtgate`, `hotplug.d/iface/90-wrtgate`, `keep.d/wrtgate`, CLI `/usr/bin/wrtgate`, and `rpcd` ubus plugin.
- `luci-app-wrtgate` package: LuCI JS web interface (`Status`, `Settings`, `Advanced`, `Log` tabs), instant `en`/`ru` i18n, ACL, and menu entry.
- `install.sh`: automated OpenWrt `opkg` (24.10.x) and `apk` (25.x) installer with `GITHUB_MIRROR`, `--proxy`, `--local`, legacy `/root/tunnel.*` migration, and `--purge` / `--remove-deps` uninstall.
- `vps/setup-vps.sh`: interactive and non-interactive VPS setup for Debian, Ubuntu, and RHEL-family (`sshd` `Match User`, firewall, SELinux, fail2ban, `--remote`, `--status`, `--uninstall`, `--dry-run`).
- GitHub Actions workflows (`build.yml`, `ci.yml`, `release.yml`) and release bundle scripts without checksum files.
- Bilingual documentation (`README.md`, `README.ru.md`, `docs/en/*`, `docs/ru/*`).
