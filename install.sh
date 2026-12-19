#!/bin/sh
# WrtGate installer / upgrader / uninstaller for OpenWrt (24.x opkg & 25.x apk)
# POSIX sh / BusyBox ash compatible
set -u

REPO="${REPO:-platonovap/wrtgate}"
WRTGATE_VERSION="${WRTGATE_VERSION:-latest}"
WRTGATE_DEFAULT_VERSION="${WRTGATE_DEFAULT_VERSION:-1.0.9}"
GITHUB_MIRROR="${GITHUB_MIRROR:-}"
PROXY="${PROXY:-${https_proxy:-${HTTPS_PROXY:-}}}"
LOCAL_BUNDLE=""
ACTION="install"
OPT_LANG=""
NO_MIGRATE=0
NO_START=0
NO_UPDATE=0
NO_DEPS=0
OPT_YES=0
OPT_FORCE=0
OPT_PURGE=0
OPT_REMOVE_DEPS=0
OPT_DEFER_RESTART=0
OPT_PROFILE=""
OPT_TRANSPORT=""
OPT_INSTALL_TUNNEL=0
OPT_TUNNEL_BIN=""
OPT_UCI_SETS=""

_append_uci_set() {
	_pair="$1"
	if [ -n "$OPT_UCI_SETS" ]; then
		OPT_UCI_SETS="${OPT_UCI_SETS}
${_pair}"
	else
		OPT_UCI_SETS="${_pair}"
	fi
}

# Testability overrides
ROOT_PREFIX="${WRTGATE_ROOT_PREFIX:-}"
OPENWRT_RELEASE="${WRTGATE_OPENWRT_RELEASE:-${ROOT_PREFIX}/etc/openwrt_release}"
ETC_WRTGATE="${ROOT_PREFIX}/etc/wrtgate"
ETC_CONFIG="${ROOT_PREFIX}/etc/config/wrtgate"
INIT_SCRIPT="${ROOT_PREFIX}/etc/init.d/wrtgate"
RC_LOCAL="${ROOT_PREFIX}/etc/rc.local"
TUNNEL_CONF="${ROOT_PREFIX}/root/tunnel.conf"
TUNNEL_SH="${ROOT_PREFIX}/root/tunnel.sh"
TUNNEL_PID="${ROOT_PREFIX}/var/run/tunnel.pid"
LOG_FILE="${ROOT_PREFIX}/var/log/wrtgate.log"

DEPS_LIST="openssh-client sshpass socat jshn rpcd luci-base"

# Parse arguments
while [ $# -gt 0 ]; do
	case "$1" in
		install|upgrade|uninstall|status)
			ACTION="$1"
			;;
		--version)
			shift; [ $# -gt 0 ] || { printf 'Missing --version value\n' >&2; exit 1; }
			WRTGATE_VERSION="$1"
			;;
		--mirror)
			shift; [ $# -gt 0 ] || { printf 'Missing --mirror value\n' >&2; exit 1; }
			GITHUB_MIRROR="$1"
			;;
		--proxy)
			shift; [ $# -gt 0 ] || { printf 'Missing --proxy value\n' >&2; exit 1; }
			PROXY="$1"
			;;
		--local)
			shift; [ $# -gt 0 ] || { printf 'Missing --local value\n' >&2; exit 1; }
			LOCAL_BUNDLE="$1"
			;;
		--lang)
			shift; [ $# -gt 0 ] || { printf 'Missing --lang value\n' >&2; exit 1; }
			OPT_LANG="$1"
			;;
		--no-migrate) NO_MIGRATE=1 ;;
		--no-start)   NO_START=1 ;;
		--no-update)  NO_UPDATE=1 ;;
		--no-deps)    NO_DEPS=1 ;;
		--defer-restart) OPT_DEFER_RESTART=1 ;;
		--profile)
			shift; [ $# -gt 0 ] || { printf 'Missing --profile value\n' >&2; exit 1; }
			OPT_PROFILE="$1"
			;;
		--use-socks)
			shift; [ $# -gt 0 ] || { printf 'Missing --use-socks value\n' >&2; exit 1; }
			_append_uci_set "use_socks=$1"
			;;
		--socks-fallback)
			shift; [ $# -gt 0 ] || { printf 'Missing --socks-fallback value\n' >&2; exit 1; }
			_append_uci_set "socks_fallback=$1"
			;;
		--tcp-mss)
			shift; [ $# -gt 0 ] || { printf 'Missing --tcp-mss value\n' >&2; exit 1; }
			_append_uci_set "tcp_mss=$1"
			;;
		--tcp-keepalive)
			shift; [ $# -gt 0 ] || { printf 'Missing --tcp-keepalive value\n' >&2; exit 1; }
			_append_uci_set "tcp_keepalive=$1"
			;;
		--vps-host)
			shift; [ $# -gt 0 ] || { printf 'Missing --vps-host value\n' >&2; exit 1; }
			_append_uci_set "vps_host=$1"
			;;
		--vps-port)
			shift; [ $# -gt 0 ] || { printf 'Missing --vps-port value\n' >&2; exit 1; }
			_append_uci_set "vps_port=$1"
			;;
		--vps-user)
			shift; [ $# -gt 0 ] || { printf 'Missing --vps-user value\n' >&2; exit 1; }
			_append_uci_set "vps_user=$1"
			;;
		--bind-interface)
			shift; [ $# -gt 0 ] || { printf 'Missing --bind-interface value\n' >&2; exit 1; }
			_append_uci_set "bind_interface=$1"
			;;
		--transport)
			shift; [ $# -gt 0 ] || { printf 'Missing --transport value\n' >&2; exit 1; }
			OPT_TRANSPORT="$1"
			_append_uci_set "transport=$1"
			;;
		--ws-url)
			shift; [ $# -gt 0 ] || { printf 'Missing --ws-url value\n' >&2; exit 1; }
			_append_uci_set "ws_url=$1"
			;;
		--ws-sni)
			shift; [ $# -gt 0 ] || { printf 'Missing --ws-sni value\n' >&2; exit 1; }
			_append_uci_set "ws_sni=$1"
			;;
		--ws-insecure)
			shift; [ $# -gt 0 ] || { printf 'Missing --ws-insecure value\n' >&2; exit 1; }
			_append_uci_set "ws_insecure=$1"
			;;
		--ws-fallback-ssh)
			shift; [ $# -gt 0 ] || { printf 'Missing --ws-fallback-ssh value\n' >&2; exit 1; }
			_append_uci_set "ws_fallback_ssh=$1"
			;;
		--tunnel-bin)
			shift; [ $# -gt 0 ] || { printf 'Missing --tunnel-bin value\n' >&2; exit 1; }
			OPT_TUNNEL_BIN="$1"
			OPT_INSTALL_TUNNEL=1
			;;
		--install-tunnel)
			OPT_INSTALL_TUNNEL=1
			;;
		--set)
			shift; [ $# -gt 0 ] || { printf 'Missing --set key=value\n' >&2; exit 1; }
			case "$1" in
				*=*) _append_uci_set "$1" ;;
				*) printf 'Invalid --set argument (expected key=value): %s\n' "$1" >&2; exit 1 ;;
			esac
			;;
		--yes|-y)     OPT_YES=1 ;;
		--force)      OPT_FORCE=1 ;;
		--purge)      OPT_PURGE=1 ;;
		--remove-deps) OPT_REMOVE_DEPS=1 ;;
		-h|--help)
			cat << 'EOF'
Usage: sh install.sh [install|upgrade|uninstall|status] [options]
  --version <vX.Y.Z|latest>   Release version (default: latest)
  --mirror <url>              GitHub mirror URL (env: GITHUB_MIRROR)
  --proxy <url>               HTTP/SOCKS proxy (env: PROXY)
  --local <path>              Offline install from .ipk/.apk, .tar.gz bundle, or dir
  --lang en|ru                Installer language (default: from $LANG)
  --no-migrate                Skip migration from /root/tunnel.*
  --no-start                  Do not start service after install
  --no-update                 Skip opkg/apk package index update
  --no-deps                   Install WrtGate without installing dependencies
  --defer-restart             Restart service asynchronously after exit (safe over SSH tunnel)
  --profile <mobile|standard> Apply connection profile after install
  --use-socks <0|1>           Enable/disable local SOCKS5 proxy
  --socks-fallback <0|1>      Auto-switch between SOCKS5 and direct on failures
  --tcp-mss <0|536..1460>     Clamp TCP MSS (0=off, 1200 recommended for mobile)
  --tcp-keepalive <0|1>       Enable/disable kernel TCPKeepAlive
  --vps-host <host>           Set VPS host/IP
  --vps-port <port>           Set VPS SSH port
  --vps-user <user>           Set VPS SSH username
  --bind-interface <iface>    Bind direct SSH tunnel to WAN interface (e.g. wwan0)
  --transport <ssh|wss>       Tunnel transport (default: ssh; wss bypasses carrier DPI)
  --ws-url <wss://...>        WebSocket server URL on VPS (for --transport wss)
  --ws-sni <host>             Optional TLS SNI override for WSS
  --ws-insecure <0|1>         Allow self-signed TLS cert for WSS (default: 0)
  --ws-fallback-ssh <0|1>     Fall back to SSH after 3 WSS failures (safety net)
  --install-tunnel            Install wrtgate-tunnel binary even if transport=ssh
  --tunnel-bin <path>         Offline path to wrtgate-tunnel binary
  --set <key=value>           Set any UCI wrtgate.main.<key> option (repeatable)
  --yes, -y                   Skip confirmation prompts
  --force                     Bypass OpenWrt version check
  --purge                     (uninstall) Remove config, secret, known_hosts, logs
  --remove-deps               (uninstall) Remove dependencies installed by WrtGate
EOF
			exit 0
			;;
		*)
			printf 'Unknown option: %s\n' "$1" >&2
			exit 1
			;;
	esac
	shift
done

if [ -z "$OPT_LANG" ]; then
	case "${LANG:-}" in
		ru*|RU*) OPT_LANG="ru" ;;
		*)       OPT_LANG="en" ;;
	esac
fi

msg() {
	_k="$1"
	shift
	if [ "$OPT_LANG" = "ru" ]; then
		case "$_k" in
			err_root)       printf 'Ошибка: запустите скрипт от имени root.\n' >&2 ;;
			err_openwrt)    printf 'Ошибка: система не похожа на OpenWrt (%s не найден).\n' "$OPENWRT_RELEASE" >&2 ;;
			err_ver)        printf 'Ошибка: требуется OpenWrt 24.x или новее (обнаружена %s). Используйте --force для обхода.\n' "$1" >&2 ;;
			warn_space)     printf 'Предупреждение: мало свободного места на /overlay (%s КБ, рекомендуется >= 2048 КБ).\n' "$1" >&2 ;;
			err_pkgmgr)     printf 'Ошибка: не найден менеджер пакетов apk или opkg.\n' >&2 ;;
			step_idx)       printf '[1/5] Обновление индексов пакетов (%s)...\n' "$1" ;;
			err_idx)        printf 'Ошибка: не удалось обновить индексы пакетов. Если GitHub/feeds заблокированы, укажите --proxy.\n' >&2 ;;
			step_dl)        printf '[2/5] Загрузка %s...\n' "$1" ;;
			err_dl)         printf 'Ошибка: не удалось скачать %s. Попробуйте --mirror, --proxy или --local.\n' "$1" >&2 ;;
			step_inst)      printf '[3/5] Установка пакетов WrtGate...\n' ;;
			err_inst)       printf 'Ошибка: не удалось установить пакет %s.\n' "$1" >&2 ;;
			err_nopkg)      printf 'Ошибка: не найдены файлы пакетов для установки.\n' >&2 ;;
			warn_nodeps)    printf 'Предупреждение: установка с --no-deps; отсутствуют пакеты:%s\n' "$1" >&2 ;;
			step_mig)       printf '[4/5] Проверка миграции со старого tunnel.sh...\n' ;;
			migrated)       printf 'Миграция из /root/tunnel.* выполнена (старые файлы переименованы в *.migrated).\n' ;;
			step_fin)       printf '[5/5] Финализация и очистка кеша LuCI...\n' ;;
			done_inst)      printf '\nГотово! Откройте LuCI: http://%s/cgi-bin/luci/admin/services/wrtgate\nCLI: wrtgate status | wrtgate help\n' "$1" ;;
			confirm_uninst) printf 'Удалить WrtGate? [y/N]: ' ;;
			aborted)        printf 'Отменено.\n' ;;
			done_uninst)    printf 'WrtGate удалён.\n' ;;
			*)              printf '%s\n' "$_k" ;;
		esac
	else
		case "$_k" in
			err_root)       printf 'Error: please run as root.\n' >&2 ;;
			err_openwrt)    printf 'Error: OpenWrt not detected (%s missing).\n' "$OPENWRT_RELEASE" >&2 ;;
			err_ver)        printf 'Error: OpenWrt 24.x or newer required (detected %s). Use --force to override.\n' "$1" >&2 ;;
			warn_space)     printf 'Warning: low free space on /overlay (%s KB, >= 2048 KB recommended).\n' "$1" >&2 ;;
			err_pkgmgr)     printf 'Error: neither apk nor opkg found.\n' >&2 ;;
			step_idx)       printf '[1/5] Updating package indexes (%s)...\n' "$1" ;;
			err_idx)        printf 'Error: failed to update package indexes. Try --proxy if feeds are unreachable.\n' >&2 ;;
			step_dl)        printf '[2/5] Downloading %s...\n' "$1" ;;
			err_dl)         printf 'Error: failed to download %s. Try --mirror, --proxy, or --local.\n' "$1" >&2 ;;
			step_inst)      printf '[3/5] Installing WrtGate packages...\n' ;;
			err_inst)       printf 'Error: failed to install package %s.\n' "$1" >&2 ;;
			err_nopkg)      printf 'Error: no package files found to install.\n' >&2 ;;
			warn_nodeps)    printf 'Warning: installed with --no-deps; missing packages:%s\n' "$1" >&2 ;;
			step_mig)       printf '[4/5] Checking migration from legacy tunnel.sh...\n' ;;
			migrated)       printf 'Migrated settings from /root/tunnel.* (old files renamed to *.migrated).\n' ;;
			step_fin)       printf '[5/5] Finalizing and clearing LuCI cache...\n' ;;
			done_inst)      printf '\nDone! Open LuCI: http://%s/cgi-bin/luci/admin/services/wrtgate\nCLI: wrtgate status | wrtgate help\n' "$1" ;;
			confirm_uninst) printf 'Uninstall WrtGate? [y/N]: ' ;;
			aborted)        printf 'Aborted.\n' ;;
			done_uninst)    printf 'WrtGate uninstalled.\n' ;;
			*)              printf '%s\n' "$_k" ;;
		esac
	fi
}

detect_pkgmgr() {
	if command -v apk >/dev/null 2>&1; then
		printf 'apk'
	elif command -v opkg >/dev/null 2>&1; then
		printf 'opkg'
	else
		return 1
	fi
}

is_pkg_installed() {
	_pm="$1"
	_pkg="$2"
	if [ "$_pm" = "apk" ]; then
		apk info -e "$_pkg" >/dev/null 2>&1
	else
		opkg status "$_pkg" 2>/dev/null | grep -q "Status:.*installed"
	fi
}

check_env() {
	if [ "${WRTGATE_SKIP_ROOT_CHECK:-0}" != "1" ] && [ "$(id -u)" -ne 0 ]; then
		msg err_root
		exit 1
	fi
	if [ ! -r "$OPENWRT_RELEASE" ]; then
		if [ "$OPT_FORCE" -eq 0 ]; then
			msg err_openwrt
			exit 1
		fi
		DISTRIB_RELEASE="24.10.0"
		DISTRIB_ARCH="unknown"
	else
		DISTRIB_RELEASE="$(sed -n "s/^DISTRIB_RELEASE=['\"]*\([^'\"]*\)['\"]*/\1/p" "$OPENWRT_RELEASE" | head -n 1)"
		DISTRIB_ARCH="$(sed -n "s/^DISTRIB_ARCH=['\"]*\([^'\"]*\)['\"]*/\1/p" "$OPENWRT_RELEASE" | head -n 1)"
	fi

	_major="${DISTRIB_RELEASE%%.*}"
	case "$_major" in
		''|*[!0-9]*) _major=0 ;;
	esac
	if [ "$_major" -lt 24 ] && [ "$OPT_FORCE" -eq 0 ]; then
		msg err_ver "$DISTRIB_RELEASE"
		exit 1
	fi

	if [ -d /overlay ]; then
		_avail_kb="$(df -k /overlay 2>/dev/null | awk 'NR==2 {print $4}')"
		case "$_avail_kb" in
			''|*[!0-9]*) ;;
			*)
				if [ "$_avail_kb" -lt 2048 ]; then
					msg warn_space "$_avail_kb"
				fi
				;;
		esac
	fi
}

download_file() {
	_url="$1"
	_out="$2"
	_try=0
	while [ "$_try" -lt 3 ]; do
		_try=$((_try + 1))
		if command -v uclient-fetch >/dev/null 2>&1; then
			if [ -n "$PROXY" ]; then
				https_proxy="$PROXY" http_proxy="$PROXY" uclient-fetch -q -T 15 -O "$_out" "$_url" && return 0
			else
				uclient-fetch -q -T 15 -O "$_out" "$_url" && return 0
			fi
		elif command -v wget >/dev/null 2>&1; then
			if [ -n "$PROXY" ]; then
				https_proxy="$PROXY" http_proxy="$PROXY" wget -q -T 15 -O "$_out" "$_url" && return 0
			else
				wget -q -T 15 -O "$_out" "$_url" && return 0
			fi
		elif command -v curl >/dev/null 2>&1; then
			if [ -n "$PROXY" ]; then
				curl -fsSL --connect-timeout 15 -x "$PROXY" -o "$_out" "$_url" && return 0
			else
				curl -fsSL --connect-timeout 15 -o "$_out" "$_url" && return 0
			fi
		else
			return 1
		fi
		sleep 1
	done
	return 1
}

build_download_url() {
	_base="$1"
	_asset="$2"
	_ver_override="${3:-$WRTGATE_VERSION}"
	_base="${_base%/}"
	if [ "$_ver_override" = "latest" ]; then
		printf '%s/%s/releases/latest/download/%s' "$_base" "$REPO" "$_asset"
	else
		_tag="$_ver_override"
		case "$_tag" in
			v*) ;;
			*) _tag="v$_tag" ;;
		esac
		printf '%s/%s/releases/download/%s/%s' "$_base" "$REPO" "$_tag" "$_asset"
	fi
}

download_asset() {
	_a_name="$1"
	_a_dest="$2"
	_a_ver="${3:-$WRTGATE_VERSION}"
	if [ -n "$GITHUB_MIRROR" ]; then
		_url="$(build_download_url "$GITHUB_MIRROR" "$_a_name" "$_a_ver")"
		download_file "$_url" "$_a_dest" && return 0
	fi
	_url="$(build_download_url "https://github.com" "$_a_name" "$_a_ver")"
	download_file "$_url" "$_a_dest" && return 0
	return 1
}

extract_ver_from_file() {
	_ev_file="$1"
	[ -r "$_ev_file" ] || return 1
	_ev_v="$(sed -n 's|.*/releases/tag/v\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*[0-9A-Za-z.-]*\)["'\''&?# <].*|\1|p' "$_ev_file" | head -n 1)"
	if [ -z "$_ev_v" ]; then
		_ev_v="$(sed -n 's|.*/releases/expanded_assets/v\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*[0-9A-Za-z.-]*\)["'\''&?# <].*|\1|p' "$_ev_file" | head -n 1)"
	fi
	if [ -z "$_ev_v" ]; then
		_ev_v="$(sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"v\{0,1\}\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*[0-9A-Za-z.-]*\)".*/\1/p' "$_ev_file" | head -n 1)"
	fi
	case "$_ev_v" in
		[0-9]*.[0-9]*.[0-9]*)
			printf '%s' "$_ev_v"
			return 0
			;;
	esac
	return 1
}

resolve_release_version() {
	_rv_tmp="$1"
	if [ "$WRTGATE_VERSION" != "latest" ]; then
		printf '%s' "${WRTGATE_VERSION#v}"
		return 0
	fi
	if [ -n "$GITHUB_MIRROR" ]; then
		if download_file "${GITHUB_MIRROR%/}/${REPO}/releases/latest" "$_rv_tmp"; then
			extract_ver_from_file "$_rv_tmp" && return 0
		fi
		# Mirror is configured (GitHub is likely blocked); avoid hanging on direct github.com
		printf '%s' "$WRTGATE_DEFAULT_VERSION"
		return 0
	fi
	if download_file "https://github.com/${REPO}/releases/latest" "$_rv_tmp"; then
		extract_ver_from_file "$_rv_tmp" && return 0
	fi
	if download_file "https://api.github.com/repos/${REPO}/releases/latest" "$_rv_tmp"; then
		extract_ver_from_file "$_rv_tmp" && return 0
	fi
	printf '%s' "$WRTGATE_DEFAULT_VERSION"
	return 0
}

migrate_legacy() {
	[ "$NO_MIGRATE" -eq 0 ] || return 0
	[ -f "$TUNNEL_CONF" ] || [ -f "$TUNNEL_SH" ] || return 0

	msg step_mig

	if [ -f "$TUNNEL_PID" ]; then
		_opid="$(cat "$TUNNEL_PID" 2>/dev/null || true)"
		[ -n "$_opid" ] && kill -9 "$_opid" 2>/dev/null || true
		rm -f "$TUNNEL_PID"
	fi
	for _p in /proc/[0-9]*; do
		[ -r "$_p/cmdline" ] || continue
		_cmd="$(tr '\0' ' ' < "$_p/cmdline" 2>/dev/null)"
		case "$_cmd" in
			*"tunnel.sh"*|*"127.0.0.1:80"*)
				kill -9 "${_p##*/}" 2>/dev/null || true
				;;
		esac
	done

	if [ -f "$RC_LOCAL" ]; then
		sed -i '/tunnel\.sh/d' "$RC_LOCAL" 2>/dev/null || true
	fi

	if [ -f "$TUNNEL_CONF" ]; then
		VPS_IP=""; VPS_PORT=""; VPS_USER=""; VPS_PASS=""
		LOCAL_SOCKS_PORT=""; REMOTE_LUCI_PORT=""; REMOTE_SSH_PORT=""
		# Parse key='val' safely without executing arbitrary commands
		while IFS='=' read -r _k _v; do
			_v="${_v#\'}"
			_v="${_v%\'}"
			_v="${_v#\"}"
			_v="${_v%\"}"
			case "$_k" in
				VPS_IP)           VPS_IP="$_v" ;;
				VPS_PORT)         VPS_PORT="$_v" ;;
				VPS_USER)         VPS_USER="$_v" ;;
				VPS_PASS)         VPS_PASS="$_v" ;;
				LOCAL_SOCKS_PORT) LOCAL_SOCKS_PORT="$_v" ;;
				REMOTE_LUCI_PORT) REMOTE_LUCI_PORT="$_v" ;;
				REMOTE_SSH_PORT)  REMOTE_SSH_PORT="$_v" ;;
			esac
		done < "$TUNNEL_CONF"

		[ -n "$VPS_IP" ]           && uci set "wrtgate.main.vps_host=$VPS_IP"
		[ -n "$VPS_PORT" ]         && uci set "wrtgate.main.vps_port=$VPS_PORT"
		[ -n "$VPS_USER" ]         && uci set "wrtgate.main.vps_user=$VPS_USER"
		[ -n "$LOCAL_SOCKS_PORT" ] && uci set "wrtgate.main.socks_port=$LOCAL_SOCKS_PORT"
		[ -n "$REMOTE_LUCI_PORT" ] && uci set "wrtgate.main.remote_luci_port=$REMOTE_LUCI_PORT"
		[ -n "$REMOTE_SSH_PORT" ]  && uci set "wrtgate.main.remote_ssh_port=$REMOTE_SSH_PORT"
		uci set "wrtgate.main.enabled=1"
		uci commit wrtgate

		if [ -n "$VPS_PASS" ]; then
			(
				umask 077
				mkdir -p "$ETC_WRTGATE" && chmod 700 "$ETC_WRTGATE"
				printf '%s\n' "$VPS_PASS" > "$ETC_WRTGATE/secret"
				chmod 600 "$ETC_WRTGATE/secret"
			)
		fi
		mv -f "$TUNNEL_CONF" "${TUNNEL_CONF}.migrated"
	fi

	[ -f "$TUNNEL_SH" ] && mv -f "$TUNNEL_SH" "${TUNNEL_SH}.migrated"
	msg migrated
}

do_install() {
	check_env
	_pm="$(detect_pkgmgr)" || { msg err_pkgmgr; exit 1; }

	# Record missing deps before installation
	_missing_deps=""
	for _d in $DEPS_LIST; do
		if ! is_pkg_installed "$_pm" "$_d"; then
			_missing_deps="$_missing_deps $_d"
		fi
	done

	if [ -z "$LOCAL_BUNDLE" ] && [ "$NO_UPDATE" -eq 0 ]; then
		msg step_idx "$_pm"
		if [ "$_pm" = "apk" ]; then
			apk update || { msg err_idx; exit 1; }
		else
			opkg update || { msg err_idx; exit 1; }
		fi
	fi

	_workdir="/tmp/wrtgate-install.$$"
	mkdir -p "$_workdir"
	trap 'rm -rf "$_workdir"' EXIT INT TERM

	if [ -n "$LOCAL_BUNDLE" ]; then
		if [ -d "$LOCAL_BUNDLE" ]; then
			if [ "$_pm" = "apk" ]; then
				for _lf in "$LOCAL_BUNDLE"/wrtgate-*.apk "$LOCAL_BUNDLE"/luci-app-wrtgate-*.apk; do
					[ -f "$_lf" ] && cp -f "$_lf" "$_workdir/"
				done
			else
				for _lf in "$LOCAL_BUNDLE"/wrtgate_*.ipk "$LOCAL_BUNDLE"/luci-app-wrtgate_*.ipk; do
					[ -f "$_lf" ] && cp -f "$_lf" "$_workdir/"
				done
			fi
		elif [ -f "$LOCAL_BUNDLE" ]; then
			case "$LOCAL_BUNDLE" in
				*.ipk)
					cp -f "$LOCAL_BUNDLE" "$_workdir/"
					_lb_dir="$(dirname -- "$LOCAL_BUNDLE")"
					_lb_base="${LOCAL_BUNDLE##*/}"
					case "$_lb_base" in
						wrtgate_*)
							_companion="${_lb_dir}/luci-app-wrtgate_${_lb_base#wrtgate_}"
							[ -f "$_companion" ] && cp -f "$_companion" "$_workdir/"
							;;
						luci-app-wrtgate_*)
							_companion="${_lb_dir}/wrtgate_${_lb_base#luci-app-wrtgate_}"
							[ -f "$_companion" ] && cp -f "$_companion" "$_workdir/"
							;;
					esac
					;;
				*.apk)
					cp -f "$LOCAL_BUNDLE" "$_workdir/"
					_lb_dir="$(dirname -- "$LOCAL_BUNDLE")"
					_lb_base="${LOCAL_BUNDLE##*/}"
					case "$_lb_base" in
						wrtgate-*)
							_companion="${_lb_dir}/luci-app-wrtgate-${_lb_base#wrtgate-}"
							[ -f "$_companion" ] && cp -f "$_companion" "$_workdir/"
							;;
						luci-app-wrtgate-*)
							_companion="${_lb_dir}/wrtgate-${_lb_base#luci-app-wrtgate-}"
							[ -f "$_companion" ] && cp -f "$_companion" "$_workdir/"
							;;
					esac
					;;
				*)
					tar -xzf "$LOCAL_BUNDLE" -C "$_workdir" || { msg err_nopkg; exit 1; }
					;;
			esac
		else
			printf 'File or directory not found: %s\n' "$LOCAL_BUNDLE" >&2
			exit 1
		fi
	elif [ "$_pm" = "opkg" ]; then
		_rel_ver="$(resolve_release_version "$_workdir/latest.html")"
		_ipk_core="wrtgate_${_rel_ver}-r1_all.ipk"
		_ipk_luci="luci-app-wrtgate_${_rel_ver}-r1_all.ipk"
		msg step_dl "$_ipk_core"
		if download_asset "$_ipk_core" "$_workdir/$_ipk_core" "$_rel_ver"; then
			msg step_dl "$_ipk_luci"
			if ! download_asset "$_ipk_luci" "$_workdir/$_ipk_luci" "$_rel_ver"; then
				msg err_dl "$_ipk_luci"
				exit 1
			fi
		else
			msg err_dl "$_ipk_core"
			exit 1
		fi
	else
		_rel_ver="$(resolve_release_version "$_workdir/latest.html")"
		_apk_core="wrtgate-${_rel_ver}-r1.apk"
		_apk_luci="luci-app-wrtgate-${_rel_ver}-r1.apk"
		msg step_dl "$_apk_core"
		if download_asset "$_apk_core" "$_workdir/$_apk_core" "$_rel_ver"; then
			msg step_dl "$_apk_luci"
			if ! download_asset "$_apk_luci" "$_workdir/$_apk_luci" "$_rel_ver"; then
				msg err_dl "$_apk_luci"
				exit 1
			fi
		else
			msg err_dl "$_apk_core"
			exit 1
		fi
	fi

	msg step_inst
	_inst_count=0
	WRTGATE_DEFER_RESTART=1
	export WRTGATE_DEFER_RESTART
	if [ "$_pm" = "apk" ]; then
		for _f in "$_workdir"/wrtgate-*.apk "$_workdir"/luci-app-wrtgate-*.apk; do
			[ -f "$_f" ] || continue
			_inst_count=$((_inst_count + 1))
			if [ "$NO_DEPS" -eq 1 ]; then
				apk add --allow-untrusted --no-network --force-broken-world "$_f" || { msg err_inst "${_f##*/}"; exit 1; }
			else
				apk add --allow-untrusted "$_f" || { msg err_inst "${_f##*/}"; exit 1; }
			fi
		done
	else
		for _f in "$_workdir"/wrtgate_*.ipk "$_workdir"/luci-app-wrtgate_*.ipk; do
			[ -f "$_f" ] || continue
			_inst_count=$((_inst_count + 1))
			if [ "$NO_DEPS" -eq 1 ]; then
				opkg install --nodeps "$_f" || { msg err_inst "${_f##*/}"; exit 1; }
			else
				opkg install "$_f" || { msg err_inst "${_f##*/}"; exit 1; }
			fi
		done
	fi
	[ "$_inst_count" -gt 0 ] || { msg err_nopkg; exit 1; }

	if [ "$NO_DEPS" -eq 1 ]; then
		[ -n "$_missing_deps" ] && msg warn_nodeps "$_missing_deps"
	elif [ -n "$_missing_deps" ]; then
		mkdir -p "$ETC_WRTGATE" && chmod 700 "$ETC_WRTGATE"
		for _d in $_missing_deps; do
			if ! grep -qxF "$_d" "$ETC_WRTGATE/deps-installed" 2>/dev/null; then
				printf '%s\n' "$_d" >> "$ETC_WRTGATE/deps-installed"
			fi
		done
	fi

	migrate_legacy

	# Install standalone wrtgate-tunnel binary when WSS transport is requested or active
	_need_tunnel="$OPT_INSTALL_TUNNEL"
	if [ "$OPT_TRANSPORT" = "wss" ]; then
		_need_tunnel=1
	elif [ "$_need_tunnel" -eq 0 ] && command -v uci >/dev/null 2>&1; then
		[ "$(uci -q get wrtgate.main.transport 2>/dev/null || printf 'ssh')" = "wss" ] && _need_tunnel=1
	fi
	if [ "$_need_tunnel" -eq 1 ]; then
		_raw_arch="${WRTGATE_ARCH:-$(uname -m 2>/dev/null || printf 'unknown')}"
		case "$_raw_arch" in
			aarch64|arm64) _tarch="arm64" ;;
			x86_64|amd64)  _tarch="amd64" ;;
			armv7*|armhf)  _tarch="armv7" ;;
			mipsel)        _tarch="mipsle" ;;
			mips)          _tarch="mips" ;;
			*)
				printf 'Error: unsupported CPU architecture for wrtgate-tunnel: %s\n' "$_raw_arch" >&2
				exit 1
				;;
		esac
		_tbin_asset="wrtgate-tunnel-linux-${_tarch}"
		_tbin_dst="${ROOT_PREFIX}/usr/bin/wrtgate-tunnel"
		mkdir -p "${ROOT_PREFIX}/usr/bin"
		if [ -n "$OPT_TUNNEL_BIN" ]; then
			[ -f "$OPT_TUNNEL_BIN" ] || { printf 'Tunnel binary not found: %s\n' "$OPT_TUNNEL_BIN" >&2; exit 1; }
			cp -f "$OPT_TUNNEL_BIN" "$_tbin_dst" && chmod 755 "$_tbin_dst"
		elif [ -n "$LOCAL_BUNDLE" ] && [ -d "$LOCAL_BUNDLE" ] && [ -f "$LOCAL_BUNDLE/$_tbin_asset" ]; then
			cp -f "$LOCAL_BUNDLE/$_tbin_asset" "$_tbin_dst" && chmod 755 "$_tbin_dst"
		elif [ -n "$LOCAL_BUNDLE" ] && [ -d "$LOCAL_BUNDLE" ] && [ -f "$LOCAL_BUNDLE/wrtgate-tunnel" ]; then
			cp -f "$LOCAL_BUNDLE/wrtgate-tunnel" "$_tbin_dst" && chmod 755 "$_tbin_dst"
		else
			_t_rel_ver="${_rel_ver:-$(resolve_release_version "$_workdir/latest.html")}"
			msg step_dl "$_tbin_asset"
			if ! download_asset "$_tbin_asset" "$_workdir/$_tbin_asset" "$_t_rel_ver"; then
				msg err_dl "$_tbin_asset"
				exit 1
			fi
			mv -f "$_workdir/$_tbin_asset" "$_tbin_dst" && chmod 755 "$_tbin_dst"
		fi
	fi

	# Apply requested profile and UCI overrides (e.g. for remote mobile setup)
	if [ -n "$OPT_PROFILE" ] || [ -n "$OPT_UCI_SETS" ]; then
		_common_installed="${ROOT_PREFIX}/usr/libexec/wrtgate/common.sh"
		if [ -n "$OPT_PROFILE" ]; then
			if [ -r "$_common_installed" ]; then
				(
					# shellcheck source=/dev/null
					. "$_common_installed"
					apply_profile "$OPT_PROFILE"
				) || { printf 'Failed to apply profile: %s\n' "$OPT_PROFILE" >&2; exit 1; }
			else
				uci set "wrtgate.main.profile=$OPT_PROFILE"
				uci commit wrtgate
			fi
		fi
		if [ -n "$OPT_UCI_SETS" ]; then
			_uci_applied=0
			while IFS= read -r _pair; do
				[ -n "$_pair" ] || continue
				_uk="${_pair%%=*}"
				_uv="${_pair#*=}"
				if [ -r "$_common_installed" ]; then
					if ! (
						# shellcheck source=/dev/null
						. "$_common_installed"
						validate_value "$_uk" "$_uv"
					); then
						printf 'Invalid option: %s=%s\n' "$_uk" "$_uv" >&2
						exit 1
					fi
				fi
				uci set "wrtgate.main.${_uk}=${_uv}"
				_uci_applied=1
			done <<EOF_SETS
$OPT_UCI_SETS
EOF_SETS
			[ "$_uci_applied" -eq 1 ] && uci commit wrtgate
		fi
	fi

	msg step_fin
	[ -x "$INIT_SCRIPT" ] && "$INIT_SCRIPT" enable >/dev/null 2>&1 || true
	[ -x "${ROOT_PREFIX}/etc/init.d/rpcd" ] && "${ROOT_PREFIX}/etc/init.d/rpcd" reload >/dev/null 2>&1 || true
	rm -f /tmp/luci-indexcache* /tmp/luci-modulecache/* 2>/dev/null || true

	if [ "$NO_START" -eq 0 ] && [ -x "$INIT_SCRIPT" ]; then
		_en="$(uci -q get wrtgate.main.enabled 2>/dev/null || printf '0')"
		if [ "$_en" = "1" ]; then
			if [ "$OPT_DEFER_RESTART" -eq 1 ] || [ -n "${SSH_CONNECTION:-}" ]; then
				(sleep 2; "$INIT_SCRIPT" restart) >/dev/null 2>&1 </dev/null &
			else
				"$INIT_SCRIPT" restart >/dev/null 2>&1 || true
			fi
		fi
	fi

	_lan_ip="$(uci -q get network.lan.ipaddr 2>/dev/null || printf '192.168.1.1')"
	_lan_ip="${_lan_ip%%/*}"
	msg done_inst "$_lan_ip"
}

do_uninstall() {
	if [ "$OPT_YES" -eq 0 ]; then
		msg confirm_uninst
		read -r _ans
		case "$_ans" in
			y|Y|yes|YES) ;;
			*) msg aborted; exit 0 ;;
		esac
	fi

	[ -x "$INIT_SCRIPT" ] && "$INIT_SCRIPT" stop >/dev/null 2>&1 || true
	[ -x "$INIT_SCRIPT" ] && "$INIT_SCRIPT" disable >/dev/null 2>&1 || true
	rm -f "${ROOT_PREFIX}/usr/bin/wrtgate-tunnel"

	# Kill any leftover ssh/socat processes matching marker
	for _p in /proc/[0-9]*; do
		[ -r "$_p/cmdline" ] || continue
		_cmd="$(tr '\0' ' ' < "$_p/cmdline" 2>/dev/null)"
		case "$_cmd" in
			*"-F /var/run/wrtgate/ssh_config"*)
				kill "${_p##*/}" 2>/dev/null || true
				;;
		esac
	done

	_pm="$(detect_pkgmgr || true)"
	if [ "$_pm" = "apk" ]; then
		apk del luci-app-wrtgate wrtgate >/dev/null 2>&1 || true
		if [ "$OPT_REMOVE_DEPS" -eq 1 ] && [ -r "$ETC_WRTGATE/deps-installed" ]; then
			while IFS= read -r _d; do
				[ -n "$_d" ] && apk del "$_d" >/dev/null 2>&1 || true
			done < "$ETC_WRTGATE/deps-installed"
		fi
	elif [ "$_pm" = "opkg" ]; then
		opkg remove luci-app-wrtgate wrtgate >/dev/null 2>&1 || true
		if [ "$OPT_REMOVE_DEPS" -eq 1 ] && [ -r "$ETC_WRTGATE/deps-installed" ]; then
			while IFS= read -r _d; do
				[ -n "$_d" ] && opkg remove "$_d" >/dev/null 2>&1 || true
			done < "$ETC_WRTGATE/deps-installed"
		fi
	fi

	if [ "$OPT_PURGE" -eq 1 ]; then
		rm -rf "$ETC_WRTGATE" "$ETC_CONFIG" "${LOG_FILE}"*
	fi

	[ -x "${ROOT_PREFIX}/etc/init.d/rpcd" ] && "${ROOT_PREFIX}/etc/init.d/rpcd" reload >/dev/null 2>&1 || true
	rm -f /tmp/luci-indexcache* /tmp/luci-modulecache/* 2>/dev/null || true
	msg done_uninst
}

case "$ACTION" in
	install|upgrade) do_install ;;
	uninstall)       do_uninstall ;;
	status)
		if command -v wrtgate >/dev/null 2>&1; then
			wrtgate status
		else
			printf 'wrtgate is not installed.\n'
		fi
		;;
esac
