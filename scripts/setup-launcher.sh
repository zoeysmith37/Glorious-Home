#!/bin/sh
# One-off setup for Custom Home (org.glorious.home) on a rooted TV.
# Run it again after every reinstall or update of the launcher, because installing wipes its folder.
#  1. links <app folder>/root -> / so the launcher can show other apps' icons
#  2. lets the launcher read the app list and inputs over Luna, the way AltHome does
set -eu

APP=org.glorious.home
APPDIR=""
for d in /media/developer/apps/usr/palm/applications/$APP /media/cryptofs/apps/usr/palm/applications/$APP; do
	[ -d "$d" ] && APPDIR="$d" && break
done
[ -n "$APPDIR" ] || { echo "$APP isn't installed"; exit 1; }

# 1. icon link
if [ -L "$APPDIR/root" ] && [ "$(readlink "$APPDIR/root")" = "/" ]; then
	echo "icon link already there"
else
	rm -f "$APPDIR/root"
	ln -s / "$APPDIR/root"
	echo "icon link made: $APPDIR/root -> /"
fi

# 2. Luna permissions
changed=0
for base in /var/luna-service2-dev /var/luna-service2; do
	f="$base/client-permissions.d/$APP.app.json"
	[ -f "$f" ] || continue
	[ -f "$f.orig" ] || cp "$f" "$f.orig"
	cat > "$f" <<EOF
{
	"$APP-*": [
		"public",
		"applications.launch",
		"applications.internal",
		"appinstalld.internal",
		"eim.deviceInfo"
	]
}
EOF
	echo "permissions written: $f (original saved as $f.orig)"
	changed=1
done
if [ "$changed" = 1 ]; then
	ls-control scan-services >/dev/null 2>&1 && echo "Luna rescanned" || echo "rescan failed, reboot instead"
else
	echo "no permissions file found for $APP; skipping (it may work anyway)"
fi

echo "Done. Close Custom Home and press Home to reopen it."
