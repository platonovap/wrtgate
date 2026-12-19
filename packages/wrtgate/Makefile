include $(TOPDIR)/rules.mk

PKG_NAME:=wrtgate
PKG_VERSION:=1.0.6
PKG_RELEASE:=1
PKG_LICENSE:=MIT

include $(INCLUDE_DIR)/package.mk

define Package/wrtgate
  SECTION:=net
  CATEGORY:=Network
  TITLE:=Reverse SSH tunnel manager with auto-reconnect
  PKGARCH:=all
  DEPENDS:=+openssh-client +sshpass +socat +jshn +rpcd
endef

define Package/wrtgate/description
  WrtGate manages a persistent reverse SSH tunnel from an OpenWrt router
  to a VPS (optionally via local SOCKS5 proxy), with exponential backoff,
  fail2ban-safe auth failure handling, procd integration, and CLI.
endef

define Package/wrtgate/conffiles
/etc/config/wrtgate
endef

define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
endef

define Build/Configure
endef

define Build/Compile
endef

define Package/wrtgate/install
	$(INSTALL_DIR) $(1)/etc/config
	$(INSTALL_CONF) ./files/etc/config/wrtgate $(1)/etc/config/wrtgate

	$(INSTALL_DIR) $(1)/etc/wrtgate
	chmod 0700 $(1)/etc/wrtgate

	$(INSTALL_DIR) $(1)/etc/init.d
	$(INSTALL_BIN) ./files/etc/init.d/wrtgate $(1)/etc/init.d/wrtgate

	$(INSTALL_DIR) $(1)/etc/hotplug.d/iface
	$(INSTALL_DATA) ./files/etc/hotplug.d/iface/90-wrtgate $(1)/etc/hotplug.d/iface/90-wrtgate

	$(INSTALL_DIR) $(1)/lib/upgrade/keep.d
	$(INSTALL_DATA) ./files/lib/upgrade/keep.d/wrtgate $(1)/lib/upgrade/keep.d/wrtgate

	$(INSTALL_DIR) $(1)/usr/bin
	$(INSTALL_BIN) ./files/usr/bin/wrtgate $(1)/usr/bin/wrtgate

	$(INSTALL_DIR) $(1)/usr/libexec/wrtgate
	$(INSTALL_DATA) ./files/usr/libexec/wrtgate/common.sh $(1)/usr/libexec/wrtgate/common.sh
	$(INSTALL_BIN) ./files/usr/libexec/wrtgate/supervisor.sh $(1)/usr/libexec/wrtgate/supervisor.sh

	$(INSTALL_DIR) $(1)/usr/libexec/rpcd
	$(INSTALL_BIN) ./files/usr/libexec/rpcd/wrtgate $(1)/usr/libexec/rpcd/wrtgate
endef

define Package/wrtgate/postinst
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] || {
	# Migrate pre-1.0.3 config defaults to mobile profile without overwriting custom tuning
	if [ -f /etc/config/wrtgate ] && command -v uci >/dev/null 2>&1; then
		_prof="$(uci -q get wrtgate.main.profile || true)"
		if [ -z "$_prof" ]; then
			_kc="$(uci -q get wrtgate.main.keepalive_count || printf '2')"
			_ct="$(uci -q get wrtgate.main.connect_timeout || printf '20')"
			_bmin="$(uci -q get wrtgate.main.backoff_min || printf '15')"
			_bmax="$(uci -q get wrtgate.main.backoff_max || printf '300')"
			if [ "$_kc" = "2" ] && [ "$_ct" = "20" ] && [ "$_bmin" = "15" ] && [ "$_bmax" = "300" ]; then
				uci set wrtgate.main.profile='mobile'
				uci set wrtgate.main.keepalive_count='5'
				uci set wrtgate.main.connect_timeout='30'
				uci set wrtgate.main.backoff_min='5'
				uci set wrtgate.main.backoff_max='60'
			else
				uci set wrtgate.main.profile='custom'
			fi
			[ -n "$(uci -q get wrtgate.main.ipqos_none || true)" ] || uci set wrtgate.main.ipqos_none='1'
			uci commit wrtgate
		fi
		# Populate new mobile-hardening options if missing (without overwriting existing values)
		_prof="$(uci -q get wrtgate.main.profile || printf 'mobile')"
		_changed=0
		if [ -z "$(uci -q get wrtgate.main.tcp_mss || true)" ]; then
			[ "$_prof" = "standard" ] && uci set wrtgate.main.tcp_mss='0' || uci set wrtgate.main.tcp_mss='1200'
			_changed=1
		fi
		if [ -z "$(uci -q get wrtgate.main.tcp_keepalive || true)" ]; then
			[ "$_prof" = "standard" ] && uci set wrtgate.main.tcp_keepalive='1' || uci set wrtgate.main.tcp_keepalive='0'
			_changed=1
		fi
		if [ -z "$(uci -q get wrtgate.main.socks_fallback || true)" ]; then
			uci set wrtgate.main.socks_fallback='0'
			_changed=1
		fi
		if [ -z "$(uci -q get wrtgate.main.transport || true)" ]; then
			uci set wrtgate.main.transport='ssh'
			_changed=1
		fi
		if [ -z "$(uci -q get wrtgate.main.ws_insecure || true)" ]; then
			uci set wrtgate.main.ws_insecure='0'
			_changed=1
		fi
		if [ -z "$(uci -q get wrtgate.main.ws_fallback_ssh || true)" ]; then
			uci set wrtgate.main.ws_fallback_ssh='0'
			_changed=1
		fi
		[ "$_changed" -eq 1 ] && uci commit wrtgate
	fi
	/etc/init.d/wrtgate enable >/dev/null 2>&1 || true
	/etc/init.d/rpcd reload >/dev/null 2>&1 || true
	if [ "$${WRTGATE_DEFER_RESTART:-0}" != "1" ]; then
		[ "$(uci -q get wrtgate.main.enabled 2>/dev/null || printf '0')" = "1" ] && /etc/init.d/wrtgate restart >/dev/null 2>&1 || true
	fi
}
exit 0
endef

define Package/wrtgate/prerm
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] || {
	/etc/init.d/wrtgate stop >/dev/null 2>&1 || true
	/etc/init.d/wrtgate disable >/dev/null 2>&1 || true
}
exit 0
endef

$(eval $(call BuildPackage,wrtgate))
