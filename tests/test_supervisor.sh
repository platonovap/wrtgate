#!/bin/sh
# Mocked supervisor & CLI tests (runs on BusyBox ash / POSIX sh)
set -u

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
REPO_DIR="$(CDPATH='' cd -- "$SCRIPT_DIR/.." && pwd)"

SUPERVISOR_SH="$REPO_DIR/packages/wrtgate/files/usr/libexec/wrtgate/supervisor.sh"
CLI_SH="$REPO_DIR/packages/wrtgate/files/usr/bin/wrtgate"
COMMON_SH="$REPO_DIR/packages/wrtgate/files/usr/libexec/wrtgate/common.sh"

TMP_TEST_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_TEST_DIR"' EXIT INT TERM

export WRTGATE_COMMON_SH="$COMMON_SH"
export WRTGATE_DIR="$TMP_TEST_DIR/etc_wrtgate"
export WRTGATE_SECRET_FILE="$WRTGATE_DIR/secret"
export WRTGATE_KNOWN_HOSTS="$WRTGATE_DIR/known_hosts"
export WRTGATE_RUN_DIR="$TMP_TEST_DIR/run_wrtgate"
export WRTGATE_STATUS_FILE="$WRTGATE_RUN_DIR/status"
export WRTGATE_SSH_CONFIG="$WRTGATE_RUN_DIR/ssh_config"
export WRTGATE_SSH_ERR="$WRTGATE_RUN_DIR/ssh.err"
export WRTGATE_CONNECTED_MARKER="$WRTGATE_RUN_DIR/connected"
export WRTGATE_LOG_FILE="$TMP_TEST_DIR/wrtgate.log"
export WRTGATE_PROC_NET_TCP="$TMP_TEST_DIR/proc_net_tcp"
export WRTGATE_PROC_NET_TCP6="$TMP_TEST_DIR/proc_net_tcp6"
export WRTGATE_STABLE_WAIT=1
export WRTGATE_PROXY_POLL=1

mkdir -p "$WRTGATE_DIR" "$WRTGATE_RUN_DIR"
: > "$WRTGATE_PROC_NET_TCP6"

# Mock state dir for uci & sshpass
MOCK_STATE="$TMP_TEST_DIR/mock_state"
MOCK_BIN="$TMP_TEST_DIR/bin"
mkdir -p "$MOCK_STATE" "$MOCK_BIN"

cat << EOF > "$MOCK_BIN/uci"
#!/bin/sh
STATE_DIR="$MOCK_STATE"
case "\$1" in
	-q)
		[ "\$2" = "get" ] || exit 0
		key="\${3##*.}"
		[ -f "\$STATE_DIR/uci_\$key" ] && cat "\$STATE_DIR/uci_\$key"
		;;
	set)
		kv="\${2#wrtgate.main.}"
		k="\${kv%%=*}"
		v="\${kv#*=}"
		printf '%s' "\$v" > "\$STATE_DIR/uci_\$k"
		;;
	commit) : ;;
esac
EOF

cat << EOF > "$MOCK_BIN/sshpass"
#!/bin/sh
# Usage: sshpass -f <secret> ssh -F <cfg> -N -T wrtgate-target
STATE_DIR="$MOCK_STATE"
COUNT_FILE="\$STATE_DIR/ssh_calls"
c=0
[ -f "\$COUNT_FILE" ] && c=\$(cat "\$COUNT_FILE")
c=\$((c + 1))
printf '%s' "\$c" > "\$COUNT_FILE"

MODE="ok"
[ -f "\$STATE_DIR/ssh_mode" ] && MODE=\$(cat "\$STATE_DIR/ssh_mode")
case "\$MODE" in
	auth_fail)
		printf 'Permission denied, please try again.\n' >&2
		exit 5
		;;
	ok)
		touch "$WRTGATE_CONNECTED_MARKER"
		sleep 30 </dev/null >/dev/null 2>&1
		exit 0
		;;
esac
EOF

chmod +x "$MOCK_BIN/uci" "$MOCK_BIN/sshpass"
export PATH="$MOCK_BIN:$PATH"

PASS=0
FAIL=0

assert_eq() {
	_name="$1"
	_exp="$2"
	_act="$3"
	if [ "$_exp" = "$_act" ]; then
		PASS=$((PASS + 1))
	else
		FAIL=$((FAIL + 1))
		printf 'FAIL: %s (expected "%s", got "%s")\n' "$_name" "$_exp" "$_act"
	fi
}

set_uci() {
	printf '%s' "$2" > "$MOCK_STATE/uci_$1"
}

get_state() {
	grep '^state=' "$WRTGATE_STATUS_FILE" 2>/dev/null | cut -d= -f2
}

wait_for_state() {
	_target="$1"
	_tries=0
	while [ "$_tries" -lt 20 ]; do
		if [ "$(get_state)" = "$_target" ]; then
			return 0
		fi
		sleep 1
		_tries=$((_tries + 1))
	done
	return 1
}

# Setup default mock UCI
set_uci enabled 1
set_uci vps_host "203.0.113.10"
set_uci vps_port 22
set_uci vps_user root
set_uci use_socks 1
set_uci socks_host 127.0.0.1
set_uci socks_port 1085
set_uci backoff_min 5
set_uci backoff_max 30
printf 'secret123\n' > "$WRTGATE_SECRET_FILE"

# Scenario A: SOCKS proxy unavailable -> proxy_unavailable, 0 ssh calls
: > "$WRTGATE_PROC_NET_TCP"
printf '0' > "$MOCK_STATE/ssh_calls"
printf 'auth_fail' > "$MOCK_STATE/ssh_mode"

sh "$SUPERVISOR_SH" &
SUP_PID=$!

if wait_for_state "proxy_unavailable"; then
	PASS=$((PASS + 1))
else
	FAIL=$((FAIL + 1))
	printf 'FAIL: expected proxy_unavailable, got "%s"\n' "$(get_state)"
fi
sleep 1
assert_eq "0 ssh calls when proxy unavailable" "0" "$(cat "$MOCK_STATE/ssh_calls")"

# Scenario B: SOCKS becomes available + bad password -> auth_failed, exactly 1 ssh call
cat << 'EOF' > "$WRTGATE_PROC_NET_TCP"
  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode
   0: 0100007F:043D 00000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 12345
EOF

if wait_for_state "auth_failed"; then
	PASS=$((PASS + 1))
else
	FAIL=$((FAIL + 1))
	printf 'FAIL: expected auth_failed, got "%s"\n' "$(get_state)"
fi
sleep 2
assert_eq "exactly 1 ssh call on E_AUTH" "1" "$(cat "$MOCK_STATE/ssh_calls")"

# Scenario C: Fix password (mode=ok) + SIGHUP -> connected
printf 'ok' > "$MOCK_STATE/ssh_mode"
kill -HUP "$SUP_PID"
if wait_for_state "connected"; then
	PASS=$((PASS + 1))
else
	FAIL=$((FAIL + 1))
	printf 'FAIL: expected connected after HUP, got "%s"\n' "$(get_state)"
fi

# Scenario C2: SIGUSR1 (interface up) must not tear down a live session
CALLS_BEFORE="$(cat "$MOCK_STATE/ssh_calls")"
sleep 6
kill -USR1 "$SUP_PID"
sleep 2
assert_eq "still connected after USR1" "connected" "$(get_state)"
assert_eq "no reconnect after USR1" "$CALLS_BEFORE" "$(cat "$MOCK_STATE/ssh_calls")"

# Scenario D: CLI status --json does not leak password
CLI_JSON="$(sh "$CLI_SH" status --json)"
case "$CLI_JSON" in
	*'"state":"connected"'*) PASS=$((PASS + 1)) ;;
	*) FAIL=$((FAIL + 1)); printf 'FAIL: CLI JSON missing state connected: %s\n' "$CLI_JSON" ;;
esac
case "$CLI_JSON" in
	*secret123*) FAIL=$((FAIL + 1)); printf 'FAIL: CLI JSON leaked password!\n' ;;
	*) PASS=$((PASS + 1)) ;;
esac

# Scenario E: SIGTERM -> stopped & no orphans
kill -TERM "$SUP_PID"
wait "$SUP_PID" 2>/dev/null || true
assert_eq "state stopped on SIGTERM" "stopped" "$(get_state)"

printf 'Results: %d passed, %d failed\n' "$PASS" "$FAIL"
if [ "$FAIL" -ne 0 ]; then
	printf '--- LOG ---\n'
	cat "$WRTGATE_LOG_FILE" 2>/dev/null || true
	printf '--- STATUS ---\n'
	cat "$WRTGATE_STATUS_FILE" 2>/dev/null || true
fi
[ "$FAIL" -eq 0 ]
