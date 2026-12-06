#!/bin/sh
# Verify i18n key parity (en vs ru) and non-empty values in LuCI i18n.js
set -eu

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
REPO_DIR="$(CDPATH='' cd -- "$SCRIPT_DIR/.." && pwd)"
I18N_JS="$REPO_DIR/packages/luci-app-wrtgate/htdocs/luci-static/resources/wrtgate/i18n.js"

if ! command -v node >/dev/null 2>&1; then
	printf 'Error: node is required for check-i18n.sh\n' >&2
	exit 1
fi

node -e '
const fs = require("fs");
const src = fs.readFileSync(0, "utf8");
const baseclass = { extend: (obj) => obj };
const fn = new Function("baseclass", src.replace(/\x27use strict\x27;|\x27require baseclass\x27;/g, ""));
const mod = fn(baseclass);
const en = mod.dictionaries.en || {};
const ru = mod.dictionaries.ru || {};
const enKeys = Object.keys(en).sort();
const ruKeys = Object.keys(ru).sort();
let err = 0;
for (const k of enKeys) {
	if (!(k in ru)) { console.error("Missing in ru:", k); err++; }
	if (!String(en[k]).trim()) { console.error("Empty en value:", k); err++; }
}
for (const k of ruKeys) {
	if (!(k in en)) { console.error("Missing in en:", k); err++; }
	if (!String(ru[k]).trim()) { console.error("Empty ru value:", k); err++; }
}
if (err > 0) process.exit(1);
console.log("i18n parity OK:", enKeys.length, "keys");
' < "$I18N_JS"
