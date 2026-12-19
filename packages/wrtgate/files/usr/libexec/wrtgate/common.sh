#!/bin/sh
# WrtGate common library (POSIX sh / BusyBox ash compatible)

WRTGATE_DIR="${WRTGATE_DIR:-/etc/wrtgate}"
WRTGATE_SECRET_FILE="${WRTGATE_SECRET_FILE:-$WRTGATE_DIR/secret}"
WRTGATE_KNOWN_HOSTS="${WRTGATE_KNOWN_HOSTS:-$WRTGATE_DIR/known_hosts}"
WRTGATE_RUN_DIR="${WRTGATE_RUN_DIR:-/var/run/wrtgate}"
WRTGATE_STATUS_FILE="${WRTGATE_STATUS_FILE:-$WRTGATE_RUN_DIR/status}"
WRTGATE_SSH_CONFIG="${WRTGATE_SSH_CONFIG:-$WRTGATE_RUN_DIR/ssh_config}"
WRTGATE_SSH_ERR="${WRTGATE_SSH_ERR:-$WRTGATE_RUN_DIR/ssh.err}"
WRTGATE_CONNECTED_MARKER="${WRTGATE_CONNECTED_MARKER:-$WRTGATE_RUN_DIR/connected}"
WRTGATE_LOG_FILE="${WRTGATE_LOG_FILE:-/var/log/wrtgate.log}"
WRTGATE_UCI_PKG="${WRTGATE_UCI_PKG:-wrtgate}"
WRTGATE_PROC_NET_TCP="${WRTGATE_PROC_NET_TCP:-/proc/net/tcp}"
WRTGATE_PROC_NET_TCP6="${WRTGATE_PROC_NET_TCP6:-/proc/net/tcp6}"
WRTGATE_PROC_UPTIME="${WRTGATE_PROC_UPTIME:-/proc/uptime}"
WRTGATE_TUNNEL_BIN="${WRTGATE_TUNNEL_BIN:-/usr/bin/wrtgate-tunnel}"
WRTGATE_VERSION="${WRTGATE_VERSION:-1.0.8}"

_WRTGATE_LOG_WRITES=0
_WRTGATE_LAST_ERR=""

# --- Config helpers ---

cfg_get() {
	_key="$1"
	_def="${2-}"
	_val="$(uci -q get "${WRTGATE_UCI_PKG}.main.${_key}" 2>/dev/null)"
	if [ -n "$_val" ]; then
		printf '%s' "$_val"
	else
		printf '%s' "$_def"
	fi
}

load_config() {
	CFG_enabled="$(cfg_get enabled 0)"
	CFG_transport="$(cfg_get transport ssh)"
	CFG_vps_host="$(cfg_get vps_host '')"
	CFG_vps_port="$(cfg_get vps_port 22)"
	CFG_vps_user="$(cfg_get vps_user root)"
	CFG_ws_url="$(cfg_get ws_url '')"
	CFG_ws_sni="$(cfg_get ws_sni '')"
	CFG_ws_insecure="$(cfg_get ws_insecure 0)"
	CFG_ws_fallback_ssh="$(cfg_get ws_fallback_ssh 0)"
	CFG_use_socks="$(cfg_get use_socks 1)"
	CFG_socks_host="$(cfg_get socks_host 127.0.0.1)"
	CFG_socks_port="$(cfg_get socks_port 1085)"
	CFG_socks_fallback="$(cfg_get socks_fallback 0)"
	CFG_bind_interface="$(cfg_get bind_interface '')"
	CFG_remote_luci_port="$(cfg_get remote_luci_port 8088)"
	CFG_remote_ssh_port="$(cfg_get remote_ssh_port 2222)"
	CFG_lang="$(cfg_get lang auto)"
	CFG_local_luci_port="$(cfg_get local_luci_port 80)"
	CFG_local_ssh_port="$(cfg_get local_ssh_port 22)"
	CFG_remote_bind="$(cfg_get remote_bind 0.0.0.0)"
	CFG_host_key_check="$(cfg_get host_key_check off)"
	CFG_profile="$(cfg_get profile mobile)"
	CFG_keepalive_interval="$(cfg_get keepalive_interval 15)"
	CFG_keepalive_count="$(cfg_get keepalive_count 5)"
	CFG_connect_timeout="$(cfg_get connect_timeout 30)"
	CFG_backoff_min="$(cfg_get backoff_min 5)"
	CFG_backoff_max="$(cfg_get backoff_max 60)"
	CFG_stable_after="$(cfg_get stable_after 60)"
	CFG_ipqos_none="$(cfg_get ipqos_none 1)"
	CFG_tcp_keepalive="$(cfg_get tcp_keepalive 0)"
	CFG_tcp_mss="$(cfg_get tcp_mss 1200)"
	CFG_log_max_kb="$(cfg_get log_max_kb 64)"
	CFG_log_level="$(cfg_get log_level info)"
	CFG_log_syslog="$(cfg_get log_syslog 0)"
}

# --- Validation ---

_has_unsafe_chars() {
	case "$1" in
		*[[:space:]\;\$\`\'\"\\\|\&\<\>]*) return 0 ;;
	esac
	_nl="$(printf '\n\r')"
	case "$1" in
		*["$_nl"]*) return 0 ;;
	esac
	return 1
}

_is_uint() {
	_v="$1"
	_min="$2"
	_max="$3"
	case "$_v" in
		''|*[!0-9]*) return 1 ;;
	esac
	[ "$_v" -ge "$_min" ] 2>/dev/null && [ "$_v" -le "$_max" ] 2>/dev/null
}

_is_ipv4() {
	_ip="$1"
	case "$_ip" in
		*[!0-9.]*|.*|*.|*..*) return 1 ;;
	esac
	_old_ifs="$IFS"
	IFS='.'
	# shellcheck disable=SC2086
	set -- $_ip
	IFS="$_old_ifs"
	[ $# -eq 4 ] || return 1
	for _oct in "$1" "$2" "$3" "$4"; do
		_is_uint "$_oct" 0 255 || return 1
	done
	return 0
}

_is_ipv6() {
	_ip="$1"
	case "$_ip" in
		*:*) ;;
		*) return 1 ;;
	esac
	case "$_ip" in
		*[!0-9a-fA-F:]*) return 1 ;;
	esac
	return 0
}

_is_hostname() {
	_h="$1"
	[ -n "$_h" ] || return 1
	[ "${#_h}" -le 253 ] || return 1
	printf '%s\n' "$_h" | grep -Eq '^[A-Za-z0-9]([A-Za-z0-9.-]{0,251}[A-Za-z0-9])?$'
}

_is_host() {
	_is_ipv4 "$1" || _is_ipv6 "$1" || _is_hostname "$1"
}

_is_local_host() {
	[ "$1" = "localhost" ] || _is_ipv4 "$1"
}

_is_username() {
	printf '%s\n' "$1" | grep -Eq '^[a-z_][a-z0-9_-]{0,31}$'
}

_is_remote_bind() {
	[ "$1" = "*" ] || _is_ipv4 "$1"
}

_is_ifname() {
	printf '%s\n' "$1" | grep -Eq '^[A-Za-z0-9][A-Za-z0-9_.:-]{0,14}$'
}

_is_ws_url() {
	printf '%s\n' "$1" | grep -Eq '^wss?://[][A-Za-z0-9._:-]+(/[^[:space:]]*)?$'
}

ws_url_host() {
	_u="${1#wss://}"
	_u="${_u#ws://}"
	_u="${_u%%/*}"
	case "$_u" in
		\[*\]:*) _u="${_u#\[}"; _u="${_u%%\]*}" ;;
		\[*\])   _u="${_u#\[}"; _u="${_u%\]}" ;;
		*:*)     _u="${_u%%:*}" ;;
	esac
	printf '%s' "$_u"
}

effective_endpoint_host() {
	if [ -n "${CFG_vps_host:-}" ]; then
		printf '%s' "$CFG_vps_host"
	elif [ "${CFG_transport:-ssh}" = "wss" ] && [ -n "${CFG_ws_url:-}" ]; then
		ws_url_host "$CFG_ws_url"
	fi
}

validate_value() {
	_k="$1"
	_v="$2"
	if [ -n "$_v" ] && _has_unsafe_chars "$_v"; then
		_WRTGATE_LAST_ERR="$_k: unsafe characters"
		return 1
	fi
	case "$_k" in
		enabled|use_socks|socks_fallback|ipqos_none|tcp_keepalive|log_syslog|ws_insecure|ws_fallback_ssh)
			[ "$_v" = "0" ] || [ "$_v" = "1" ] || { _WRTGATE_LAST_ERR="$_k must be 0 or 1"; return 1; }
			;;
		transport)
			[ "$_v" = "ssh" ] || [ "$_v" = "wss" ] || { _WRTGATE_LAST_ERR="invalid transport (expected ssh or wss)"; return 1; }
			;;
		ws_url)
			[ -z "$_v" ] || _is_ws_url "$_v" || { _WRTGATE_LAST_ERR="invalid ws_url (expected wss://host[:port]/path)"; return 1; }
			;;
		ws_sni)
			[ -z "$_v" ] || _is_host "$_v" || { _WRTGATE_LAST_ERR="invalid ws_sni"; return 1; }
			;;
		bind_interface)
			[ -z "$_v" ] || _is_ifname "$_v" || { _WRTGATE_LAST_ERR="invalid bind_interface"; return 1; }
			;;
		tcp_mss)
			[ "$_v" = "0" ] || _is_uint "$_v" 536 1460 || { _WRTGATE_LAST_ERR="invalid tcp_mss (0 or 536..1460)"; return 1; }
			;;
		profile)
			case "$_v" in
				mobile|standard|custom) ;;
				*) _WRTGATE_LAST_ERR="invalid profile"; return 1 ;;
			esac
			;;
		vps_host)
			[ -z "$_v" ] || _is_host "$_v" || { _WRTGATE_LAST_ERR="invalid vps_host"; return 1; }
			;;
		vps_port|socks_port|remote_luci_port|remote_ssh_port|local_luci_port|local_ssh_port)
			_is_uint "$_v" 1 65535 || { _WRTGATE_LAST_ERR="invalid port $_k"; return 1; }
			;;
		vps_user)
			_is_username "$_v" || { _WRTGATE_LAST_ERR="invalid vps_user"; return 1; }
			;;
		socks_host)
			_is_local_host "$_v" || { _WRTGATE_LAST_ERR="invalid socks_host"; return 1; }
			;;
		remote_bind)
			_is_remote_bind "$_v" || { _WRTGATE_LAST_ERR="invalid remote_bind"; return 1; }
			;;
		host_key_check)
			[ "$_v" = "off" ] || [ "$_v" = "tofu" ] || { _WRTGATE_LAST_ERR="invalid host_key_check"; return 1; }
			;;
		lang)
			[ "$_v" = "auto" ] || [ "$_v" = "en" ] || [ "$_v" = "ru" ] || { _WRTGATE_LAST_ERR="invalid lang"; return 1; }
			;;
		log_level)
			case "$_v" in
				error|warn|info|debug) ;;
				*) _WRTGATE_LAST_ERR="invalid log_level"; return 1 ;;
			esac
			;;
		keepalive_interval)
			_is_uint "$_v" 5 300 || { _WRTGATE_LAST_ERR="invalid keepalive_interval"; return 1; }
			;;
		keepalive_count)
			_is_uint "$_v" 1 20 || { _WRTGATE_LAST_ERR="invalid keepalive_count"; return 1; }
			;;
		connect_timeout)
			_is_uint "$_v" 5 120 || { _WRTGATE_LAST_ERR="invalid connect_timeout"; return 1; }
			;;
		backoff_min)
			_is_uint "$_v" 5 600 || { _WRTGATE_LAST_ERR="invalid backoff_min"; return 1; }
			;;
		backoff_max)
			_is_uint "$_v" 15 3600 || { _WRTGATE_LAST_ERR="invalid backoff_max"; return 1; }
			;;
		stable_after)
			_is_uint "$_v" 10 3600 || { _WRTGATE_LAST_ERR="invalid stable_after"; return 1; }
			;;
		log_max_kb)
			_is_uint "$_v" 16 1024 || { _WRTGATE_LAST_ERR="invalid log_max_kb"; return 1; }
			;;
		*)
			_WRTGATE_LAST_ERR="unknown key: $_k"
			return 1
			;;
	esac
	return 0
}

validate_config() {
	_WRTGATE_LAST_ERR=""
	validate_value enabled "$CFG_enabled" || return 1
	validate_value transport "$CFG_transport" || return 1
	validate_value vps_host "$CFG_vps_host" || return 1
	validate_value vps_port "$CFG_vps_port" || return 1
	validate_value vps_user "$CFG_vps_user" || return 1
	validate_value ws_url "$CFG_ws_url" || return 1
	validate_value ws_sni "$CFG_ws_sni" || return 1
	validate_value ws_insecure "$CFG_ws_insecure" || return 1
	validate_value ws_fallback_ssh "$CFG_ws_fallback_ssh" || return 1
	validate_value use_socks "$CFG_use_socks" || return 1
	validate_value socks_host "$CFG_socks_host" || return 1
	validate_value socks_port "$CFG_socks_port" || return 1
	validate_value socks_fallback "$CFG_socks_fallback" || return 1
	validate_value bind_interface "$CFG_bind_interface" || return 1
	validate_value remote_luci_port "$CFG_remote_luci_port" || return 1
	validate_value remote_ssh_port "$CFG_remote_ssh_port" || return 1
	validate_value lang "$CFG_lang" || return 1
	validate_value local_luci_port "$CFG_local_luci_port" || return 1
	validate_value local_ssh_port "$CFG_local_ssh_port" || return 1
	validate_value remote_bind "$CFG_remote_bind" || return 1
	validate_value host_key_check "$CFG_host_key_check" || return 1
	validate_value profile "$CFG_profile" || return 1
	validate_value keepalive_interval "$CFG_keepalive_interval" || return 1
	validate_value keepalive_count "$CFG_keepalive_count" || return 1
	validate_value connect_timeout "$CFG_connect_timeout" || return 1
	validate_value backoff_min "$CFG_backoff_min" || return 1
	validate_value backoff_max "$CFG_backoff_max" || return 1
	validate_value stable_after "$CFG_stable_after" || return 1
	validate_value ipqos_none "$CFG_ipqos_none" || return 1
	validate_value tcp_keepalive "$CFG_tcp_keepalive" || return 1
	validate_value tcp_mss "$CFG_tcp_mss" || return 1
	validate_value log_max_kb "$CFG_log_max_kb" || return 1
	validate_value log_level "$CFG_log_level" || return 1
	validate_value log_syslog "$CFG_log_syslog" || return 1

	if [ "$CFG_remote_luci_port" -eq "$CFG_remote_ssh_port" ]; then
		_WRTGATE_LAST_ERR="remote_luci_port must differ from remote_ssh_port"
		return 1
	fi
	if [ "$CFG_backoff_min" -gt "$CFG_backoff_max" ]; then
		_WRTGATE_LAST_ERR="backoff_min must be <= backoff_max"
		return 1
	fi
	return 0
}

# --- Logging ---

_log_level_num() {
	case "$1" in
		ERROR|error) printf '0' ;;
		WARN|warn)   printf '1' ;;
		INFO|info)   printf '2' ;;
		DEBUG|debug) printf '3' ;;
		*)           printf '2' ;;
	esac
}

_rotate_log_if_needed() {
	_max_kb="${CFG_log_max_kb:-64}"
	_max_bytes=$((_max_kb * 1024))
	[ -f "$WRTGATE_LOG_FILE" ] || return 0
	_sz="$(wc -c < "$WRTGATE_LOG_FILE" 2>/dev/null | tr -d ' ')"
	case "$_sz" in
		''|*[!0-9]*) return 0 ;;
	esac
	if [ "$_sz" -ge "$_max_bytes" ]; then
		mv -f "$WRTGATE_LOG_FILE" "${WRTGATE_LOG_FILE}.1" 2>/dev/null || true
	fi
}

log_msg() {
	_lvl="$1"
	shift
	_msg="$*"
	_cfg_lvl="${CFG_log_level:-info}"
	[ "$(_log_level_num "$_lvl")" -le "$(_log_level_num "$_cfg_lvl")" ] || return 0

	_log_dir="${WRTGATE_LOG_FILE%/*}"
	[ -d "$_log_dir" ] || mkdir -p "$_log_dir" 2>/dev/null || true

	if [ "$_WRTGATE_LOG_WRITES" -eq 0 ] || [ "$_WRTGATE_LOG_WRITES" -ge 20 ]; then
		_rotate_log_if_needed
		_WRTGATE_LOG_WRITES=0
	fi
	_WRTGATE_LOG_WRITES=$((_WRTGATE_LOG_WRITES + 1))

	_ts="$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)"
	[ -n "$_ts" ] || _ts="1970-01-01 00:00:00"
	printf '%s [%s] %s\n' "$_ts" "$_lvl" "$_msg" >> "$WRTGATE_LOG_FILE"

	if [ "${CFG_log_syslog:-0}" = "1" ] && command -v logger >/dev/null 2>&1; then
		logger -t wrtgate "[$_lvl] $_msg" 2>/dev/null || true
	fi
}

# --- Time & Network ---

uptime_s() {
	if [ -r "$WRTGATE_PROC_UPTIME" ]; then
		read -r _up _rest < "$WRTGATE_PROC_UPTIME"
		printf '%s' "${_up%%.*}"
	else
		date '+%s'
	fi
}

listening() {
	_lhost="$1"
	_lport="$2"
	_is_uint "$_lport" 1 65535 || return 1

	_hex_ip_le=""
	_hex_ip_be=""
	if [ "$_lhost" = "localhost" ]; then
		_lhost="127.0.0.1"
	fi
	if _is_ipv4 "$_lhost"; then
		_old_ifs="$IFS"
		IFS='.'
		# shellcheck disable=SC2086
		set -- $_lhost
		IFS="$_old_ifs"
		_hex_ip_le="$(printf '%02X%02X%02X%02X' "$4" "$3" "$2" "$1")"
		_hex_ip_be="$(printf '%02X%02X%02X%02X' "$1" "$2" "$3" "$4")"
	fi

	awk -v port="$_lport" -v le="$_hex_ip_le" -v be="$_hex_ip_be" '
	BEGIN {
		phex = sprintf("%04X", port)
		found = 0
	}
	NR == 1 { next }
	{
		split($2, a, ":")
		ip = toupper(a[1])
		p = toupper(a[2])
		st = toupper($4)
		if (st == "0A" && p == phex) {
			if (le == "" || ip == "00000000" || ip == le || ip == be ||
			    ip == "00000000000000000000000000000000" ||
			    (le == "0100007F" && (ip == "00000000000000000000000001000000" || ip == "00000000000000000000000000000001"))) {
				found = 1
				exit 0
			}
		}
	}
	END { exit (found ? 0 : 1) }
	' "$WRTGATE_PROC_NET_TCP" "$WRTGATE_PROC_NET_TCP6" 2>/dev/null
}

has_default_route() {
	if command -v ip >/dev/null 2>&1; then
		_r="$(ip route show default 2>/dev/null)"
		[ -n "$_r" ] && return 0
		_r6="$(ip -6 route show default 2>/dev/null)"
		[ -n "$_r6" ] && return 0
		return 1
	fi
	return 0
}

# --- Status file (atomic write, line-by-line read) ---

write_status() {
	_st="$1"
	_err="$2"
	_since="$3"
	_attempt="$4"
	_retry_at="$5"
	_sessions="$6"
	_last_ok="$7"
	_pid="$8"

	[ -d "$WRTGATE_RUN_DIR" ] || { mkdir -p "$WRTGATE_RUN_DIR" && chmod 700 "$WRTGATE_RUN_DIR"; }
	_tmp="${WRTGATE_STATUS_FILE}.tmp.$$"
	{
		printf 'state=%s\n' "$_st"
		printf 'error=%s\n' "$_err"
		printf 'since=%s\n' "$_since"
		printf 'attempt=%s\n' "$_attempt"
		printf 'retry_at=%s\n' "$_retry_at"
		printf 'sessions=%s\n' "$_sessions"
		printf 'last_ok_epoch=%s\n' "$_last_ok"
		printf 'pid=%s\n' "$_pid"
	} > "$_tmp" && mv -f "$_tmp" "$WRTGATE_STATUS_FILE"
}

read_status() {
	ST_state="stopped"
	ST_error=""
	ST_since="0"
	ST_attempt="0"
	ST_retry_at="0"
	ST_sessions="0"
	ST_last_ok_epoch="0"
	ST_pid=""

	[ -r "$WRTGATE_STATUS_FILE" ] || return 1
	while IFS='=' read -r _k _v; do
		case "$_k" in
			state)         ST_state="$_v" ;;
			error)         ST_error="$_v" ;;
			since)         ST_since="$_v" ;;
			attempt)       ST_attempt="$_v" ;;
			retry_at)      ST_retry_at="$_v" ;;
			sessions)      ST_sessions="$_v" ;;
			last_ok_epoch) ST_last_ok_epoch="$_v" ;;
			pid)           ST_pid="$_v" ;;
		esac
	done < "$WRTGATE_STATUS_FILE"
	return 0
}

# --- Error classification ---

classify_error() {
	_rc="$1"
	_errfile="$2"

	if [ "$_rc" -eq 5 ]; then
		printf 'E_AUTH'
		return 0
	fi
	if [ -r "$_errfile" ]; then
		if grep -qiE 'Permission denied(, please try again| \()|Authentication failed|Too many authentication failures' "$_errfile"; then
			printf 'E_AUTH'
			return 0
		fi
		if grep -qiE 'REMOTE HOST IDENTIFICATION HAS CHANGED|Host key verification failed' "$_errfile"; then
			printf 'E_HOSTKEY'
			return 0
		fi
	fi
	if [ "$_rc" -eq 6 ] || [ "$_rc" -eq 7 ]; then
		printf 'E_HOSTKEY'
		return 0
	fi
	if [ -r "$_errfile" ]; then
		if grep -qiE 'remote port forwarding failed|Could not request remote forwarding' "$_errfile"; then
			printf 'E_FORWARD'
			return 0
		fi
		if grep -qiE 'Connection refused|timed out|Timeout, server .* not responding|No route to host|Network is unreachable|Connection closed|Connection failed|kex_exchange_identification|Could not resolve|Connection reset|Broken pipe|socat\[|websocket:|EOF' "$_errfile"; then
			printf 'E_NETWORK'
			return 0
		fi
	fi
	printf 'E_UNKNOWN'
}

# --- TCP MSS / MTU clamping (mobile PMTUD blackhole protection) ---

cleanup_tcp_mss() {
	[ "${WRTGATE_SKIP_MSS:-0}" = "1" ] && return 0
	if command -v nft >/dev/null 2>&1; then
		nft delete table inet wrtgate 2>/dev/null || true
	fi
	if command -v iptables >/dev/null 2>&1; then
		iptables -t mangle -D OUTPUT -j WRTGATE_MSS 2>/dev/null || true
		iptables -t mangle -F WRTGATE_MSS 2>/dev/null || true
		iptables -t mangle -X WRTGATE_MSS 2>/dev/null || true
	fi
}

apply_tcp_mss() {
	[ "${WRTGATE_SKIP_MSS:-0}" = "1" ] && return 0
	_mss="${CFG_tcp_mss:-0}"
	if [ -z "$_mss" ] || [ "$_mss" -eq 0 ] 2>/dev/null; then
		cleanup_tcp_mss
		return 0
	fi
	if [ -w /proc/sys/net/ipv4/tcp_mtu_probing ]; then
		printf '1\n' > /proc/sys/net/ipv4/tcp_mtu_probing 2>/dev/null || true
	fi
	if command -v nft >/dev/null 2>&1; then
		nft delete table inet wrtgate 2>/dev/null || true
		if nft -f - <<EOF 2>/dev/null
table inet wrtgate {
	chain output {
		type filter hook output priority mangle; policy accept;
		oifname != "lo" tcp flags syn / syn,rst tcp option maxseg size set ${_mss}
	}
	chain prerouting {
		type filter hook prerouting priority mangle; policy accept;
		iifname != "lo" fib daddr type local tcp flags syn / syn,rst tcp option maxseg size set ${_mss}
	}
}
EOF
		then
			log_msg DEBUG "Applied nftables TCP MSS clamp (${_mss})"
			return 0
		fi
		# Fallback if fib expression is unavailable in kernel
		nft delete table inet wrtgate 2>/dev/null || true
		if nft -f - <<EOF 2>/dev/null
table inet wrtgate {
	chain output {
		type filter hook output priority mangle; policy accept;
		oifname != "lo" tcp flags syn / syn,rst tcp option maxseg size set ${_mss}
	}
}
EOF
		then
			log_msg DEBUG "Applied nftables output TCP MSS clamp (${_mss})"
			return 0
		fi
	fi
	if command -v iptables >/dev/null 2>&1; then
		iptables -t mangle -N WRTGATE_MSS 2>/dev/null || iptables -t mangle -F WRTGATE_MSS 2>/dev/null || true
		iptables -t mangle -A WRTGATE_MSS ! -o lo -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --set-mss "$_mss" 2>/dev/null || true
		iptables -t mangle -C OUTPUT -j WRTGATE_MSS 2>/dev/null || iptables -t mangle -I OUTPUT 1 -j WRTGATE_MSS 2>/dev/null || true
		log_msg DEBUG "Applied iptables TCP MSS clamp (${_mss})"
	fi
	return 0
}

# --- SSH config generation ---

gen_ssh_config() {
	_eff_socks="${1:-$CFG_use_socks}"
	[ -d "$WRTGATE_RUN_DIR" ] || { mkdir -p "$WRTGATE_RUN_DIR" && chmod 700 "$WRTGATE_RUN_DIR"; }
	if [ "$CFG_host_key_check" = "tofu" ]; then
		_strict="accept-new"
		_kh_file="$WRTGATE_KNOWN_HOSTS"
	else
		_strict="no"
		_kh_file="/dev/null"
	fi
	if [ "${CFG_tcp_keepalive:-0}" = "1" ]; then
		_tcp_ka="yes"
	else
		_tcp_ka="no"
	fi

	_tmp="${WRTGATE_SSH_CONFIG}.tmp.$$"
	{
		printf 'Host wrtgate-target\n'
		printf '    HostName %s\n' "$CFG_vps_host"
		printf '    Port %s\n' "$CFG_vps_port"
		printf '    User %s\n' "$CFG_vps_user"
		printf '    LogLevel INFO\n'
		printf '    PreferredAuthentications password,keyboard-interactive\n'
		printf '    PubkeyAuthentication no\n'
		printf '    NumberOfPasswordPrompts 1\n'
		printf '    StrictHostKeyChecking %s\n' "$_strict"
		printf '    UserKnownHostsFile %s\n' "$_kh_file"
		printf '    ServerAliveInterval %s\n' "$CFG_keepalive_interval"
		printf '    ServerAliveCountMax %s\n' "$CFG_keepalive_count"
		printf '    ConnectTimeout %s\n' "$CFG_connect_timeout"
		printf '    TCPKeepAlive %s\n' "$_tcp_ka"
		printf '    Compression no\n'
		if [ "${CFG_ipqos_none:-1}" = "1" ]; then
			# Some mobile/carrier networks mishandle the DSCP mark ssh sets by default
			printf '    IPQoS none\n'
		fi
		printf '    ExitOnForwardFailure yes\n'
		printf '    ClearAllForwardings no\n'
		printf '    ForwardAgent no\n'
		printf '    ForwardX11 no\n'
		printf '    ControlMaster no\n'
		printf '    PermitLocalCommand yes\n'
		printf '    LocalCommand touch %s\n' "$WRTGATE_CONNECTED_MARKER"
		if [ "$_eff_socks" = "1" ]; then
			printf '    ProxyCommand socat - SOCKS5:%s:%%h:%%p,socksport=%s\n' "$CFG_socks_host" "$CFG_socks_port"
		elif [ -n "${CFG_bind_interface:-}" ]; then
			printf '    BindInterface %s\n' "$CFG_bind_interface"
		fi
		printf '    RemoteForward %s:%s 127.0.0.1:%s\n' "$CFG_remote_bind" "$CFG_remote_luci_port" "$CFG_local_luci_port"
		printf '    RemoteForward %s:%s 127.0.0.1:%s\n' "$CFG_remote_bind" "$CFG_remote_ssh_port" "$CFG_local_ssh_port"
	} > "$_tmp" && chmod 600 "$_tmp" && mv -f "$_tmp" "$WRTGATE_SSH_CONFIG"
}

kill_orphans() {
	_marker="-F $WRTGATE_SSH_CONFIG"
	_ws_marker="--connected-marker $WRTGATE_CONNECTED_MARKER"
	# Match processes containing the unique ssh_config or connected-marker path (BusyBox ps /proc scan)
	for _p in /proc/[0-9]*; do
		[ -r "$_p/cmdline" ] || continue
		_pid="${_p##*/}"
		[ "$_pid" = "$$" ] && continue
		_cmd="$(tr '\0' ' ' < "$_p/cmdline" 2>/dev/null)"
		case "$_cmd" in
			*"$_marker"*|*"$_ws_marker"*)
				kill "$_pid" 2>/dev/null || true
				;;
		esac
	done
}

apply_profile() {
	_prof="$1"
	case "$_prof" in
		mobile)
			uci set "${WRTGATE_UCI_PKG}.main.profile=mobile"
			uci set "${WRTGATE_UCI_PKG}.main.keepalive_interval=15"
			uci set "${WRTGATE_UCI_PKG}.main.keepalive_count=5"
			uci set "${WRTGATE_UCI_PKG}.main.connect_timeout=30"
			uci set "${WRTGATE_UCI_PKG}.main.backoff_min=5"
			uci set "${WRTGATE_UCI_PKG}.main.backoff_max=60"
			uci set "${WRTGATE_UCI_PKG}.main.stable_after=60"
			uci set "${WRTGATE_UCI_PKG}.main.ipqos_none=1"
			uci set "${WRTGATE_UCI_PKG}.main.tcp_keepalive=0"
			uci set "${WRTGATE_UCI_PKG}.main.tcp_mss=1200"
			uci set "${WRTGATE_UCI_PKG}.main.socks_fallback=0"
			;;
		standard)
			uci set "${WRTGATE_UCI_PKG}.main.profile=standard"
			uci set "${WRTGATE_UCI_PKG}.main.keepalive_interval=15"
			uci set "${WRTGATE_UCI_PKG}.main.keepalive_count=2"
			uci set "${WRTGATE_UCI_PKG}.main.connect_timeout=20"
			uci set "${WRTGATE_UCI_PKG}.main.backoff_min=15"
			uci set "${WRTGATE_UCI_PKG}.main.backoff_max=300"
			uci set "${WRTGATE_UCI_PKG}.main.stable_after=60"
			uci set "${WRTGATE_UCI_PKG}.main.ipqos_none=0"
			uci set "${WRTGATE_UCI_PKG}.main.tcp_keepalive=1"
			uci set "${WRTGATE_UCI_PKG}.main.tcp_mss=0"
			uci set "${WRTGATE_UCI_PKG}.main.socks_fallback=0"
			;;
		*)
			_WRTGATE_LAST_ERR="unknown profile: $_prof (expected mobile or standard)"
			return 1
			;;
	esac
	uci commit "$WRTGATE_UCI_PKG"
}

# --- i18n for CLI ---

effective_lang() {
	_l="${CFG_lang:-auto}"
	if [ "$_l" = "auto" ]; then
		case "${LANG:-}" in
			ru*|RU*) _l="ru" ;;
			*)       _l="en" ;;
		esac
	fi
	[ "$_l" = "ru" ] && printf 'ru' || printf 'en'
}

t() {
	_key="$1"
	_lang="$(effective_lang)"
	if [ "$_lang" = "ru" ]; then
		case "$_key" in
			state.stopped)           printf 'Остановлен' ;;
			state.unconfigured)      printf 'Не настроен' ;;
			state.proxy_unavailable) printf 'Ожидание локального SOCKS5-прокси' ;;
			state.connecting)        printf 'Подключение...' ;;
			state.connected)         printf 'Подключён' ;;
			state.waiting)           printf 'Ожидание повтора' ;;
			state.auth_failed)       printf 'Ошибка аутентификации (повторы остановлены)' ;;
			state.hostkey_changed)   printf 'Ключ хоста изменился (требуется сброс)' ;;
			err.E_AUTH)              printf 'Неверный логин или пароль' ;;
			err.E_HOSTKEY)           printf 'Ключ хоста не совпадает' ;;
			err.E_NOPROXY)           printf 'Локальный SOCKS5-прокси недоступен' ;;
			err.E_NETWORK)           printf 'Сетевая ошибка' ;;
			err.E_FORWARD)           printf 'Удалённый порт занят на VPS' ;;
			err.E_CONFIG)            printf 'Некорректная конфигурация' ;;
			err.E_UNKNOWN)           printf 'Неизвестная ошибка' ;;
			cli.status_title)        printf 'Состояние WrtGate' ;;
			cli.state)               printf 'Состояние' ;;
			cli.error)               printf 'Ошибка' ;;
			cli.uptime)              printf 'Время работы' ;;
			cli.attempt)             printf 'Попытка' ;;
			cli.next_retry)          printf 'Следующая попытка через' ;;
			cli.sessions)            printf 'Успешных сессий' ;;
			cli.endpoints)           printf 'Адреса доступа' ;;
			cli.password_prompt)     printf 'Введите пароль VPS: ' ;;
			cli.password_confirm)    printf 'Повторите пароль: ' ;;
			cli.password_mismatch)   printf 'Пароли не совпадают' ;;
			cli.password_empty)      printf 'Пароль не может быть пустым' ;;
			cli.password_saved)      printf 'Пароль сохранён' ;;
			cli.saved)               printf 'Настройки сохранены' ;;
			cli.profile_applied)     printf 'Профиль применён' ;;
			cli.hostkey_reset)       printf 'Ключи хоста сброшены' ;;
			cli.started)             printf 'Сервис запущен' ;;
			cli.stopped)             printf 'Сервис остановлен' ;;
			cli.restarted)           printf 'Сервис перезапущен' ;;
			cli.log_cleared)         printf 'Лог очищен' ;;
			cli.set)                 printf 'set' ;;
			cli.unset)               printf 'не задан' ;;
			*)                       printf '%s' "$_key" ;;
		esac
	else
		case "$_key" in
			state.stopped)           printf 'Stopped' ;;
			state.unconfigured)      printf 'Not configured' ;;
			state.proxy_unavailable) printf 'Waiting for local SOCKS5 proxy' ;;
			state.connecting)        printf 'Connecting...' ;;
			state.connected)         printf 'Connected' ;;
			state.waiting)           printf 'Waiting to retry' ;;
			state.auth_failed)       printf 'Authentication failed (retries stopped)' ;;
			state.hostkey_changed)   printf 'Host key changed (reset required)' ;;
			err.E_AUTH)              printf 'Invalid username or password' ;;
			err.E_HOSTKEY)           printf 'Host key verification failed' ;;
			err.E_NOPROXY)           printf 'Local SOCKS5 proxy unavailable' ;;
			err.E_NETWORK)           printf 'Network error' ;;
			err.E_FORWARD)           printf 'Remote port forwarding failed (port busy on VPS)' ;;
			err.E_CONFIG)            printf 'Invalid configuration' ;;
			err.E_UNKNOWN)           printf 'Unknown error' ;;
			cli.status_title)        printf 'WrtGate Status' ;;
			cli.state)               printf 'State' ;;
			cli.error)               printf 'Error' ;;
			cli.uptime)              printf 'Uptime' ;;
			cli.attempt)             printf 'Attempt' ;;
			cli.next_retry)          printf 'Next retry in' ;;
			cli.sessions)            printf 'Successful sessions' ;;
			cli.endpoints)           printf 'Access endpoints' ;;
			cli.password_prompt)     printf 'Enter VPS password: ' ;;
			cli.password_confirm)    printf 'Confirm password: ' ;;
			cli.password_mismatch)   printf 'Passwords do not match' ;;
			cli.password_empty)      printf 'Password cannot be empty' ;;
			cli.password_saved)      printf 'Password saved' ;;
			cli.saved)               printf 'Settings saved' ;;
			cli.profile_applied)     printf 'Profile applied' ;;
			cli.hostkey_reset)       printf 'Host keys cleared' ;;
			cli.started)             printf 'Service started' ;;
			cli.stopped)             printf 'Service stopped' ;;
			cli.restarted)           printf 'Service restarted' ;;
			cli.log_cleared)         printf 'Log cleared' ;;
			cli.set)                 printf 'set' ;;
			cli.unset)               printf 'not set' ;;
			*)                       printf '%s' "$_key" ;;
		esac
	fi
}
