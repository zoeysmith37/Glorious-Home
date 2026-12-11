#!/bin/sh
# Route a short press of Home to a launcher app; hold Home 1.5 s for LG Home.
# Same trick as Chris Titus's lg-debloat v0.2, adjusted for the webOS 24 key-filter chain:
# our filter goes in just before LG's handleSystemKeys, so every earlier LG filter still runs first.
#
# Usage (on the TV, as root):  sh install-home-filter.sh <launcher-app-id>
# Test first with an app you already have, e.g.  sh install-home-filter.sh org.webosbrew.hbchannel
# Undo with:                   sh rollback-home-filter.sh
set -eu

APP="${1:-}"
[ -n "$APP" ] || { echo "usage: $0 <launcher-app-id>"; exit 1; }

# R is empty on the TV; the tests set it to a scratch folder
R=${CH_ROOT:-}
DIR=$R/var/lib/customhome
FILTER="$DIR/home-filter.js"
BACKUP="$DIR/keyfilters-original.json"
CHAIN=com.webos.surfacemanager.keyFilters
FALLBACK=com.webos.app.home
LG_FILTERS=$R/usr/lib/qt5/qml/KeyFilters

get_chain() {
	luna-send -n 1 luna://com.webos.service.config/getConfigs "{\"configNames\":[\"$CHAIN\"]}"
}

# --- checks: change nothing unless everything looks as expected ---
case "$APP" in *[!A-Za-z0-9._-]*) echo "odd characters in app id: $APP"; exit 1;; esac
[ -d "$R/usr/palm/applications/$APP" ] || [ -d "$R/media/developer/apps/usr/palm/applications/$APP" ] ||
	[ -d "$R/media/cryptofs/apps/usr/palm/applications/$APP" ] ||
	{ echo "app $APP doesn't seem to be installed"; exit 1; }
[ -d "$R/usr/palm/applications/$FALLBACK" ] || { echo "no $FALLBACK for the hold-Home fallback"; exit 1; }
grep -q "applicationManager.launch" "$LG_FILTERS"/*.js ||
	{ echo "LG's filters don't use applicationManager.launch here; not safe to continue"; exit 1; }

current=$(get_chain)
echo "$current" | grep -q '"returnValue":true' || { echo "couldn't read the key-filter chain"; exit 1; }
if echo "$current" | grep -q handleCustomHome; then
	echo "already installed; run rollback-home-filter.sh first"; exit 1
fi
n=$(echo "$current" | grep -o '"handler":"handleSystemKeys"' | wc -l)
[ "$n" -eq 1 ] || { echo "expected one handleSystemKeys filter, found $n; no changes made"; exit 1; }

# --- back up the untouched chain (kept from the very first run) ---
mkdir -p "$DIR"
[ -s "$BACKUP" ] || echo "$current" > "$BACKUP"

# --- write the filter ---
cat > "$FILTER" <<EOF
// Custom Home: short press opens $APP, hold 1.5 s for LG Home.
// Every other key carries on down LG's chain, and any error hands the key back to LG.
var customHomePressedAt = 0;
function handleCustomHome(key, pressed, autoRepeat) {
    try {
        if (key !== Qt.Key_Super_L) return KeyPolicy.NextPolicy;
        if (pressed) {
            if (!autoRepeat) customHomePressedAt = Date.now();
            return KeyPolicy.Accepted;
        }
        var held = customHomePressedAt && Date.now() - customHomePressedAt >= 1500;
        customHomePressedAt = 0;
        // held: Custom Home opens LG Home itself, so the watcher knows it was asked for
        applicationManager.launch('$APP', JSON.stringify(held ? {lgHome: true} :
            {activateType: 'home', launchType: 'homeKey'}));
        return KeyPolicy.Accepted;
    } catch (e) {
        console.warn('[customhome] ' + e);
        return KeyPolicy.NextPolicy;
    }
}
EOF
chmod 644 "$FILTER"

# --- build the new chain: our entry goes in just before handleSystemKeys ---
entry="{\"handler\":\"handleCustomHome\",\"file\":\"$FILTER\"},"
payload=$(echo "$current" |
	sed -e 's/^.*"configs":{\(.*\)},"returnValue".*$/{"configs":{\1}}/' \
	    -e "s#{\"handler\":\"handleSystemKeys\"#$entry&#")
echo "$payload" | grep -q '^{"configs":{"com.webos.surfacemanager.keyFilters":\[' ||
	{ echo "unexpected chain format; no changes made"; rm -f "$FILTER"; exit 1; }
echo "$payload" | grep -q 'handleCustomHome.*handleSystemKeys' ||
	{ echo "couldn't place the filter; no changes made"; rm -f "$FILTER"; exit 1; }

result=$(luna-send -n 1 luna://com.webos.service.config/setConfigs "$payload")
echo "$result" | grep -q '"returnValue":true' || { echo "setConfigs failed: $result"; exit 1; }

get_chain | grep -q handleCustomHome || { echo "chain didn't take the change"; exit 1; }
echo "Done. Short-press Home should open $APP; hold it 1.5 s for LG Home."
echo "If Home still opens LG Home, reboot so surface-manager reloads the chain."
