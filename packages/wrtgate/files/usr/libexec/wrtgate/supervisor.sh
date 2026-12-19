#!/bin/sh
# WrtGate tunnel supervisor (runs under procd)

umask 077

COMMON_SH="${WRTGATE_COMMON_SH:-/usr/libexec/wrtgate/common.sh}"
# shellcheck source=/dev/null
. "$COMMON_SH"

WRTGATE_STABLE_WAIT="${WRTGATE_STABLE_WAIT:-5}"
WRTGATE_PROXY_POLL="${WRTGATE_PROXY_POLL:-10}"

RELOAD=0
RETRY_NOW=0
STOP_REQ=0
_SLEEP_PID=""
_SSH_PID=""
_LAST_START_TS=0
_LAST_USR1_TS=0

_attempt=0
_sessions=0
_last_ok=0
_cur_state=""
_eff_socks=""
_route_fails=0
_last_cfg_socks=""
_eff_transport=""
_last_cfg_transport=""
_transport_fails=0

_kill_sleep() {
	if [ -n "$_SLEEP_PID" ]; then
		kill "$_SLEEP_PID" 2>/dev/null || true
		_SLEEP_PID=""
	fi
}

_on_term() {
	STOP_REQ=1
	_kill_sleep
	if [ -n "$_SSH_PID" ]; then
		kill "$_SSH_PID" 2>/dev/null || true
	fi
	kill_orphans
	cleanup_tcp_mss
	rm -f "$WRTGATE_CONNECTED_MARKER" "$WRTGATE_SSH_ERR"
	write_status "stopped" "" "$(uptime_s)" "0" "0" "$_sessions" "$_last_ok" ""
	log_msg INFO "Supervisor stopped"
	exit 0
}

_on_hup() {
	RELOAD=1
	_kill_sleep
}

_on_usr1() {
	# Hotplug ifup must never tear down a live or actively connecting tunnel
	if [ "$_cur_state" = "connected" ] || { [ -n "$_SSH_PID" ] && kill -0 "$_SSH_PID" 2>/dev/null; }; then
		return 0
	fi
	_now="$(uptime_s)"
	_min="${CFG_backoff_min:-5}"
	if [ $((_now - _LAST_USR1_TS)) -ge "$_min" ]; then
		_LAST_USR1_TS="$_now"
		RETRY_NOW=1
		_kill_sleep
	fi
}

trap '_on_term' TERM INT
trap '_on_hup' HUP
trap '_on_usr1' USR1

isleep() {
	_sec="$1"
	[ "$_sec" -gt 0 ] || return 0
	sleep "$_sec" >/dev/null 2>&1 &
	_SLEEP_PID=$!
	wait "$_SLEEP_PID" 2>/dev/null || true
	_SLEEP_PID=""
}

isleep_forever() {
	while [ "$STOP_REQ" -eq 0 ] && [ "$RELOAD" -eq 0 ] && [ "$RETRY_NOW" -eq 0 ]; do
		isleep 86400
	done
}

_set_state() {
	_new_st="$1"
	_err="$2"
	_att="$3"
	_rat="$4"
	_pid="$5"
	_since="$(uptime_s)"
	_cur_state="$_new_st"
	write_status "$_new_st" "$_err" "$_since" "$_att" "$_rat" "$_sessions" "$_last_ok" "$_pid"
}

_enforce_min_interval() {
	if [ "$_LAST_START_TS" -gt 0 ]; then
		_now="$(uptime_s)"
		_elapsed=$((_now - _LAST_START_TS))
		_min="${CFG_backoff_min:-5}"
		if [ "$_elapsed" -lt "$_min" ]; then
			_wait_s=$((_min - _elapsed))
			log_msg DEBUG "Rate-limiting next attempt by ${_wait_s}s"
			isleep "$_wait_s"
		fi
	fi
}

_calc_backoff() {
	_att="$1"
	_bmin="${CFG_backoff_min:-5}"
	_bmax="${CFG_backoff_max:-60}"
	_delay="$_bmin"
	_i=1
	while [ "$_i" -lt "$_att" ]; do
		_delay=$((_delay * 2))
		if [ "$_delay" -ge "$_bmax" ]; then
			_delay="$_bmax"
			break
		fi
		_i=$((_i + 1))
	done
	# Add 0..10% jitter using /proc/uptime fractional digits or PID
	_jmax=$((_delay / 10))
	if [ "$_jmax" -gt 0 ]; then
		_seed="$(awk '{print $1}' "$WRTGATE_PROC_UPTIME" 2>/dev/null | tr -d '.')"
		[ -n "$_seed" ] || _seed="$$"
		_seed="${_seed##*[![:digit:]]}"
		[ -n "$_seed" ] || _seed=1
		_jit=$((_seed % (_jmax + 1)))
		_delay=$((_delay + _jit))
	fi
	printf '%s' "$_delay"
}

mkdir -p "$WRTGATE_DIR" "$WRTGATE_RUN_DIR" && chmod 700 "$WRTGATE_DIR" "$WRTGATE_RUN_DIR"
log_msg INFO "Supervisor started (version $WRTGATE_VERSION)"

while [ "$STOP_REQ" -eq 0 ]; do
	RELOAD=0
	RETRY_NOW=0
	load_config

	if ! validate_config; then
		log_msg ERROR "Configuration error: $_WRTGATE_LAST_ERR"
		_set_state "unconfigured" "E_CONFIG" "0" "0" ""
		isleep_forever
		continue
	fi

	if [ "$CFG_enabled" != "1" ]; then
		if [ "$_cur_state" != "stopped" ]; then
			log_msg INFO "Service disabled (enabled=0)"
		fi
		cleanup_tcp_mss
		_attempt=0
		_route_fails=0
		_eff_socks=""
		_eff_transport=""
		_transport_fails=0
		_set_state "stopped" "" "0" "0" ""
		isleep_forever
		continue
	fi

	_is_cfg_ok=0
	if [ "$CFG_transport" = "wss" ]; then
		[ -n "$CFG_ws_url" ] && [ -s "$WRTGATE_SECRET_FILE" ] && _is_cfg_ok=1
	else
		[ -n "$CFG_vps_host" ] && [ -s "$WRTGATE_SECRET_FILE" ] && _is_cfg_ok=1
	fi
	if [ "$_is_cfg_ok" -ne 1 ]; then
		if [ "$_cur_state" != "unconfigured" ]; then
			if [ "$CFG_transport" = "wss" ]; then
				log_msg WARN "Missing ws_url or password secret"
			else
				log_msg WARN "Missing vps_host or password secret"
			fi
		fi
		_set_state "unconfigured" "" "0" "0" ""
		isleep_forever
		continue
	fi

	if [ -z "$_eff_transport" ] || [ "$_last_cfg_transport" != "$CFG_transport" ] || [ "$CFG_ws_fallback_ssh" != "1" ]; then
		_eff_transport="$CFG_transport"
		_last_cfg_transport="$CFG_transport"
		_transport_fails=0
	fi

	if [ -z "$_eff_socks" ] || [ "$_last_cfg_socks" != "$CFG_use_socks" ] || [ "$CFG_socks_fallback" != "1" ]; then
		_eff_socks="$CFG_use_socks"
		_last_cfg_socks="$CFG_use_socks"
		_route_fails=0
	fi

	if [ "$_eff_socks" = "1" ]; then
		if ! listening "$CFG_socks_host" "$CFG_socks_port"; then
			if [ "$CFG_socks_fallback" = "1" ] && has_default_route; then
				log_msg WARN "Local SOCKS5 proxy ${CFG_socks_host}:${CFG_socks_port} unavailable; falling back to direct connection"
				_eff_socks="0"
				_route_fails=0
			else
				if [ "$_cur_state" != "proxy_unavailable" ]; then
					log_msg WARN "Local SOCKS5 proxy ${CFG_socks_host}:${CFG_socks_port} unavailable"
					_set_state "proxy_unavailable" "E_NOPROXY" "$_attempt" "0" ""
				fi
				isleep "$WRTGATE_PROXY_POLL"
				continue
			fi
		fi
	fi

	if [ "$_eff_socks" != "1" ]; then
		if ! has_default_route; then
			if [ "$_cur_state" != "waiting" ]; then
				log_msg WARN "No default route available"
				_set_state "waiting" "E_NETWORK" "$_attempt" "$(($(uptime_s) + WRTGATE_PROXY_POLL))" ""
			fi
			isleep "$WRTGATE_PROXY_POLL"
			continue
		fi
	fi

	_enforce_min_interval
	[ "$STOP_REQ" -eq 0 ] || break
	if [ "$RELOAD" -eq 1 ]; then
		_attempt=0
		_eff_socks=""
		_route_fails=0
		_eff_transport=""
		_transport_fails=0
		continue
	fi

	if [ "$_eff_transport" = "wss" ] && [ ! -x "$WRTGATE_TUNNEL_BIN" ]; then
		if [ "$CFG_ws_fallback_ssh" = "1" ] && [ -n "$CFG_vps_host" ]; then
			log_msg WARN "wrtgate-tunnel not found at ${WRTGATE_TUNNEL_BIN}; switching config to SSH transport"
			uci set "${WRTGATE_UCI_PKG}.main.transport=ssh"
			uci commit "$WRTGATE_UCI_PKG"
			CFG_transport="ssh"
			_eff_transport="ssh"
			_last_cfg_transport="ssh"
			_eff_socks="$CFG_use_socks"
			_route_fails=0
			_transport_fails=0
		else
			log_msg ERROR "wrtgate-tunnel binary not found at ${WRTGATE_TUNNEL_BIN}"
			_attempt=$((_attempt + 1))
			_delay="$(_calc_backoff "$_attempt")"
			_set_state "waiting" "E_CONFIG" "$_attempt" "$(($(uptime_s) + _delay))" ""
			isleep "$_delay"
			continue
		fi
	fi

	apply_tcp_mss
	rm -f "$WRTGATE_CONNECTED_MARKER" "$WRTGATE_SSH_ERR"
	_t0="$(uptime_s)"
	_LAST_START_TS="$_t0"
	_set_state "connecting" "" "$_attempt" "0" ""
	_via="direct"
	[ "$_eff_socks" = "1" ] && _via="socks5"

	if [ "$_eff_transport" = "wss" ]; then
		log_msg INFO "Connecting to ${CFG_ws_url} via wss/${_via} (attempt $((_attempt + 1)))"
		set -- "$WRTGATE_TUNNEL_BIN" client \
			--url "$CFG_ws_url" \
			--secret-file "$WRTGATE_SECRET_FILE" \
			--connect-timeout "$CFG_connect_timeout" \
			--keepalive-interval "$CFG_keepalive_interval" \
			--keepalive-count "$CFG_keepalive_count" \
			--connected-marker "$WRTGATE_CONNECTED_MARKER" \
			--forward "${CFG_remote_bind}:${CFG_remote_luci_port}:127.0.0.1:${CFG_local_luci_port}" \
			--forward "${CFG_remote_bind}:${CFG_remote_ssh_port}:127.0.0.1:${CFG_local_ssh_port}"
		[ -n "${CFG_ws_sni:-}" ] && set -- "$@" --sni "$CFG_ws_sni"
		[ "${CFG_ws_insecure:-0}" = "1" ] && set -- "$@" --insecure
		[ "$_eff_socks" = "1" ] && set -- "$@" --socks5 "${CFG_socks_host}:${CFG_socks_port}"
		"$@" 2>"$WRTGATE_SSH_ERR" &
		_SSH_PID=$!
	else
		gen_ssh_config "$_eff_socks"
		log_msg INFO "Connecting to ${CFG_vps_user}@${CFG_vps_host}:${CFG_vps_port} via ${_via} (attempt $((_attempt + 1)))"
		_ssh_bin="ssh"
		[ -x /usr/libexec/ssh-openssh ] && _ssh_bin="/usr/libexec/ssh-openssh"
		sshpass -f "$WRTGATE_SECRET_FILE" "$_ssh_bin" -F "$WRTGATE_SSH_CONFIG" -N -T wrtgate-target 2>"$WRTGATE_SSH_ERR" &
		_SSH_PID=$!
	fi
	write_status "connecting" "" "$_t0" "$_attempt" "0" "$_sessions" "$_last_ok" "$_SSH_PID"

	# Connection confirmation phase
	_max_wait=$((CFG_connect_timeout + WRTGATE_STABLE_WAIT))
	_elapsed=0
	_marker_ok_for=0
	_connected=0
	while [ "$_elapsed" -lt "$_max_wait" ]; do
		if [ "$STOP_REQ" -eq 1 ] || [ "$RELOAD" -eq 1 ]; then
			break
		fi
		if ! kill -0 "$_SSH_PID" 2>/dev/null; then
			break
		fi
		if [ -f "$WRTGATE_CONNECTED_MARKER" ]; then
			_marker_ok_for=$((_marker_ok_for + 1))
			if [ "$_marker_ok_for" -ge "$WRTGATE_STABLE_WAIT" ]; then
				_connected=1
				break
			fi
		fi
		sleep 1
		_elapsed=$((_elapsed + 1))
	done

	if [ "$STOP_REQ" -eq 1 ]; then
		kill "$_SSH_PID" 2>/dev/null || true
		wait "$_SSH_PID" 2>/dev/null || true
		break
	fi

	if [ "$RELOAD" -eq 1 ]; then
		kill "$_SSH_PID" 2>/dev/null || true
		wait "$_SSH_PID" 2>/dev/null || true
		kill_orphans
		_attempt=0
		_eff_socks=""
		_route_fails=0
		_eff_transport=""
		_transport_fails=0
		continue
	fi

	if [ "$_connected" -eq 1 ] && kill -0 "$_SSH_PID" 2>/dev/null; then
		_attempt=0
		_sessions=$((_sessions + 1))
		_last_ok="$(date '+%s' 2>/dev/null || printf '0')"
		_set_state "connected" "" "0" "0" "$_SSH_PID"
		log_msg INFO "Connected (session #${_sessions})"
		# A trapped signal (USR1 from hotplug ifup) interrupts wait while ssh
		# is still running: keep waiting unless we were asked to stop/reload.
		while :; do
			wait "$_SSH_PID" 2>/dev/null
			_rc=$?
			if [ "$STOP_REQ" -eq 1 ] || [ "$RELOAD" -eq 1 ]; then break; fi
			kill -0 "$_SSH_PID" 2>/dev/null || break
			RETRY_NOW=0
		done
	else
		if kill -0 "$_SSH_PID" 2>/dev/null; then
			# Timed out during connecting
			kill "$_SSH_PID" 2>/dev/null || true
		fi
		wait "$_SSH_PID" 2>/dev/null
		_rc=$?
	fi

	_SSH_PID=""
	_dur=$(($(uptime_s) - _t0))

	if [ "$STOP_REQ" -eq 1 ]; then
		break
	fi
	if [ "$RELOAD" -eq 1 ]; then
		kill_orphans
		rm -f "$WRTGATE_CONNECTED_MARKER"
		_attempt=0
		_eff_socks=""
		_route_fails=0
		_eff_transport=""
		_transport_fails=0
		continue
	fi

	_code="$(classify_error "$_rc" "$WRTGATE_SSH_ERR")"
	_first_err=""
	if [ -r "$WRTGATE_SSH_ERR" ]; then
		_first_err="$(grep -vE '^[[:space:]]*$|^Warning: Permanently added' "$WRTGATE_SSH_ERR" 2>/dev/null | head -n 1 | tr -d '\r')"
	fi
	if [ -n "$_first_err" ]; then
		log_msg ERROR "Disconnected (rc=$_rc, code=$_code, dur=${_dur}s): $_first_err"
	else
		log_msg ERROR "Disconnected (rc=$_rc, code=$_code, dur=${_dur}s)"
	fi

	kill_orphans
	rm -f "$WRTGATE_CONNECTED_MARKER"

	case "$_code" in
		E_AUTH)
			if [ "$CFG_transport" = "wss" ] && [ "$_eff_transport" = "wss" ] && [ "$CFG_ws_fallback_ssh" = "1" ] && [ -n "$CFG_vps_host" ]; then
				_transport_fails=$((_transport_fails + 1))
				if [ "$_transport_fails" -ge 3 ]; then
					log_msg WARN "WSS auth/path failed ${_transport_fails} times; switching config to SSH transport"
					uci set "${WRTGATE_UCI_PKG}.main.transport=ssh"
					uci commit "$WRTGATE_UCI_PKG"
					CFG_transport="ssh"
					_eff_transport="ssh"
					_last_cfg_transport="ssh"
					_eff_socks="$CFG_use_socks"
					_route_fails=0
					_transport_fails=0
					_attempt=0
				else
					_attempt=$((_attempt + 1))
				fi
				_delay="$(_calc_backoff "$_attempt")"
				_retry_at=$(($(uptime_s) + _delay))
				_set_state "waiting" "E_AUTH" "$_attempt" "$_retry_at" ""
				log_msg INFO "Retrying in ${_delay}s (attempt #${_attempt})"
				isleep "$_delay"
				if [ "$RELOAD" -eq 1 ] || [ "$RETRY_NOW" -eq 1 ]; then
					_attempt=0
					if [ "$RELOAD" -eq 1 ]; then
						_eff_socks=""
						_route_fails=0
						_eff_transport=""
						_transport_fails=0
					fi
				fi
			else
				_set_state "auth_failed" "E_AUTH" "$_attempt" "0" ""
				log_msg ERROR "Authentication failed; stopping retries until configuration changes"
				isleep_forever
				_attempt=0
			fi
			;;
		E_HOSTKEY)
			_set_state "hostkey_changed" "E_HOSTKEY" "$_attempt" "0" ""
			log_msg ERROR "Host key changed; stopping retries until host key reset"
			isleep_forever
			_attempt=0
			;;
		*)
			_switched_to_ssh=0
			if [ "$CFG_transport" = "wss" ] && [ "$_eff_transport" = "wss" ] && [ "$CFG_ws_fallback_ssh" = "1" ] && [ -n "$CFG_vps_host" ]; then
				if [ "$_dur" -ge "$CFG_stable_after" ]; then
					_transport_fails=0
				else
					_transport_fails=$((_transport_fails + 1))
					if [ "$_transport_fails" -ge 3 ]; then
						log_msg WARN "WSS failed ${_transport_fails} times; switching config to SSH transport"
						uci set "${WRTGATE_UCI_PKG}.main.transport=ssh"
						uci commit "$WRTGATE_UCI_PKG"
						CFG_transport="ssh"
						_eff_transport="ssh"
						_last_cfg_transport="ssh"
						_eff_socks="$CFG_use_socks"
						_route_fails=0
						_transport_fails=0
						_attempt=0
						_switched_to_ssh=1
					fi
				fi
			fi
			if [ "$_switched_to_ssh" -eq 1 ]; then
				_delay="${CFG_backoff_min:-5}"
			elif [ "$_dur" -ge "$CFG_stable_after" ]; then
				_attempt=0
				_route_fails=0
				_attempt=$((_attempt + 1))
				_delay="$(_calc_backoff "$_attempt")"
			else
				if [ "$_code" != "E_FORWARD" ]; then
					_route_fails=$((_route_fails + 1))
					if [ "$CFG_socks_fallback" = "1" ] && [ "$_route_fails" -ge 3 ]; then
						if [ "$_eff_socks" = "1" ] && has_default_route; then
							log_msg WARN "SOCKS5 failed ${_route_fails} times; switching to direct connection"
							_eff_socks="0"
							_route_fails=0
						elif [ "$_eff_socks" = "0" ] && listening "$CFG_socks_host" "$CFG_socks_port"; then
							log_msg WARN "Direct connection failed ${_route_fails} times; switching to SOCKS5 proxy"
							_eff_socks="1"
							_route_fails=0
						fi
					fi
				fi
				_attempt=$((_attempt + 1))
				_delay="$(_calc_backoff "$_attempt")"
			fi
			# Right after a link drop the VPS may still hold the forwarded port
			# for the dead session. Auth already succeeded, so retry quickly.
			if [ "$_code" = "E_FORWARD" ] && [ "$_attempt" -le 12 ] && [ "$_delay" -gt 15 ]; then
				_delay=15
			fi
			_retry_at=$(($(uptime_s) + _delay))
			_set_state "waiting" "$_code" "$_attempt" "$_retry_at" ""
			log_msg INFO "Retrying in ${_delay}s (attempt #${_attempt})"
			isleep "$_delay"
			if [ "$RELOAD" -eq 1 ] || [ "$RETRY_NOW" -eq 1 ]; then
				_attempt=0
				if [ "$RELOAD" -eq 1 ]; then
					_eff_socks=""
					_route_fails=0
					_eff_transport=""
					_transport_fails=0
				fi
			fi
			;;
	esac
done
