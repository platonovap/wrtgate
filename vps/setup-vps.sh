#!/usr/bin/env bash
# WrtGate VPS setup script (Debian / Ubuntu / RHEL family)
# Bash 4+
set -euo pipefail

# Defaults
NON_INTERACTIVE=0
TUNNEL_USER="root"
CREATE_USER=0
PASSWORD_MODE="keep"   # keep|prompt|random
TUNNEL_PASS=""
LUCI_PORT=8088
SSH_FWD_PORT=2222
ADD_SSH_PORT=""
TCP_MSS=1200
ENABLE_WSS=0
WSS_PORT=8443
WSS_BIND="0.0.0.0"
WSS_PATH="/wrtgate"
WSS_TOKEN=""
WSS_CERT=""
WSS_KEY=""
WSS_SNI=""
WSS_BEHIND_PROXY=0
WSS_BIN_SRC=""
REPO="${REPO:-platonovap/wrtgate}"
WRTGATE_VERSION="${WRTGATE_VERSION:-latest}"
GITHUB_MIRROR="${GITHUB_MIRROR:-}"
ALLOW_FROM=""
FIREWALL_MODE="auto"   # auto|ufw|firewalld|iptables|nftables|none
FAIL2BAN_MODE="skip"   # skip|show|ignore=...
OPT_LANG=""
OPT_YES=0
DRY_RUN=0
ACTION="setup"         # setup|status|uninstall|remote
REMOTE_TARGET=""
REMOTE_PORT=22
FORWARD_ARGS=()

SSHD_CONFIG="/etc/ssh/sshd_config"
SSHD_DROPIN="/etc/ssh/sshd_config.d/50-wrtgate.conf"
BACKUP_ROOT="/var/backups/wrtgate-vps"
LOG_FILE="/var/log/wrtgate-vps-setup.log"
REAPER_BIN="/usr/local/sbin/wrtgate-reaper"
REAPER_UNIT="/etc/systemd/system/wrtgate-reaper.service"
MSS_BIN="/usr/local/sbin/wrtgate-mss"
MSS_UNIT="/etc/systemd/system/wrtgate-mss.service"
TUNNEL_BIN="/usr/local/sbin/wrtgate-tunnel"
TUNNEL_UNIT="/etc/systemd/system/wrtgate-tunnel.service"
TUNNEL_SECRET="/etc/wrtgate/tunnel.secret"
SYSCTL_DROPIN="/etc/sysctl.d/99-wrtgate.conf"

usage() {
	cat << 'EOF'
Usage: setup-vps.sh [options]
  (no options)                   Interactive setup
  --non-interactive              Use options / defaults without prompts
  --user <name>                  Tunnel SSH user (default: root)
  --create-user                  Create dedicated nologin user if missing
  --password-prompt              Prompt for user password
  --password-random              Generate a random password
  --luci-port <port>             Remote LuCI forwarded port (default: 8088)
  --ssh-fwd-port <port>          Remote SSH forwarded port (default: 2222)
  --add-ssh-port <port>          Add an extra sshd listen port (e.g. 443) to bypass carrier DPI
  --tcp-mss <0|536..1460>        Clamp TCP MSS for tunnel/forwarded ports (default: 1200, 0=off)
  --enable-wss                   Install and start standalone WSS tunnel server (wrtgate-tunnel)
  --wss-port <port>              WSS server listen port (default: 8443, configurable)
  --wss-bind <addr>              WSS bind address (default: 0.0.0.0, or 127.0.0.1 behind proxy)
  --wss-path <path>              WSS endpoint path (default: /wrtgate)
  --wss-token <token>            Shared auth token for WSS (default: tunnel password or random)
  --set-wss-token <token>        Only update WSS token and restart wrtgate-tunnel (keeps sshd/fw)
  --wss-cert <file>              TLS certificate PEM for WSS (auto self-signed if empty)
  --wss-key <file>               TLS private key PEM for WSS
  --wss-sni <host>               CN/SAN for auto-generated self-signed TLS cert
  --wss-behind-proxy             Listen plain WS on 127.0.0.1:<wss-port> behind nginx/caddy TLS
  --wss-bin <path>               Local path to wrtgate-tunnel binary (offline install)
  --mirror <url>                 GitHub mirror URL for downloading wrtgate-tunnel
  --version <ver|latest>         Release version for downloading wrtgate-tunnel
  --allow-from <CIDR[,CIDR...]>  Restrict source IPs allowed to access forwarded ports
  --firewall <mode>              auto|ufw|firewalld|iptables|nftables|none
  --fail2ban <mode>              skip|show|ignore=<IP,...>
  --lang <en|ru>                 UI language (default: from $LANG)
  --yes, -y                      Skip final confirmation
  --dry-run                      Print commands and diffs without modifying system
  --status                       Show current sshd, ports, firewall, fail2ban status
  --uninstall                    Revert WrtGate sshd and firewall changes
  --remote [user@]host [-p port] Copy and run this script on a remote VPS
EOF
}

while [[ $# -gt 0 ]]; do
	case "$1" in
		--non-interactive) NON_INTERACTIVE=1; FORWARD_ARGS+=("$1") ;;
		--user)            shift; TUNNEL_USER="${1:-root}"; FORWARD_ARGS+=("--user" "$TUNNEL_USER") ;;
		--create-user)     CREATE_USER=1; FORWARD_ARGS+=("$1") ;;
		--password-prompt) PASSWORD_MODE="prompt"; FORWARD_ARGS+=("$1") ;;
		--password-random) PASSWORD_MODE="random"; FORWARD_ARGS+=("$1") ;;
		--luci-port)       shift; LUCI_PORT="${1:-8088}"; FORWARD_ARGS+=("--luci-port" "$LUCI_PORT") ;;
		--ssh-fwd-port)    shift; SSH_FWD_PORT="${1:-2222}"; FORWARD_ARGS+=("--ssh-fwd-port" "$SSH_FWD_PORT") ;;
		--add-ssh-port)    shift; ADD_SSH_PORT="${1:-}"; FORWARD_ARGS+=("--add-ssh-port" "$ADD_SSH_PORT") ;;
		--tcp-mss)         shift; TCP_MSS="${1:-1200}"; FORWARD_ARGS+=("--tcp-mss" "$TCP_MSS") ;;
		--enable-wss)      ENABLE_WSS=1; FORWARD_ARGS+=("$1") ;;
		--wss-port)        shift; WSS_PORT="${1:-8443}"; FORWARD_ARGS+=("--wss-port" "$WSS_PORT") ;;
		--wss-bind)        shift; WSS_BIND="${1:-0.0.0.0}"; FORWARD_ARGS+=("--wss-bind" "$WSS_BIND") ;;
		--wss-path)        shift; WSS_PATH="${1:-/wrtgate}"; FORWARD_ARGS+=("--wss-path" "$WSS_PATH") ;;
		--wss-token)       shift; WSS_TOKEN="${1:-}"; FORWARD_ARGS+=("--wss-token" "$WSS_TOKEN") ;;
		--set-wss-token)   shift; WSS_TOKEN="${1:-}"; ACTION="set-wss-token"; FORWARD_ARGS+=("--set-wss-token" "$WSS_TOKEN") ;;
		--wss-cert)        shift; WSS_CERT="${1:-}"; FORWARD_ARGS+=("--wss-cert" "$WSS_CERT") ;;
		--wss-key)         shift; WSS_KEY="${1:-}"; FORWARD_ARGS+=("--wss-key" "$WSS_KEY") ;;
		--wss-sni)         shift; WSS_SNI="${1:-}"; FORWARD_ARGS+=("--wss-sni" "$WSS_SNI") ;;
		--wss-behind-proxy) WSS_BEHIND_PROXY=1; WSS_BIND="127.0.0.1"; FORWARD_ARGS+=("$1") ;;
		--wss-bin)         shift; WSS_BIN_SRC="${1:-}"; FORWARD_ARGS+=("--wss-bin" "$WSS_BIN_SRC") ;;
		--mirror)          shift; GITHUB_MIRROR="${1:-}"; FORWARD_ARGS+=("--mirror" "$GITHUB_MIRROR") ;;
		--version)         shift; WRTGATE_VERSION="${1:-latest}"; FORWARD_ARGS+=("--version" "$WRTGATE_VERSION") ;;
		--allow-from)      shift; ALLOW_FROM="${1:-}"; FORWARD_ARGS+=("--allow-from" "$ALLOW_FROM") ;;
		--firewall)        shift; FIREWALL_MODE="${1:-auto}"; FORWARD_ARGS+=("--firewall" "$FIREWALL_MODE") ;;
		--fail2ban)        shift; FAIL2BAN_MODE="${1:-skip}"; FORWARD_ARGS+=("--fail2ban" "$FAIL2BAN_MODE") ;;
		--lang)            shift; OPT_LANG="${1:-en}"; FORWARD_ARGS+=("--lang" "$OPT_LANG") ;;
		--yes|-y)          OPT_YES=1; FORWARD_ARGS+=("$1") ;;
		--dry-run)         DRY_RUN=1; FORWARD_ARGS+=("$1") ;;
		--status)          ACTION="status"; FORWARD_ARGS+=("$1") ;;
		--uninstall)       ACTION="uninstall"; FORWARD_ARGS+=("$1") ;;
		--remote)
			ACTION="remote"
			shift
			REMOTE_TARGET="${1:-}"
			;;
		-p)
			shift
			REMOTE_PORT="${1:-22}"
			;;
		-h|--help)
			usage
			exit 0
			;;
		*)
			echo "Unknown option: $1" >&2
			usage >&2
			exit 1
			;;
	esac
	shift
done

if [[ -z "$OPT_LANG" ]]; then
	case "${LANG:-}" in
		ru*|RU*) OPT_LANG="ru" ;;
		*)       OPT_LANG="en" ;;
	esac
fi

t_msg() {
	local key="$1"
	if [[ "$OPT_LANG" == "ru" ]]; then
		case "$key" in
			title)       echo "=== Настройка VPS для WrtGate ===" ;;
			need_root)   echo "Требуются права root (перезапуск через sudo)..." ;;
			detected_ports) echo "Обнаруженные порты sshd (не изменяются):" ;;
			ask_user)    echo "Пользователь SSH для туннеля [root] (рекомендуется создать выделенного, напр. wrtgate):" ;;
			warn_root)   echo "ВНИМАНИЕ: использование root удобно, но выделенный пользователь безопаснее." ;;
			ask_create)  echo "Создать выделенного пользователя с оболочкой nologin? [Y/n]:" ;;
			ask_pass)    echo "Пароль: 1) оставить текущий  2) задать новый  3) сгенерировать [1]:" ;;
			ask_luci)    echo "Порт на VPS для LuCI роутера [8088]:" ;;
			ask_ssh)     echo "Порт на VPS для SSH роутера [2222]:" ;;
			ask_allow)   echo "Разрешить доступ к пробросам только с IP/CIDR (пусто = отовсюду):" ;;
			warn_open)   echo "ВНИМАНИЕ: пробросы будут доступны с любого IP (0.0.0.0). Рекомендуется ограничить через firewall." ;;
			ask_fw)      echo "Настроить firewall? Обнаружен:" ;;
			ask_enable_fw) echo "Firewall сейчас выключен. Включить его? [y/N]:" ;;
			confirm)     echo "Применить эти настройки? [y/N]:" ;;
			aborted)     echo "Отменено." ;;
			dry_note)    echo "[DRY-RUN] Изменения не применяются." ;;
			done_title)  echo "=== Настройка VPS завершена ===" ;;
			*)           echo "$key" ;;
		esac
	else
		case "$key" in
			title)       echo "=== WrtGate VPS Setup ===" ;;
			need_root)   echo "Root privileges required (re-executing via sudo)..." ;;
			detected_ports) echo "Detected sshd listening port(s) (unchanged):" ;;
			ask_user)    echo "SSH user for tunnel [root] (dedicated user like 'wrtgate' recommended):" ;;
			warn_root)   echo "WARNING: using root works out of the box, but a dedicated user is safer." ;;
			ask_create)  echo "Create dedicated user with nologin shell? [Y/n]:" ;;
			ask_pass)    echo "Password: 1) keep current  2) set new  3) generate random [1]:" ;;
			ask_luci)    echo "VPS port for router LuCI [8088]:" ;;
			ask_ssh)     echo "VPS port for router SSH [2222]:" ;;
			ask_allow)   echo "Restrict forwarded port access to IP/CIDR (empty = any):" ;;
			warn_open)   echo "WARNING: forwarded ports will listen on 0.0.0.0 (open to the internet)." ;;
			ask_fw)      echo "Configure firewall? Detected:" ;;
			ask_enable_fw) echo "Firewall is currently disabled. Enable it? [y/N]:" ;;
			confirm)     echo "Apply these changes? [y/N]:" ;;
			aborted)     echo "Aborted." ;;
			dry_note)    echo "[DRY-RUN] No changes will be made." ;;
			done_title)  echo "=== VPS setup complete ===" ;;
			*)           echo "$key" ;;
		esac
	fi
}

tty_read() {
	local __var="$1"
	local __prompt="$2"
	local __silent="${3:-0}"
	local __val=""
	printf '%s ' "$__prompt" > /dev/tty
	if [[ "$__silent" -eq 1 ]]; then
		stty -echo < /dev/tty
		IFS= read -r __val < /dev/tty
		stty echo < /dev/tty
		printf '\n' > /dev/tty
	else
		IFS= read -r __val < /dev/tty
	fi
	printf -v "$__var" '%s' "$__val"
}

run_cmd() {
	if [[ "$DRY_RUN" -eq 1 ]]; then
		echo "[dry-run] $*"
	else
		"$@"
	fi
}

# Remote execution mode
if [[ "$ACTION" == "remote" ]]; then
	if [[ -z "$REMOTE_TARGET" ]]; then
		echo "Error: --remote requires [user@]host" >&2
		exit 1
	fi
	_self="$(readlink -f "$0")"
	_r_tmp="/tmp/wrtgate-setup-vps.$$.sh"
	echo "Copying setup-vps.sh to ${REMOTE_TARGET}:${_r_tmp} (port ${REMOTE_PORT})..."
	scp -P "$REMOTE_PORT" "$_self" "${REMOTE_TARGET}:${_r_tmp}"
	ssh -t -p "$REMOTE_PORT" "$REMOTE_TARGET" "sudo bash '${_r_tmp}' ${FORWARD_ARGS[*]}; rm -f '${_r_tmp}'"
	exit $?
fi

# Root check (skip for dry-run)
if [[ "$DRY_RUN" -eq 0 && "$(id -u)" -ne 0 ]]; then
	t_msg need_root
	exec sudo bash "$0" "${FORWARD_ARGS[@]}"
fi

detect_os() {
	OS_ID="unknown"
	OS_FAMILY="unknown"
	if [[ -r /etc/os-release ]]; then
		# shellcheck source=/dev/null
		. /etc/os-release
		OS_ID="${ID:-unknown}"
		case "$OS_ID" in
			debian|ubuntu|linuxmint) OS_FAMILY="debian" ;;
			rhel|centos|rocky|almalinux|fedora) OS_FAMILY="rhel" ;;
		esac
	fi
}

detect_sshd_unit() {
	if systemctl list-unit-files 2>/dev/null | grep -q '^ssh\.service'; then
		echo "ssh"
	elif systemctl list-unit-files 2>/dev/null | grep -q '^sshd\.service'; then
		echo "sshd"
	elif [[ "$OS_FAMILY" == "debian" ]]; then
		echo "ssh"
	else
		echo "sshd"
	fi
}

detect_sshd_ports() {
	local ports=""
	if command -v sshd >/dev/null 2>&1; then
		ports="$(sshd -T 2>/dev/null | awk '/^port / {print $2}' | tr '\n' ' ' || true)"
	fi
	if [[ -z "$ports" ]]; then
		ports="22"
	fi
	echo "$ports"
}

detect_firewall() {
	if [[ "$FIREWALL_MODE" != "auto" ]]; then
		echo "$FIREWALL_MODE"
		return
	fi
	if command -v ufw >/dev/null 2>&1; then
		echo "ufw"
	elif command -v firewall-cmd >/dev/null 2>&1; then
		echo "firewalld"
	elif command -v nft >/dev/null 2>&1; then
		echo "nftables"
	elif command -v iptables >/dev/null 2>&1; then
		echo "iptables"
	else
		echo "none"
	fi
}

validate_port() {
	local p="$1"
	[[ "$p" =~ ^[0-9]+$ ]] && [[ "$p" -ge 1 && "$p" -le 65535 ]]
}

do_status() {
	detect_os
	echo "OS: $OS_ID ($OS_FAMILY)"
	echo "sshd ports: $(detect_sshd_ports)"
	if [[ -f "$SSHD_DROPIN" ]]; then
		echo "--- $SSHD_DROPIN ---"
		cat "$SSHD_DROPIN"
	elif grep -q '# BEGIN wrtgate' "$SSHD_CONFIG" 2>/dev/null; then
		echo "--- $SSHD_CONFIG (wrtgate block) ---"
		sed -n '/# BEGIN wrtgate/,/# END wrtgate/p' "$SSHD_CONFIG"
	else
		echo "sshd wrtgate config: not found"
	fi
	echo "--- Listening ports ---"
	ss -ltnp 2>/dev/null | grep -E ":(22|${LUCI_PORT}|${SSH_FWD_PORT})\b" || true
	if [[ -f "$REAPER_UNIT" ]]; then
		echo "--- Stale session reaper ---"
		systemctl is-active wrtgate-reaper.service 2>/dev/null || true
	fi
	if [[ -f "$MSS_UNIT" || -f "$SYSCTL_DROPIN" ]]; then
		echo "--- Mobile TCP MSS / MTU probing ---"
		[[ -f "$SYSCTL_DROPIN" ]] && sysctl -n net.ipv4.tcp_mtu_probing 2>/dev/null | sed 's/^/tcp_mtu_probing=/' || true
		[[ -f "$MSS_UNIT" ]] && systemctl is-active wrtgate-mss.service 2>/dev/null || true
	fi
	if [[ -f "$TUNNEL_UNIT" || -x "$TUNNEL_BIN" ]]; then
		echo "--- WSS Tunnel Server (wrtgate-tunnel) ---"
		[[ -x "$TUNNEL_BIN" ]] && "$TUNNEL_BIN" version 2>/dev/null | sed 's/^/version=/' || true
		[[ -f "$TUNNEL_UNIT" ]] && systemctl is-active wrtgate-tunnel.service 2>/dev/null || true
	fi
	local fw
	fw="$(detect_firewall)"
	echo "Firewall: $fw"
	case "$fw" in
		ufw) ufw status 2>/dev/null || true ;;
		firewalld) firewall-cmd --list-all 2>/dev/null || true ;;
		iptables) iptables -S 2>/dev/null | grep wrtgate || true ;;
		nftables) nft list ruleset 2>/dev/null | grep -A2 -B2 wrtgate || true ;;
	esac
	if command -v fail2ban-client >/dev/null 2>&1; then
		echo "--- fail2ban ---"
		fail2ban-client status sshd 2>/dev/null || true
	fi
}

do_uninstall() {
	detect_os
	local unit
	unit="$(detect_sshd_unit)"
	if [[ -f "$REAPER_UNIT" || -f "$REAPER_BIN" ]]; then
		run_cmd systemctl disable --now wrtgate-reaper.service 2>/dev/null || true
		run_cmd rm -f "$REAPER_UNIT" "$REAPER_BIN"
		run_cmd systemctl daemon-reload 2>/dev/null || true
	fi
	if [[ -f "$MSS_UNIT" || -f "$MSS_BIN" || -f "$SYSCTL_DROPIN" ]]; then
		run_cmd systemctl disable --now wrtgate-mss.service 2>/dev/null || true
		[[ -x "$MSS_BIN" ]] && run_cmd "$MSS_BIN" stop || true
		run_cmd rm -f "$MSS_UNIT" "$MSS_BIN" "$SYSCTL_DROPIN"
		run_cmd systemctl daemon-reload 2>/dev/null || true
	fi
	if [[ -f "$TUNNEL_UNIT" || -f "$TUNNEL_BIN" || -f "$TUNNEL_SECRET" ]]; then
		run_cmd systemctl disable --now wrtgate-tunnel.service 2>/dev/null || true
		run_cmd rm -f "$TUNNEL_UNIT" "$TUNNEL_BIN" "$TUNNEL_SECRET"
		run_cmd systemctl daemon-reload 2>/dev/null || true
	fi
	if [[ -f "$SSHD_DROPIN" ]]; then
		run_cmd rm -f "$SSHD_DROPIN"
	fi
	if [[ -f "$SSHD_CONFIG" ]] && grep -q '# BEGIN wrtgate' "$SSHD_CONFIG" 2>/dev/null; then
		run_cmd sed -i '/# BEGIN wrtgate/,/# END wrtgate/d' "$SSHD_CONFIG"
	fi
	if [[ "$DRY_RUN" -eq 0 ]]; then
		sshd -t
		systemctl reload "$unit" || true
	else
		echo "[dry-run] sshd -t && systemctl reload $unit"
	fi

	local fw
	fw="$(detect_firewall)"
	case "$fw" in
		ufw)
			for p in "$LUCI_PORT" "$SSH_FWD_PORT"; do
				run_cmd ufw delete allow "${p}/tcp" || true
			done
			;;
		firewalld)
			for p in "$LUCI_PORT" "$SSH_FWD_PORT"; do
				run_cmd firewall-cmd --permanent --remove-port="${p}/tcp" || true
			done
			run_cmd firewall-cmd --reload || true
			;;
	esac
	echo "WrtGate VPS configuration removed."
}

if [[ "$ACTION" == "status" ]]; then
	do_status
	exit 0
fi

if [[ "$ACTION" == "uninstall" ]]; then
	do_uninstall
	exit 0
fi

if [[ "$ACTION" == "set-wss-token" ]]; then
	if [[ -z "$WSS_TOKEN" ]]; then
		echo "Error: --set-wss-token requires a non-empty token" >&2
		exit 1
	fi
	if [[ "$DRY_RUN" -eq 1 ]]; then
		echo "[dry-run] update $TUNNEL_SECRET and restart wrtgate-tunnel.service"
		exit 0
	fi
	mkdir -p "$(dirname "$TUNNEL_SECRET")" && chmod 700 "$(dirname "$TUNNEL_SECRET")"
	(umask 077; printf '%s\n' "$WSS_TOKEN" > "$TUNNEL_SECRET"; chmod 600 "$TUNNEL_SECRET")
	if systemctl list-unit-files 2>/dev/null | grep -q '^wrtgate-tunnel\.service'; then
		systemctl restart wrtgate-tunnel.service
	fi
	echo "WSS auth token updated."
	exit 0
fi

detect_os
SSHD_PORTS="$(detect_sshd_ports)"
DETECTED_FW="$(detect_firewall)"

if [[ "$NON_INTERACTIVE" -eq 0 ]]; then
	t_msg title
	[[ "$DRY_RUN" -eq 1 ]] && t_msg dry_note
	echo "$(t_msg detected_ports) $SSHD_PORTS"

	tty_read _ans "$(t_msg ask_user)"
	[[ -n "$_ans" ]] && TUNNEL_USER="$_ans"

	if [[ "$TUNNEL_USER" == "root" ]]; then
		t_msg warn_root
	elif ! id "$TUNNEL_USER" >/dev/null 2>&1; then
		tty_read _ans "$(t_msg ask_create)"
		case "${_ans:-Y}" in
			y|Y|yes|YES) CREATE_USER=1 ;;
		esac
	fi

	tty_read _ans "$(t_msg ask_pass)"
	case "${_ans:-1}" in
		2)
			PASSWORD_MODE="prompt"
			tty_read TUNNEL_PASS "Password:" 1
			;;
		3)
			PASSWORD_MODE="random"
			;;
		*)
			PASSWORD_MODE="keep"
			;;
	esac

	tty_read _ans "$(t_msg ask_luci)"
	[[ -n "$_ans" ]] && LUCI_PORT="$_ans"
	tty_read _ans "$(t_msg ask_ssh)"
	[[ -n "$_ans" ]] && SSH_FWD_PORT="$_ans"

	tty_read _ans "$(t_msg ask_allow)"
	ALLOW_FROM="$_ans"
	[[ -z "$ALLOW_FROM" ]] && t_msg warn_open

	echo "$(t_msg ask_fw) $DETECTED_FW"
	if [[ "$DETECTED_FW" == "ufw" ]] && ! ufw status 2>/dev/null | grep -q "Status: active"; then
		tty_read _ans "$(t_msg ask_enable_fw)"
		case "$_ans" in
			y|Y|yes|YES) ENABLE_FW=1 ;;
			*) ENABLE_FW=0 ;;
		esac
	else
		ENABLE_FW=0
	fi

	if [[ "$OPT_YES" -eq 0 ]]; then
		echo "--- Summary ---"
		echo "User: $TUNNEL_USER (create=$CREATE_USER), LuCI port: $LUCI_PORT, SSH fwd port: $SSH_FWD_PORT, Allow-from: ${ALLOW_FROM:-any}, Firewall: $DETECTED_FW"
		tty_read _ans "$(t_msg confirm)"
		case "$_ans" in
			y|Y|yes|YES) ;;
			*) t_msg aborted; exit 0 ;;
		esac
	fi
fi

# Validate ports
validate_port "$LUCI_PORT" || { echo "Invalid LUCI_PORT: $LUCI_PORT" >&2; exit 1; }
validate_port "$SSH_FWD_PORT" || { echo "Invalid SSH_FWD_PORT: $SSH_FWD_PORT" >&2; exit 1; }
[[ "$LUCI_PORT" -ne "$SSH_FWD_PORT" ]] || { echo "LUCI_PORT and SSH_FWD_PORT must differ" >&2; exit 1; }
if [[ -n "$ADD_SSH_PORT" ]]; then
	validate_port "$ADD_SSH_PORT" || { echo "Invalid ADD_SSH_PORT: $ADD_SSH_PORT" >&2; exit 1; }
fi
if [[ "$ENABLE_WSS" -eq 1 ]]; then
	validate_port "$WSS_PORT" || { echo "Invalid WSS_PORT: $WSS_PORT" >&2; exit 1; }
	if [[ "$WSS_PORT" -eq "$LUCI_PORT" || "$WSS_PORT" -eq "$SSH_FWD_PORT" ]]; then
		echo "WSS_PORT ($WSS_PORT) must differ from LUCI_PORT ($LUCI_PORT) and SSH_FWD_PORT ($SSH_FWD_PORT)" >&2
		exit 1
	fi
fi
if ! [[ "$TCP_MSS" =~ ^[0-9]+$ ]] || { [[ "$TCP_MSS" -ne 0 ]] && { [[ "$TCP_MSS" -lt 536 ]] || [[ "$TCP_MSS" -gt 1460 ]]; }; }; then
	echo "Invalid TCP_MSS: $TCP_MSS (expected 0 or 536..1460)" >&2
	exit 1
fi

if [[ "$PASSWORD_MODE" == "random" ]]; then
	TUNNEL_PASS="$(tr -dc 'A-Za-z0-9!@#%_' </dev/urandom | head -c 20 || true)"
	echo "Generated password for $TUNNEL_USER (save it now): $TUNNEL_PASS"
fi

# Logging & backup
if [[ "$DRY_RUN" -eq 0 ]]; then
	mkdir -p "$(dirname "$LOG_FILE")"
	exec > >(tee -a "$LOG_FILE") 2>&1
	TS="$(date +%Y%m%d-%H%M%S)"
	BDIR="${BACKUP_ROOT}/${TS}"
	mkdir -p "$BDIR" && chmod 700 "$BDIR"
	[[ -f "$SSHD_CONFIG" ]] && cp -a "$SSHD_CONFIG" "$BDIR/"
	[[ -f "$SSHD_DROPIN" ]] && cp -a "$SSHD_DROPIN" "$BDIR/"
	[[ -f "$REAPER_UNIT" ]] && cp -a "$REAPER_UNIT" "$BDIR/"
fi

# Create user if requested
if [[ "$CREATE_USER" -eq 1 && "$TUNNEL_USER" != "root" ]]; then
	if ! id "$TUNNEL_USER" >/dev/null 2>&1; then
		run_cmd useradd -r -m -s /usr/sbin/nologin "$TUNNEL_USER"
	fi
fi

# Set password if requested
if [[ -n "$TUNNEL_PASS" ]]; then
	if [[ "$DRY_RUN" -eq 1 ]]; then
		echo "[dry-run] chpasswd for $TUNNEL_USER"
	else
		printf '%s:%s\n' "$TUNNEL_USER" "$TUNNEL_PASS" | chpasswd
	fi
fi

# Build sshd Match block
build_match_block() {
	echo "# BEGIN wrtgate"
	if [[ -n "$ADD_SSH_PORT" ]]; then
		local _seen=""
		for _p in $SSHD_PORTS "$ADD_SSH_PORT"; do
			case " $_seen " in
				*" $_p "*) continue ;;
			esac
			echo "Port ${_p}"
			_seen="$_seen $_p"
		done
	fi
	cat << EOF
Match User ${TUNNEL_USER}
    GatewayPorts clientspecified
    AllowTcpForwarding remote
    PasswordAuthentication yes
EOF
	if [[ "$TUNNEL_USER" == "root" ]]; then
		echo "    PermitRootLogin yes"
	else
		echo "    PermitListen 0.0.0.0:${LUCI_PORT} 0.0.0.0:${SSH_FWD_PORT}"
		echo "    PermitTTY no"
	fi
	cat << EOF
    X11Forwarding no
    AllowAgentForwarding no
    ClientAliveInterval 30
    ClientAliveCountMax 3
# END wrtgate
EOF
}

MATCH_CONTENT="$(build_match_block)"

if [[ "$DRY_RUN" -eq 1 ]]; then
	echo "[dry-run] sshd config block:"
	echo "$MATCH_CONTENT"
else
	if grep -Eq '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/\*\.conf' "$SSHD_CONFIG" 2>/dev/null; then
		mkdir -p /etc/ssh/sshd_config.d
		printf '%s\n' "$MATCH_CONTENT" > "$SSHD_DROPIN"
		chmod 600 "$SSHD_DROPIN"
	else
		sed -i '/# BEGIN wrtgate/,/# END wrtgate/d' "$SSHD_CONFIG"
		printf '\n%s\n' "$MATCH_CONTENT" >> "$SSHD_CONFIG"
	fi

	if ! sshd -t; then
		echo "sshd -t failed! Rolling back..." >&2
		[[ -f "$BDIR/sshd_config" ]] && cp -a "$BDIR/sshd_config" "$SSHD_CONFIG"
		rm -f "$SSHD_DROPIN"
		exit 1
	fi

	SSHD_UNIT="$(detect_sshd_unit)"
	systemctl reload "$SSHD_UNIT"
fi

# Stale session reaper.
# OpenSSH (at least up to 10.6) postpones ClientAlive probes while there is
# activity on forwarded ports, so a dead router session can keep the ports for
# a long time. Kill it if nothing has arrived from the router for a while.
install_reaper() {
	if ! command -v systemctl >/dev/null 2>&1 || ! command -v ss >/dev/null 2>&1; then
		echo "systemd or ss not found: stale session reaper skipped."
		return 0
	fi
	if [[ "$DRY_RUN" -eq 1 ]]; then
		echo "[dry-run] install $REAPER_BIN and wrtgate-reaper.service"
		return 0
	fi
	cat > "$REAPER_BIN" << 'REAPER'
#!/bin/sh
# Usage: wrtgate-reaper <forwarded_port> [max_silence_sec] [second_forwarded_port]
# max_silence_sec must exceed router keepalive_interval * keepalive_count (default 15 * 5 = 75).
PORT="$1"
MAX_MS=$(( ${2:-90} * 1000 ))
PORT2="${3:-}"
while sleep 10; do
	pid="$(ss -ltnpH "sport = :$PORT" | sed -n 's/.*(("sshd[^"]*",pid=\([0-9]*\).*/\1/p' | head -n 1)"
	[ -n "$pid" ] || continue
	# The session's own connection to the router (exclude connections on forwarded ports)
	silent="$(ss -tinpH state established | awk -v p="pid=$pid," -v p1=":$PORT" -v p2="${PORT2:+:$PORT2}" '
		/^[^ \t]/ { hit = index($0, p) && $3 !~ (p1 "$") && (p2 == "" || $3 !~ (p2 "$")) }
		hit && match($0, /lastrcv:[0-9]+/) { print substr($0, RSTART + 8, RLENGTH - 8); exit }')"
	if [ -n "$silent" ] && [ "$silent" -gt "$MAX_MS" ]; then
		echo "killing stale session pid=$pid (silent for $((silent / 1000))s)"
		kill "$pid"
	fi
done
REAPER
	chmod 755 "$REAPER_BIN"
	cat > "$REAPER_UNIT" << UNIT
[Unit]
Description=WrtGate stale tunnel session reaper
After=network.target

[Service]
ExecStart=${REAPER_BIN} ${SSH_FWD_PORT} 90 ${LUCI_PORT}
Restart=always

[Install]
WantedBy=multi-user.target
UNIT
	systemctl daemon-reload
	systemctl enable wrtgate-reaper.service
	systemctl restart wrtgate-reaper.service
}

install_reaper

# Mobile TCP MSS clamping & PMTUD probing.
# Prevents oversized TCP segments (>1200B) from being silently dropped on LTE/4G/CGNAT links.
install_tcp_mss() {
	if [[ "$TCP_MSS" -eq 0 ]]; then
		if [[ -f "$MSS_UNIT" || -f "$MSS_BIN" || -f "$SYSCTL_DROPIN" ]]; then
			run_cmd systemctl disable --now wrtgate-mss.service 2>/dev/null || true
			[[ -x "$MSS_BIN" ]] && run_cmd "$MSS_BIN" stop || true
			run_cmd rm -f "$MSS_UNIT" "$MSS_BIN" "$SYSCTL_DROPIN"
			run_cmd systemctl daemon-reload 2>/dev/null || true
		fi
		return 0
	fi

	local _all_ports=""
	local _extra_wss=""
	[[ "$ENABLE_WSS" -eq 1 ]] && _extra_wss="$WSS_PORT"
	for _p in $SSHD_PORTS $ADD_SSH_PORT $_extra_wss "$LUCI_PORT" "$SSH_FWD_PORT"; do
		[[ -n "$_p" ]] || continue
		case " $_all_ports " in
			*" $_p "*) continue ;;
		esac
		_all_ports="${_all_ports:+${_all_ports},}${_p}"
	done

	if [[ "$DRY_RUN" -eq 1 ]]; then
		echo "[dry-run] write $SYSCTL_DROPIN (tcp_mtu_probing=1) and install $MSS_BIN ($TCP_MSS for ports $_all_ports)"
		return 0
	fi

	mkdir -p /etc/sysctl.d
	cat > "$SYSCTL_DROPIN" << 'SYSCTL'
# WrtGate mobile link resilience: recover from LTE/CGNAT PMTUD blackholes
net.ipv4.tcp_mtu_probing = 1
SYSCTL
	sysctl -q -p "$SYSCTL_DROPIN" 2>/dev/null || true

	cat > "$MSS_BIN" << 'MSSSCRIPT'
#!/bin/sh
# Usage: wrtgate-mss start|stop <mss> <comma-separated-ports>
ACTION="${1:-start}"
MSS="${2:-1200}"
PORTS="${3:-22,2222,8088}"

cleanup() {
	if command -v nft >/dev/null 2>&1; then
		nft delete table inet wrtgate_mss 2>/dev/null || true
	fi
	if command -v iptables >/dev/null 2>&1; then
		iptables -t mangle -D OUTPUT -j WRTGATE_MSS 2>/dev/null || true
		iptables -t mangle -F WRTGATE_MSS 2>/dev/null || true
		iptables -t mangle -X WRTGATE_MSS 2>/dev/null || true
	fi
}

case "$ACTION" in
	stop)
		cleanup
		exit 0
		;;
	start)
		cleanup
		if command -v nft >/dev/null 2>&1; then
			if nft -f - <<EOF 2>/dev/null
table inet wrtgate_mss {
	chain output {
		type filter hook output priority mangle; policy accept;
		tcp sport { ${PORTS} } tcp flags syn / syn,rst tcp option maxseg size set ${MSS}
	}
}
EOF
			then
				exit 0
			fi
		fi
		if command -v iptables >/dev/null 2>&1; then
			iptables -t mangle -N WRTGATE_MSS 2>/dev/null || iptables -t mangle -F WRTGATE_MSS
			OLD_IFS="$IFS"
			IFS=','
			for p in $PORTS; do
				[ -n "$p" ] || continue
				iptables -t mangle -A WRTGATE_MSS -p tcp --sport "$p" --tcp-flags SYN,RST SYN -j TCPMSS --set-mss "$MSS" 2>/dev/null || true
			done
			IFS="$OLD_IFS"
			iptables -t mangle -C OUTPUT -j WRTGATE_MSS 2>/dev/null || iptables -t mangle -I OUTPUT 1 -j WRTGATE_MSS
		fi
		;;
esac
MSSSCRIPT
	chmod 755 "$MSS_BIN"

	if command -v systemctl >/dev/null 2>&1; then
		cat > "$MSS_UNIT" << UNIT
[Unit]
Description=WrtGate TCP MSS clamping for mobile tunnel links
After=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=${MSS_BIN} start ${TCP_MSS} ${_all_ports}
ExecStop=${MSS_BIN} stop

[Install]
WantedBy=multi-user.target
UNIT
		systemctl daemon-reload
		systemctl enable wrtgate-mss.service
		systemctl restart wrtgate-mss.service
	else
		"$MSS_BIN" start "$TCP_MSS" "$_all_ports"
	fi
}

install_tcp_mss

# Optional standalone WSS reverse tunnel server (bypasses carrier DPI / 16KB SSH drops)
install_wss_server() {
	[[ "$ENABLE_WSS" -eq 1 ]] || return 0

	local _arch=""
	case "$(uname -m)" in
		x86_64|amd64)  _arch="amd64" ;;
		aarch64|arm64) _arch="arm64" ;;
		armv7*|armhf)  _arch="armv7" ;;
		*)
			echo "Unsupported VPS architecture for wrtgate-tunnel: $(uname -m)" >&2
			exit 1
			;;
	esac

	if [[ -z "$WSS_TOKEN" ]]; then
		if [[ -n "$TUNNEL_PASS" ]]; then
			WSS_TOKEN="$TUNNEL_PASS"
		elif [[ -s "$TUNNEL_SECRET" ]]; then
			WSS_TOKEN="$(tr -d '\r\n' < "$TUNNEL_SECRET")"
		else
			WSS_TOKEN="$(tr -dc 'A-Za-z0-9_-' </dev/urandom | head -c 24 || true)"
			echo "Generated WSS auth token (save it for router /etc/wrtgate/secret): $WSS_TOKEN"
		fi
	fi

	local _tls_flags=""
	if [[ "$WSS_BEHIND_PROXY" -eq 1 ]]; then
		_tls_flags="--tls=false"
	else
		_tls_flags="--tls=true"
		if [[ -n "$WSS_CERT" && -n "$WSS_KEY" ]]; then
			_tls_flags="$_tls_flags --cert ${WSS_CERT} --key ${WSS_KEY}"
		else
			local _sni="${WSS_SNI:-$(hostname -f 2>/dev/null || echo localhost)}"
			_tls_flags="$_tls_flags --sni ${_sni}"
		fi
	fi

	local _asset="wrtgate-tunnel-linux-${_arch}"
	local _base="${GITHUB_MIRROR:-https://github.com}"
	local _dl_url=""
	if [[ "$WRTGATE_VERSION" == "latest" ]]; then
		_dl_url="${_base%/}/${REPO}/releases/latest/download/${_asset}"
	else
		_dl_url="${_base%/}/${REPO}/releases/download/v${WRTGATE_VERSION#v}/${_asset}"
	fi

	if [[ "$DRY_RUN" -eq 1 ]]; then
		echo "[dry-run] install $TUNNEL_BIN (from ${WSS_BIN_SRC:-$_dl_url})"
		echo "[dry-run] write $TUNNEL_SECRET and $TUNNEL_UNIT (listen ${WSS_BIND}:${WSS_PORT}, path ${WSS_PATH}, ${_tls_flags})"
		return 0
	fi

	local _tmp_bin="${TUNNEL_BIN}.tmp.$$"
	if [[ -n "$WSS_BIN_SRC" ]]; then
		[[ -f "$WSS_BIN_SRC" ]] || { echo "WSS binary not found: $WSS_BIN_SRC" >&2; exit 1; }
		if [[ "$(readlink -f "$WSS_BIN_SRC" 2>/dev/null || echo "$WSS_BIN_SRC")" != "$(readlink -f "$TUNNEL_BIN" 2>/dev/null || echo "$TUNNEL_BIN")" ]]; then
			cp -f "$WSS_BIN_SRC" "$_tmp_bin"
			chmod 755 "$_tmp_bin"
			mv -f "$_tmp_bin" "$TUNNEL_BIN"
		fi
	else
		echo "Downloading ${_asset} from ${_dl_url}..."
		if command -v curl >/dev/null 2>&1; then
			curl -fsSL -o "$_tmp_bin" "$_dl_url"
		elif command -v wget >/dev/null 2>&1; then
			wget -qO "$_tmp_bin" "$_dl_url"
		else
			echo "Neither curl nor wget found to download wrtgate-tunnel" >&2
			exit 1
		fi
		chmod 755 "$_tmp_bin"
		mv -f "$_tmp_bin" "$TUNNEL_BIN"
	fi

	mkdir -p "$(dirname "$TUNNEL_SECRET")" && chmod 700 "$(dirname "$TUNNEL_SECRET")"
	(umask 077; printf '%s\n' "$WSS_TOKEN" > "$TUNNEL_SECRET"; chmod 600 "$TUNNEL_SECRET")

	cat > "$TUNNEL_UNIT" << UNIT
[Unit]
Description=WrtGate WebSocket/TLS reverse tunnel server
After=network-online.target

[Service]
ExecStart=${TUNNEL_BIN} server --listen ${WSS_BIND}:${WSS_PORT} --path ${WSS_PATH} --secret-file ${TUNNEL_SECRET} --allow-ports ${LUCI_PORT},${SSH_FWD_PORT} ${_tls_flags}
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
UNIT
	systemctl daemon-reload
	systemctl enable wrtgate-tunnel.service
	systemctl restart wrtgate-tunnel.service
}

install_wss_server

# Include extra sshd port and standalone WSS port in firewall rules if requested
if [[ -n "$ADD_SSH_PORT" ]]; then
	SSHD_PORTS="${SSHD_PORTS} ${ADD_SSH_PORT}"
fi
if [[ "$ENABLE_WSS" -eq 1 && "$WSS_BEHIND_PROXY" -eq 0 ]]; then
	SSHD_PORTS="${SSHD_PORTS} ${WSS_PORT}"
fi

# Firewall setup: ALWAYS ensure sshd port is allowed FIRST
apply_firewall() {
	local fw="$DETECTED_FW"
	case "$fw" in
		none) return 0 ;;
		ufw)
			for sp in $SSHD_PORTS; do
				run_cmd ufw allow "${sp}/tcp" comment 'sshd' || true
			done
			for fp in "$LUCI_PORT" "$SSH_FWD_PORT"; do
				if [[ -n "$ALLOW_FROM" ]]; then
					IFS=',' read -ra _cidrs <<< "$ALLOW_FROM"
					for c in "${_cidrs[@]}"; do
						run_cmd ufw allow from "$c" to any port "$fp" proto tcp comment 'wrtgate'
					done
				else
					run_cmd ufw allow "${fp}/tcp" comment 'wrtgate'
				fi
			done
			if [[ "${ENABLE_FW:-0}" -eq 1 ]]; then
				run_cmd ufw --force enable
			fi
			;;
		firewalld)
			if systemctl is-active --quiet firewalld 2>/dev/null; then
				for sp in $SSHD_PORTS; do
					run_cmd firewall-cmd --permanent --add-port="${sp}/tcp" || true
				done
				for fp in "$LUCI_PORT" "$SSH_FWD_PORT"; do
					if [[ -n "$ALLOW_FROM" ]]; then
						IFS=',' read -ra _cidrs <<< "$ALLOW_FROM"
						for c in "${_cidrs[@]}"; do
							run_cmd firewall-cmd --permanent --add-rich-rule="rule family='ipv4' source address='$c' port protocol='tcp' port='$fp' accept"
						done
					else
						run_cmd firewall-cmd --permanent --add-port="${fp}/tcp"
					fi
				done
				run_cmd firewall-cmd --reload
			fi
			;;
		iptables)
			for fp in "$LUCI_PORT" "$SSH_FWD_PORT"; do
				if [[ -n "$ALLOW_FROM" ]]; then
					IFS=',' read -ra _cidrs <<< "$ALLOW_FROM"
					for c in "${_cidrs[@]}"; do
						run_cmd iptables -C INPUT -p tcp -s "$c" --dport "$fp" -m comment --comment "wrtgate" -j ACCEPT 2>/dev/null || \
							run_cmd iptables -I INPUT -p tcp -s "$c" --dport "$fp" -m comment --comment "wrtgate" -j ACCEPT
					done
				else
					run_cmd iptables -C INPUT -p tcp --dport "$fp" -m comment --comment "wrtgate" -j ACCEPT 2>/dev/null || \
						run_cmd iptables -I INPUT -p tcp --dport "$fp" -m comment --comment "wrtgate" -j ACCEPT
				fi
			done
			;;
		nftables)
			echo "Detected nftables. Ensure TCP ports $LUCI_PORT and $SSH_FWD_PORT are allowed in your nftables ruleset."
			;;
	esac
}

apply_firewall

# SELinux (RHEL family)
if command -v getenforce >/dev/null 2>&1 && [[ "$(getenforce 2>/dev/null)" == "Enforcing" ]]; then
	if command -v semanage >/dev/null 2>&1; then
		for fp in "$LUCI_PORT" "$SSH_FWD_PORT"; do
			run_cmd semanage port -a -t ssh_port_t -p tcp "$fp" 2>/dev/null || \
				run_cmd semanage port -m -t ssh_port_t -p tcp "$fp" 2>/dev/null || true
		done
	else
		echo "SELinux is Enforcing. Install policycoreutils-python-utils and allow ports $LUCI_PORT, $SSH_FWD_PORT in ssh_port_t."
	fi
fi

# fail2ban
case "$FAIL2BAN_MODE" in
	show)
		command -v fail2ban-client >/dev/null 2>&1 && fail2ban-client status sshd || echo "fail2ban not installed"
		;;
	ignore=*)
		_ips="${FAIL2BAN_MODE#ignore=}"
		if command -v fail2ban-client >/dev/null 2>&1; then
			IFS=',' read -ra _iplist <<< "$_ips"
			for ip in "${_iplist[@]}"; do
				run_cmd fail2ban-client set sshd addignoreip "$ip" || true
			done
		fi
		;;
esac

t_msg done_title
echo "WrtGate settings:"
echo "  VPS user        : $TUNNEL_USER"
echo "  Remote LuCI port: $LUCI_PORT"
echo "  Remote SSH port : $SSH_FWD_PORT"
if [[ "$ENABLE_WSS" -eq 1 ]]; then
	echo "  WSS server      : ${WSS_BIND}:${WSS_PORT}${WSS_PATH} (behind_proxy=${WSS_BEHIND_PROXY})"
	if [[ "$WSS_BEHIND_PROXY" -eq 1 ]]; then
		echo ""
		echo "Add this location block to your nginx HTTPS (443) server block:"
		cat << NGINX
  location ${WSS_PATH} {
      proxy_pass http://127.0.0.1:${WSS_PORT};
      proxy_http_version 1.1;
      proxy_set_header Upgrade \$http_upgrade;
      proxy_set_header Connection "upgrade";
      proxy_set_header Host \$host;
      proxy_read_timeout 3600s;
      proxy_send_timeout 3600s;
      proxy_buffering off;
  }
NGINX
	fi
fi
echo "Verify after router connects:"
echo "  ss -ltnp | grep -E ':(${LUCI_PORT}|${SSH_FWD_PORT})'"
