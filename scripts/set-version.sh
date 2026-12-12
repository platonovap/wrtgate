#!/bin/sh
# Update package and script versions from argument or VERSION file
set -eu

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
REPO_DIR="$(CDPATH='' cd -- "$SCRIPT_DIR/.." && pwd)"

VER="${1:-}"
if [ -z "$VER" ] && [ -r "$REPO_DIR/VERSION" ]; then
	VER="$(tr -d ' \t\r\n' < "$REPO_DIR/VERSION")"
fi
if [ -z "$VER" ]; then
	printf 'Usage: %s <X.Y.Z>\n' "$0" >&2
	exit 1
fi

case "$VER" in
	v*) VER="${VER#v}" ;;
esac

printf '%s\n' "$VER" > "$REPO_DIR/VERSION"

for mk in "$REPO_DIR/packages/wrtgate/Makefile" "$REPO_DIR/packages/luci-app-wrtgate/Makefile"; do
	[ -f "$mk" ] || continue
	sed -i "s/^PKG_VERSION:=.*/PKG_VERSION:=${VER}/" "$mk"
done

COMMON_SH="$REPO_DIR/packages/wrtgate/files/usr/libexec/wrtgate/common.sh"
if [ -f "$COMMON_SH" ]; then
	sed -i "s/^WRTGATE_VERSION=\"\${WRTGATE_VERSION:-.*}\"/WRTGATE_VERSION=\"\${WRTGATE_VERSION:-${VER}}\"/" "$COMMON_SH"
fi

INSTALL_SH="$REPO_DIR/install.sh"
if [ -f "$INSTALL_SH" ]; then
	sed -i "s/^WRTGATE_DEFAULT_VERSION=\"\${WRTGATE_DEFAULT_VERSION:-.*}\"/WRTGATE_DEFAULT_VERSION=\"\${WRTGATE_DEFAULT_VERSION:-${VER}}\"/" "$INSTALL_SH"
fi

printf 'Version set to %s\n' "$VER"
