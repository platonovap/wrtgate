#!/bin/sh
# Package built .ipk and .apk files into release bundles (no checksums per D8)
set -eu

# Usage: build-bundles.sh <ipk_dir> <apk_dir> <out_dir>
IPK_DIR="${1:-}"
APK_DIR="${2:-}"
OUT_DIR="${3:-dist}"

mkdir -p "$OUT_DIR"

if [ -n "$IPK_DIR" ] && [ -d "$IPK_DIR" ]; then
	_tmp_ipk="$OUT_DIR/.bundle-ipk.$$"
	mkdir -p "$_tmp_ipk"
	find "$IPK_DIR" -type f \( -name 'wrtgate_*.ipk' -o -name 'luci-app-wrtgate_*.ipk' \) -exec cp -f {} "$_tmp_ipk/" \;
	if [ -n "$(ls -A "$_tmp_ipk" 2>/dev/null)" ]; then
		tar -czf "$OUT_DIR/wrtgate-bundle-ipk.tar.gz" -C "$_tmp_ipk" .
		cp -f "$_tmp_ipk"/*.ipk "$OUT_DIR/"
		printf 'Created %s/wrtgate-bundle-ipk.tar.gz\n' "$OUT_DIR"
	fi
	rm -rf "$_tmp_ipk"
fi

if [ -n "$APK_DIR" ] && [ -d "$APK_DIR" ]; then
	_tmp_apk="$OUT_DIR/.bundle-apk.$$"
	mkdir -p "$_tmp_apk"
	find "$APK_DIR" -type f \( -name 'wrtgate-*.apk' -o -name 'luci-app-wrtgate-*.apk' \) -exec cp -f {} "$_tmp_apk/" \;
	if [ -n "$(ls -A "$_tmp_apk" 2>/dev/null)" ]; then
		tar -czf "$OUT_DIR/wrtgate-bundle-apk.tar.gz" -C "$_tmp_apk" .
		cp -f "$_tmp_apk"/*.apk "$OUT_DIR/"
		printf 'Created %s/wrtgate-bundle-apk.tar.gz\n' "$OUT_DIR"
	fi
	rm -rf "$_tmp_apk"
fi
