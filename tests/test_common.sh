#!/bin/sh
# Unit tests for common.sh (runs on BusyBox ash / POSIX sh)
set -u

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
REPO_DIR="$(CDPATH='' cd -- "$SCRIPT_DIR/.." && pwd)"
COMMON_SH="$REPO_DIR/packages/wrtgate/files/usr/libexec/wrtgate/common.sh"

TMP_TEST_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_TEST_DIR"' EXIT INT TERM

export WRTGATE_DIR="$TMP_TEST_DIR/etc_wrtgate"
export WRTGATE_RUN_DIR="$TMP_TEST_DIR/run_wrtgate"
export WRTGATE_LOG_FILE="$TMP_TEST_DIR/wrtgate.log"
export WRTGATE_PROC_NET_TCP="$TMP_TEST_DIR/proc_net_tcp"
export WRTGATE_PROC_NET_TCP6="$TMP_TEST_DIR/proc_net_tcp6"
export WRTGATE_PROC_UPTIME="$TMP_TEST_DIR/proc_uptime"
mkdir -p "$WRTGATE_DIR" "$WRTGATE_RUN_DIR"

# Mock uci
MOCK_BIN="$TMP_TEST_DIR/bin"
mkdir -p "$MOCK_BIN"
cat << 'EOF' > "$MOCK_BIN/uci"
#!/bin/sh
if [ "$1" = "-q" ] && [ "$2" = "get" ]; then
    key="${3##*.}"
    eval "printf '%s' \"\${MOCK_UCI_${key}-}\""
    exit 0
fi
exit 0
EOF
chmod +x "$MOCK_BIN/uci"
PATH="$MOCK_BIN:$PATH"

# shellcheck source=/dev/null
. "$COMMON_SH"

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

assert_ok() {
    _name="$1"
    shift
    if "$@"; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
        printf 'FAIL: %s (expected 0, got non-zero)\n' "$_name"
    fi
}

assert_fail() {
    _name="$1"
    shift
    if "$@"; then
        FAIL=$((FAIL + 1))
        printf 'FAIL: %s (expected non-zero, got 0)\n' "$_name"
    else
        PASS=$((PASS + 1))
    fi
}

# 1. Config & validation tests
export MOCK_UCI_enabled=1
export MOCK_UCI_vps_host="203.0.113.10"
export MOCK_UCI_vps_port=22
export MOCK_UCI_vps_user="root"
load_config
assert_ok "validate_config valid ipv4" validate_config

export MOCK_UCI_vps_host="vps.example.com"
load_config
assert_ok "validate_config valid hostname" validate_config

export MOCK_UCI_vps_host="2001:db8::1"
load_config
assert_ok "validate_config valid ipv6" validate_config

# Injection / invalid tests
assert_fail "reject semicolon" validate_value vps_host "1.2.3.4;rm -rf /"
assert_fail "reject backtick" validate_value vps_host 'a`id`'
assert_fail "reject dollar" validate_value vps_user 'root$(id)'
assert_fail "reject space" validate_value vps_host "1.2.3.4 5"
assert_fail "reject port 0" validate_value vps_port "0"
assert_fail "reject port 65536" validate_value vps_port "65536"
assert_fail "reject invalid user" validate_value vps_user "Root"

export MOCK_UCI_vps_host="1.2.3.4"
export MOCK_UCI_remote_luci_port=8088
export MOCK_UCI_remote_ssh_port=8088
load_config
assert_fail "reject equal remote ports" validate_config

export MOCK_UCI_remote_ssh_port=2222
export MOCK_UCI_backoff_min=400
export MOCK_UCI_backoff_max=300
load_config
assert_fail "reject backoff_min > backoff_max" validate_config

# Profile defaults & validation
unset MOCK_UCI_backoff_min MOCK_UCI_backoff_max MOCK_UCI_keepalive_count MOCK_UCI_connect_timeout MOCK_UCI_profile MOCK_UCI_ipqos_none
load_config
assert_eq "default profile is mobile" "mobile" "$CFG_profile"
assert_eq "default keepalive_count is 5" "5" "$CFG_keepalive_count"
assert_eq "default connect_timeout is 30" "30" "$CFG_connect_timeout"
assert_eq "default backoff_min is 5" "5" "$CFG_backoff_min"
assert_eq "default backoff_max is 60" "60" "$CFG_backoff_max"
assert_eq "default ipqos_none is 1" "1" "$CFG_ipqos_none"
assert_ok "valid profile mobile" validate_value profile mobile
assert_ok "valid profile standard" validate_value profile standard
assert_ok "valid profile custom" validate_value profile custom
assert_fail "reject invalid profile" validate_value profile invalid
assert_fail "reject invalid ipqos_none" validate_value ipqos_none 2

# Reset valid config
export MOCK_UCI_backoff_min=15
export MOCK_UCI_backoff_max=300
load_config
assert_ok "validate_config restored" validate_config

# 2. Error classification tests
ERRF="$TMP_TEST_DIR/ssh.err"
printf 'Permission denied (publickey,password).\n' > "$ERRF"
assert_eq "classify rc=5" "E_AUTH" "$(classify_error 5 "$ERRF")"
assert_eq "classify Permission denied" "E_AUTH" "$(classify_error 255 "$ERRF")"

printf 'open: Permission denied\n' > "$ERRF"
assert_eq "classify non-auth Permission denied" "E_UNKNOWN" "$(classify_error 255 "$ERRF")"

printf '@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@\n@ WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED! @\n' > "$ERRF"
assert_eq "classify hostkey changed" "E_HOSTKEY" "$(classify_error 255 "$ERRF")"

printf 'Warning: remote port forwarding failed for listen port 8088\n' > "$ERRF"
assert_eq "classify forward failed" "E_FORWARD" "$(classify_error 255 "$ERRF")"

printf 'ssh: connect to host 1.2.3.4 port 22: Connection refused\n' > "$ERRF"
assert_eq "classify connection refused" "E_NETWORK" "$(classify_error 255 "$ERRF")"

printf 'some weird error\n' > "$ERRF"
assert_eq "classify unknown" "E_UNKNOWN" "$(classify_error 1 "$ERRF")"

# 3. /proc/net/tcp listening test (LE 127.0.0.1:1085 -> 0100007F:043D, state 0A)
cat << 'EOF' > "$WRTGATE_PROC_NET_TCP"
  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode
   0: 0100007F:043D 00000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 12345
   1: 0100007F:0050 00000000:0000 06 00000000:00000000 00:00000000 00000000     0        0 12346
EOF
: > "$WRTGATE_PROC_NET_TCP6"
assert_ok "listening 127.0.0.1:1085" listening "127.0.0.1" "1085"
assert_ok "listening localhost:1085" listening "localhost" "1085"
assert_fail "not listening 127.0.0.1:80 (state 06)" listening "127.0.0.1" "80"
assert_fail "not listening 127.0.0.1:9999" listening "127.0.0.1" "9999"

# 4. uptime_s & status read/write
printf '1234.56 789.01\n' > "$WRTGATE_PROC_UPTIME"
assert_eq "uptime_s" "1234" "$(uptime_s)"

write_status "connected" "" "1234" "0" "0" "3" "1765000000" "4321"
read_status
assert_eq "status state" "connected" "$ST_state"
assert_eq "status sessions" "3" "$ST_sessions"
assert_eq "status pid" "4321" "$ST_pid"

# 5. gen_ssh_config
CFG_host_key_check="off"
CFG_use_socks="1"
gen_ssh_config
assert_ok "ssh_config exists" test -f "$WRTGATE_SSH_CONFIG"
assert_ok "ssh_config has NumberOfPasswordPrompts 1" grep -q "NumberOfPasswordPrompts 1" "$WRTGATE_SSH_CONFIG"
assert_ok "ssh_config has IPQoS none" grep -q "IPQoS none" "$WRTGATE_SSH_CONFIG"
assert_ok "ssh_config has ProxyCommand socat" grep -q "ProxyCommand socat - SOCKS5:127.0.0.1:%h:%p,socksport=1085" "$WRTGATE_SSH_CONFIG"
assert_ok "ssh_config has RemoteForward 8088" grep -q "RemoteForward 0.0.0.0:8088 127.0.0.1:80" "$WRTGATE_SSH_CONFIG"

CFG_host_key_check="tofu"
CFG_use_socks="0"
CFG_ipqos_none="0"
CFG_tcp_keepalive="0"
CFG_bind_interface="wwan0"
gen_ssh_config
assert_ok "ssh_config tofu accept-new" grep -q "StrictHostKeyChecking accept-new" "$WRTGATE_SSH_CONFIG"
assert_fail "ssh_config no_socks omits ProxyCommand" grep -q "ProxyCommand" "$WRTGATE_SSH_CONFIG"
assert_fail "ssh_config ipqos_none=0 omits IPQoS none" grep -q "IPQoS none" "$WRTGATE_SSH_CONFIG"
assert_ok "ssh_config tcp_keepalive=0 sets TCPKeepAlive no" grep -q "TCPKeepAlive no" "$WRTGATE_SSH_CONFIG"
assert_ok "ssh_config direct sets BindInterface wwan0" grep -q "BindInterface wwan0" "$WRTGATE_SSH_CONFIG"

# Override socks=1 skips BindInterface and adds ProxyCommand
gen_ssh_config 1
assert_ok "ssh_config override socks=1 adds ProxyCommand" grep -q "ProxyCommand socat" "$WRTGATE_SSH_CONFIG"
assert_fail "ssh_config override socks=1 omits BindInterface" grep -q "BindInterface" "$WRTGATE_SSH_CONFIG"

# Validation for new mobile options
assert_ok "validate tcp_mss=1200" validate_value tcp_mss 1200
assert_ok "validate tcp_mss=0" validate_value tcp_mss 0
assert_fail "validate tcp_mss=100 (too low)" validate_value tcp_mss 100
assert_fail "validate tcp_mss=2000 (too high)" validate_value tcp_mss 2000
assert_ok "validate tcp_keepalive=0" validate_value tcp_keepalive 0
assert_ok "validate socks_fallback=1" validate_value socks_fallback 1
assert_ok "validate bind_interface=wwan0" validate_value bind_interface wwan0
assert_ok "validate bind_interface empty" validate_value bind_interface ""
assert_fail "validate bind_interface invalid" validate_value bind_interface "bad;iface"

# Validation for WSS transport options
assert_ok "validate transport=ssh" validate_value transport ssh
assert_ok "validate transport=wss" validate_value transport wss
assert_fail "validate transport=udp" validate_value transport udp
assert_ok "validate ws_url valid" validate_value ws_url "wss://example.com:8443/wrtgate"
assert_ok "validate ws_url empty" validate_value ws_url ""
assert_fail "validate ws_url http rejected" validate_value ws_url "http://example.com/wrtgate"
assert_ok "validate ws_sni valid" validate_value ws_sni "example.com"
assert_ok "validate ws_insecure=1" validate_value ws_insecure 1
assert_ok "validate ws_fallback_ssh=1" validate_value ws_fallback_ssh 1
assert_eq "ws_url_host extracts host" "example.com" "$(ws_url_host 'wss://example.com:8443/wrtgate')"

# classify_error recognizes OpenSSH server timeout as E_NETWORK
printf 'Timeout, server 147.45.219.36 not responding.\n' > "$TMP_TEST_DIR/err_timeout"
assert_eq "classify Timeout server not responding" "E_NETWORK" "$(classify_error 255 "$TMP_TEST_DIR/err_timeout")"

# 6. Log rotation
CFG_log_max_kb=16
CFG_log_level="info"
_WRTGATE_LOG_WRITES=0
# Pre-fill log > 16KB
dd if=/dev/zero bs=1024 count=17 2>/dev/null | tr '\0' 'A' > "$WRTGATE_LOG_FILE"
log_msg INFO "after rotate"
assert_ok "log rotated to .1" test -f "${WRTGATE_LOG_FILE}.1"
assert_ok "new log has message" grep -q "after rotate" "$WRTGATE_LOG_FILE"

# 7. i18n
CFG_lang="ru"
assert_eq "i18n ru state.connected" "Подключён" "$(t state.connected)"
CFG_lang="en"
assert_eq "i18n en state.connected" "Connected" "$(t state.connected)"

printf 'Results: %d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
