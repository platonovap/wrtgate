#!/bin/sh
# Unit tests for rpcd plugin (/usr/libexec/rpcd/wrtgate)
set -u

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
REPO_DIR="$(CDPATH='' cd -- "$SCRIPT_DIR/.." && pwd)"

RPCD_SH="$REPO_DIR/packages/wrtgate/files/usr/libexec/rpcd/wrtgate"
COMMON_SH="$REPO_DIR/packages/wrtgate/files/usr/libexec/wrtgate/common.sh"
ACL_JSON="$REPO_DIR/packages/luci-app-wrtgate/root/usr/share/rpcd/acl.d/luci-app-wrtgate.json"

TMP_TEST_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_TEST_DIR"' EXIT INT TERM

export WRTGATE_COMMON_SH="$COMMON_SH"
export WRTGATE_DIR="$TMP_TEST_DIR/etc_wrtgate"
export WRTGATE_SECRET_FILE="$WRTGATE_DIR/secret"
export WRTGATE_KNOWN_HOSTS="$WRTGATE_DIR/known_hosts"
export WRTGATE_RUN_DIR="$TMP_TEST_DIR/run_wrtgate"
export WRTGATE_STATUS_FILE="$WRTGATE_RUN_DIR/status"
export WRTGATE_LOG_FILE="$TMP_TEST_DIR/wrtgate.log"
export WRTGATE_INIT="$TMP_TEST_DIR/init_mock"
mkdir -p "$WRTGATE_DIR" "$WRTGATE_RUN_DIR"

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
chmod +x "$MOCK_BIN/uci"
export PATH="$MOCK_BIN:$PATH"

printf '#!/bin/sh\nexit 0\n' > "$WRTGATE_INIT"
chmod +x "$WRTGATE_INIT"

# Minimal jshn.sh mock using node or pure sh for JSON generation
JSHN_MOCK="$TMP_TEST_DIR/jshn.sh"
cat << 'EOF' > "$JSHN_MOCK"
_J_OUT=""
_J_STACK=""
_j_comma() {
	case "$_J_OUT" in
		""|*"{"|*"[") ;;
		*) _J_OUT="${_J_OUT}," ;;
	esac
}
_j_esc() {
	printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'
}
json_init() { _J_OUT="{"; _J_STACK="obj"; _J_INPUT=""; }
json_load() { _J_INPUT="$1"; }
json_get_var() {
	_var="$1"; _key="$2"
	_val="$(printf '%s' "$_J_INPUT" | sed -n 's/.*"'"${_key}"'"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')"
	if [ -z "$_val" ]; then
		_val="$(printf '%s' "$_J_INPUT" | sed -n 's/.*"'"${_key}"'"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p')"
	fi
	eval "$_var=\"\$_val\""
}
json_add_string() {
	_k="$1"; _v="$(_j_esc "$2")"
	_j_comma
	if [ -n "$_k" ]; then
		_J_OUT="${_J_OUT}\"${_k}\":\"${_v}\""
	else
		_J_OUT="${_J_OUT}\"${_v}\""
	fi
}
json_add_int() {
	_j_comma
	_J_OUT="${_J_OUT}\"$1\":$2"
}
json_add_boolean() {
	_b="false"; [ "$2" = "1" ] && _b="true"
	_j_comma
	_J_OUT="${_J_OUT}\"$1\":$_b"
}
json_add_object() {
	_j_comma
	_J_OUT="${_J_OUT}\"$1\":{"
}
json_close_object() { _J_OUT="${_J_OUT}}"; }
json_add_array() {
	_j_comma
	_J_OUT="${_J_OUT}\"$1\":["
}
json_close_array() { _J_OUT="${_J_OUT}]"; }
json_dump() { printf '%s}\n' "$_J_OUT"; }
EOF
export WRTGATE_JSHN_SH="$JSHN_MOCK"

PASS=0
FAIL=0

assert_ok() {
	_name="$1"; shift
	if "$@"; then
		PASS=$((PASS + 1))
	else
		FAIL=$((FAIL + 1))
		printf 'FAIL: %s\n' "$_name"
	fi
}

assert_json_valid() {
	_name="$1"; _json="$2"
	if command -v node >/dev/null 2>&1; then
		if printf '%s' "$_json" | node -e "JSON.parse(require('fs').readFileSync(0,'utf8'))"; then
			PASS=$((PASS + 1))
		else
			FAIL=$((FAIL + 1))
			printf 'FAIL: invalid JSON in %s: %s\n' "$_name" "$_json"
		fi
	else
		PASS=$((PASS + 1))
	fi
}

# 1. ACL JSON valid
if command -v node >/dev/null 2>&1; then
	assert_ok "ACL JSON valid" sh -c 'node -e "JSON.parse(require(\"fs\").readFileSync(0,\"utf8\"))" < "$1"' _ "$ACL_JSON"
fi

# 2. list
OUT_LIST="$(sh "$RPCD_SH" list)"
assert_json_valid "rpcd list" "$OUT_LIST"

# 3. set_password & status (password must NOT leak)
printf 'mySuperSecretPass' > /dev/null
OUT_PW="$(printf '{"password":"mySuperSecretPass"}' | sh "$RPCD_SH" call set_password)"
assert_json_valid "set_password" "$OUT_PW"
assert_ok "secret file written" test -s "$WRTGATE_SECRET_FILE"

printf '203.0.113.10' > "$MOCK_STATE/uci_vps_host"
OUT_ST="$(printf '{}' | sh "$RPCD_SH" call status)"
assert_json_valid "status" "$OUT_ST"
case "$OUT_ST" in
	*mySuperSecretPass*) FAIL=$((FAIL + 1)); printf 'FAIL: status leaked password!\n' ;;
	*) PASS=$((PASS + 1)) ;;
esac
case "$OUT_ST" in
	*'"has_password":true'*) PASS=$((PASS + 1)) ;;
	*) FAIL=$((FAIL + 1)); printf 'FAIL: status missing has_password:true: %s\n' "$OUT_ST" ;;
esac
case "$OUT_ST" in
	*'"missing_deps":['*) PASS=$((PASS + 1)) ;;
	*) FAIL=$((FAIL + 1)); printf 'FAIL: status missing missing_deps array: %s\n' "$OUT_ST" ;;
esac

# 4. get_log & clear_log
printf '2026-12-06 10:00:00 [INFO] line1\n2026-12-06 10:00:01 [INFO] line2\n' > "$WRTGATE_LOG_FILE"
OUT_LOG="$(printf '{"lines":10}' | sh "$RPCD_SH" call get_log)"
assert_json_valid "get_log" "$OUT_LOG"
case "$OUT_LOG" in
	*line2*) PASS=$((PASS + 1)) ;;
	*) FAIL=$((FAIL + 1)); printf 'FAIL: get_log missing line2: %s\n' "$OUT_LOG" ;;
esac

OUT_CLR="$(printf '{}' | sh "$RPCD_SH" call clear_log)"
assert_json_valid "clear_log" "$OUT_CLR"

# 5. connect / disconnect / version
OUT_CON="$(printf '{}' | sh "$RPCD_SH" call connect)"
assert_json_valid "connect" "$OUT_CON"
assert_ok "enabled=1 after connect" test "$(cat "$MOCK_STATE/uci_enabled")" = "1"

OUT_DIS="$(printf '{}' | sh "$RPCD_SH" call disconnect)"
assert_json_valid "disconnect" "$OUT_DIS"
assert_ok "enabled=0 after disconnect" test "$(cat "$MOCK_STATE/uci_enabled")" = "0"

OUT_VER="$(printf '{}' | sh "$RPCD_SH" call version)"
assert_json_valid "version" "$OUT_VER"

printf 'Results: %d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
