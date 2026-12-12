include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-wrtgate
PKG_VERSION:=1.0.3
PKG_RELEASE:=1
PKG_LICENSE:=MIT
LUCI_PKGARCH:=all

LUCI_TITLE:=LuCI support for WrtGate
LUCI_DEPENDS:=+luci-base +wrtgate

include $(TOPDIR)/feeds/luci/luci.mk

define Package/luci-app-wrtgate/postinst
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] || {
	rm -f /tmp/luci-indexcache* /tmp/luci-modulecache/* 2>/dev/null || true
	/etc/init.d/rpcd reload >/dev/null 2>&1 || true
}
exit 0
endef

# call BuildPackage - OpenWrt buildroot signature
