#!/bin/sh
# Mock tests for install.sh (install --local, mirror, migration, uninstall --purge)
set -u

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
REPO_DIR="$(CDPATH='' cd -- "$SCRIPT_DIR/.." && pwd)"
INSTALL_SH="$REPO_DIR/install.sh"

TMP_TEST_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_TEST_DIR"' EXIT INT TERM

ROOT_MOCK="$TMP_TEST_DIR/root"
MOCK_BIN="$TMP_TEST_DIR/bin"
MOCK_STATE="$TMP_TEST_DIR/state"
mkdir -p "$ROOT_MOCK/etc/wrtgate" "$ROOT_MOCK/etc/config" "$ROOT_MOCK/etc/init.d" "$ROOT_MOCK/root" "$ROOT_MOCK/var/run" "$ROOT_MOCK/var/log" "$MOCK_BIN" "$MOCK_STATE"

export WRTGATE_ROOT_PREFIX="$ROOT_MOCK"
export WRTGATE_SKIP_ROOT_CHECK=1

cat << 'EOF' > "$ROOT_MOCK/etc/openwrt_release"
DISTRIB_RELEASE='24.10.0'
DISTRIB_ARCH='x86_64'
EOF

# Legacy tunnel.conf & tunnel.sh for migration test
cat << 'EOF' > "$ROOT_MOCK/root/tunnel.conf"
VPS_IP='203.0.113.55'
VPS_PORT='222'
VPS_USER='tunnel'
VPS_PASS='legacySecret!'
LOCAL_SOCKS_PORT='1085'
REMOTE_LUCI_PORT='8088'
REMOTE_SSH_PORT='2222'
EOF
printf '#!/bin/sh\necho legacy\n' > "$ROOT_MOCK/root/tunnel.sh"
printf '/root/tunnel.sh </dev/null >/dev/null 2>&1 &\nexit 0\n' > "$ROOT_MOCK/etc/rc.local"

# Mock opkg, uci, init.d/wrtgate
cat << EOF > "$MOCK_BIN/opkg"
#!/bin/sh
printf '%s\n' "\$*" >> "$MOCK_STATE/opkg.log"
case "\$1" in
	status) exit 1 ;;
	*) exit 0 ;;
esac
EOF

cat << EOF > "$MOCK_BIN/uci"
#!/bin/sh
case "\$1" in
	-q)
		[ "\$2" = "get" ] || exit 0
		k="\${3##*.}"
		[ -f "$MOCK_STATE/uci_\$k" ] && cat "$MOCK_STATE/uci_\$k"
		;;
	set)
		kv="\${2#wrtgate.main.}"
		k="\${kv%%=*}"; v="\${kv#*=}"
		printf '%s' "\$v" > "$MOCK_STATE/uci_\$k"
		;;
	commit) : ;;
esac
EOF
chmod +x "$MOCK_BIN/opkg" "$MOCK_BIN/uci"
printf '#!/bin/sh\nexit 0\n' > "$ROOT_MOCK/etc/init.d/wrtgate"
chmod +x "$ROOT_MOCK/etc/init.d/wrtgate"

export PATH="$MOCK_BIN:$PATH"

# Build fake bundle
BUNDLE_SRC="$TMP_TEST_DIR/bundle_src"
mkdir -p "$BUNDLE_SRC"
printf 'fake ipk\n' > "$BUNDLE_SRC/wrtgate_0.1.0_all.ipk"
printf 'fake luci ipk\n' > "$BUNDLE_SRC/luci-app-wrtgate_0.1.0_all.ipk"
BUNDLE_TGZ="$TMP_TEST_DIR/wrtgate-bundle-ipk.tar.gz"
tar -czf "$BUNDLE_TGZ" -C "$BUNDLE_SRC" .

PASS=0
FAIL=0
assert_ok() {
	_n="$1"; shift
	if "$@"; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); printf 'FAIL: %s\n' "$_n"; fi
}
assert_eq() {
	_n="$1"; _e="$2"; _a="$3"
	if [ "$_e" = "$_a" ]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); printf 'FAIL: %s (expected "%s", got "%s")\n' "$_n" "$_e" "$_a"; fi
}

# 1. Local install + migration
assert_ok "install --local" sh "$INSTALL_SH" install --local "$BUNDLE_TGZ" --yes --no-start --lang en >/dev/null
assert_ok "opkg installed wrtgate" grep -q "install .*wrtgate_0.1.0_all.ipk" "$MOCK_STATE/opkg.log"
assert_ok "opkg installed luci-app-wrtgate" grep -q "install .*luci-app-wrtgate_0.1.0_all.ipk" "$MOCK_STATE/opkg.log"
assert_eq "migrated vps_host" "203.0.113.55" "$(cat "$MOCK_STATE/uci_vps_host")"
assert_eq "migrated vps_port" "222" "$(cat "$MOCK_STATE/uci_vps_port")"
assert_eq "migrated secret" "legacySecret!" "$(cat "$ROOT_MOCK/etc/wrtgate/secret")"
assert_ok "tunnel.conf renamed to .migrated" test -f "$ROOT_MOCK/root/tunnel.conf.migrated"
assert_ok "tunnel.sh renamed to .migrated" test -f "$ROOT_MOCK/root/tunnel.sh.migrated"
assert_ok "rc.local cleaned" sh -c "! grep -q 'tunnel\.sh' '$ROOT_MOCK/etc/rc.local'"

# 2. Local install with --no-update --no-deps
: > "$MOCK_STATE/opkg.log"
assert_ok "install --no-update --no-deps" sh "$INSTALL_SH" install --local "$BUNDLE_TGZ" --no-update --no-deps --no-migrate --yes --no-start --lang en >/dev/null 2>&1
assert_ok "opkg used --nodeps" grep -q "install --nodeps .*wrtgate_0.1.0_all.ipk" "$MOCK_STATE/opkg.log"
assert_ok "opkg update not called" sh -c "! grep -q '^update' '$MOCK_STATE/opkg.log'"

# 2b. Local install directly from .ipk (with companion luci-app-wrtgate .ipk)
IPK_DIR="$TMP_TEST_DIR/ipk_dir"
mkdir -p "$IPK_DIR"
printf 'fake core 1.0.5\n' > "$IPK_DIR/wrtgate_1.0.5-r1_all.ipk"
printf 'fake luci 1.0.5\n' > "$IPK_DIR/luci-app-wrtgate_1.0.5-r1_all.ipk"
: > "$MOCK_STATE/opkg.log"
assert_ok "install --local .ipk" sh "$INSTALL_SH" install --local "$IPK_DIR/wrtgate_1.0.5-r1_all.ipk" --no-update --no-migrate --yes --no-start --lang en >/dev/null 2>&1
assert_ok "opkg installed local wrtgate .ipk" grep -q "install .*wrtgate_1.0.5-r1_all.ipk" "$MOCK_STATE/opkg.log"
assert_ok "opkg installed companion luci .ipk" grep -q "install .*luci-app-wrtgate_1.0.5-r1_all.ipk" "$MOCK_STATE/opkg.log"

# 2c. Online install on OpenWrt 24 downloads .ipk directly (not wrtgate-bundle-ipk.tar.gz)
cat << EOF > "$MOCK_BIN/uclient-fetch"
#!/bin/sh
_out=""
_url=""
while [ \$# -gt 0 ]; do
	case "\$1" in
		-O) shift; _out="\$1" ;;
		-q|-T) [ "\$1" = "-T" ] && shift ;;
		http*) _url="\$1" ;;
	esac
	shift
done
printf '%s\n' "\$_url" >> "$MOCK_STATE/dl.log"
case "\$_url" in
	*/releases/latest)
		printf '<a href="/platonovap/wrtgate/releases/tag/v1.0.5">v1.0.5</a>\n' > "\$_out"
		;;
	*.ipk)
		printf 'fake downloaded ipk\n' > "\$_out"
		;;
	*)
		exit 1
		;;
esac
EOF
chmod +x "$MOCK_BIN/uclient-fetch"
: > "$MOCK_STATE/opkg.log"
: > "$MOCK_STATE/dl.log"
assert_ok "online opkg install" sh "$INSTALL_SH" install --no-update --no-migrate --yes --no-start --lang en >/dev/null 2>&1
assert_ok "downloaded wrtgate_1.0.5-r1_all.ipk" grep -q "/releases/download/v1.0.5/wrtgate_1.0.5-r1_all.ipk" "$MOCK_STATE/dl.log"
assert_ok "downloaded luci-app-wrtgate_1.0.5-r1_all.ipk" grep -q "/releases/download/v1.0.5/luci-app-wrtgate_1.0.5-r1_all.ipk" "$MOCK_STATE/dl.log"
assert_ok "did not download wrtgate-bundle-ipk.tar.gz" sh -c "! grep -q 'wrtgate-bundle-ipk.tar.gz' '$MOCK_STATE/dl.log'"
assert_ok "opkg installed downloaded wrtgate .ipk" grep -q "install .*wrtgate_1.0.5-r1_all.ipk" "$MOCK_STATE/opkg.log"
assert_ok "opkg installed downloaded luci .ipk" grep -q "install .*luci-app-wrtgate_1.0.5-r1_all.ipk" "$MOCK_STATE/opkg.log"

# 2c-apk. Online install on OpenWrt 25 (apk) via mirror downloads .apk directly (not wrtgate-bundle-apk.tar.gz)
cat << EOF > "$MOCK_BIN/apk"
#!/bin/sh
printf '%s\n' "\$*" >> "$MOCK_STATE/apk.log"
case "\$1" in
	info) exit 1 ;;
	*) exit 0 ;;
esac
EOF
chmod +x "$MOCK_BIN/apk"
cat << EOF > "$MOCK_BIN/uclient-fetch"
#!/bin/sh
_out=""
_url=""
while [ \$# -gt 0 ]; do
	case "\$1" in
		-O) shift; _out="\$1" ;;
		-q|-T) [ "\$1" = "-T" ] && shift ;;
		http*) _url="\$1" ;;
	esac
	shift
done
printf '%s\n' "\$_url" >> "$MOCK_STATE/dl_apk.log"
case "\$_url" in
	https://mirror.example/https://github.com/*/releases/latest)
		printf '<a href="/platonovap/wrtgate/releases/tag/v1.0.5">v1.0.5</a>\n' > "\$_out"
		;;
	https://mirror.example/https://github.com/*.apk)
		printf 'fake downloaded apk\n' > "\$_out"
		;;
	*)
		exit 1
		;;
esac
EOF
chmod +x "$MOCK_BIN/uclient-fetch"
: > "$MOCK_STATE/apk.log"
: > "$MOCK_STATE/dl_apk.log"
assert_ok "online apk install via mirror" sh "$INSTALL_SH" install --mirror "https://mirror.example/https://github.com" --no-update --no-deps --no-migrate --yes --no-start --lang en >/dev/null 2>&1
assert_ok "downloaded wrtgate-1.0.5-r1.apk via mirror" grep -q "^https://mirror.example/https://github.com/platonovap/wrtgate/releases/download/v1.0.5/wrtgate-1.0.5-r1.apk$" "$MOCK_STATE/dl_apk.log"
assert_ok "downloaded luci-app-wrtgate-1.0.5-r1.apk via mirror" grep -q "^https://mirror.example/https://github.com/platonovap/wrtgate/releases/download/v1.0.5/luci-app-wrtgate-1.0.5-r1.apk$" "$MOCK_STATE/dl_apk.log"
assert_ok "did not download wrtgate-bundle-apk.tar.gz" sh -c "! grep -q 'wrtgate-bundle-apk.tar.gz' '$MOCK_STATE/dl_apk.log'"
assert_ok "apk installed wrtgate .apk" grep -q "add .*wrtgate-1.0.5-r1.apk" "$MOCK_STATE/apk.log"
assert_ok "apk installed luci .apk" grep -q "add .*luci-app-wrtgate-1.0.5-r1.apk" "$MOCK_STATE/apk.log"
rm -f "$MOCK_BIN/apk" "$MOCK_BIN/uclient-fetch"

# 2d. Remote mobile parameters passed to install.sh
assert_ok "install with mobile params" sh "$INSTALL_SH" install --local "$IPK_DIR/wrtgate_1.0.5-r1_all.ipk" \
	--no-update --no-deps --no-migrate --no-start --defer-restart --yes --lang en \
	--profile mobile --use-socks 0 --socks-fallback 1 --tcp-mss 1200 --tcp-keepalive 0 \
	--vps-port 443 --bind-interface wwan0 --set log_level=debug >/dev/null 2>&1
assert_eq "uci set profile=mobile" "mobile" "$(cat "$MOCK_STATE/uci_profile")"
assert_eq "uci set use_socks=0" "0" "$(cat "$MOCK_STATE/uci_use_socks")"
assert_eq "uci set socks_fallback=1" "1" "$(cat "$MOCK_STATE/uci_socks_fallback")"
assert_eq "uci set tcp_mss=1200" "1200" "$(cat "$MOCK_STATE/uci_tcp_mss")"
assert_eq "uci set tcp_keepalive=0" "0" "$(cat "$MOCK_STATE/uci_tcp_keepalive")"
assert_eq "uci set vps_port=443" "443" "$(cat "$MOCK_STATE/uci_vps_port")"
assert_eq "uci set bind_interface=wwan0" "wwan0" "$(cat "$MOCK_STATE/uci_bind_interface")"
assert_eq "uci set log_level=debug" "debug" "$(cat "$MOCK_STATE/uci_log_level")"

# 2e. Remote WSS transport installation with offline tunnel binary
printf '#!/bin/sh\necho mock-tunnel\n' > "$TMP_TEST_DIR/mock-tunnel-bin"
assert_ok "install with WSS transport flags" sh "$INSTALL_SH" install --local "$IPK_DIR/wrtgate_1.0.5-r1_all.ipk" \
	--no-update --no-deps --no-migrate --no-start --defer-restart --yes --lang en \
	--transport wss --ws-url "wss://example.com:8443/wrtgate" --ws-sni "example.com" \
	--ws-insecure 1 --ws-fallback-ssh 1 --tunnel-bin "$TMP_TEST_DIR/mock-tunnel-bin" >/dev/null 2>&1
assert_eq "uci set transport=wss" "wss" "$(cat "$MOCK_STATE/uci_transport")"
assert_eq "uci set ws_url" "wss://example.com:8443/wrtgate" "$(cat "$MOCK_STATE/uci_ws_url")"
assert_eq "uci set ws_sni" "example.com" "$(cat "$MOCK_STATE/uci_ws_sni")"
assert_eq "uci set ws_insecure=1" "1" "$(cat "$MOCK_STATE/uci_ws_insecure")"
assert_eq "uci set ws_fallback_ssh=1" "1" "$(cat "$MOCK_STATE/uci_ws_fallback_ssh")"
assert_ok "wrtgate-tunnel installed" test -x "$ROOT_MOCK/usr/bin/wrtgate-tunnel"

# 3. Uninstall --purge --yes (idempotent)
assert_ok "uninstall --purge" sh "$INSTALL_SH" uninstall --purge --yes --lang en >/dev/null
assert_ok "opkg removed wrtgate" grep -q "remove luci-app-wrtgate wrtgate" "$MOCK_STATE/opkg.log"
assert_ok "etc/wrtgate purged" test ! -d "$ROOT_MOCK/etc/wrtgate"
assert_ok "wrtgate-tunnel removed" test ! -f "$ROOT_MOCK/usr/bin/wrtgate-tunnel"
assert_ok "uninstall idempotent" sh "$INSTALL_SH" uninstall --purge --yes --lang en >/dev/null

printf 'Results: %d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
