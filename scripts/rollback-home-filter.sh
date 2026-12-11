#!/bin/sh
# Put LG's original key-filter chain back, then remove our filter file.
# The order matters: never delete the file while the chain still points at it.
set -eu

R=${CH_ROOT:-}
DIR=$R/var/lib/customhome
BACKUP="$DIR/keyfilters-original.json"
CHAIN=com.webos.surfacemanager.keyFilters

[ -s "$BACKUP" ] || { echo "no backup at $BACKUP"; exit 1; }
# a saved copy from luna-send -f (pretty-printed) works too: squash it to one line first
original=$(tr -d '\n' < "$BACKUP" | sed -e 's/[[:space:]]*\([][{}:,]\)[[:space:]]*/\1/g')
echo "$original" | grep -q handleSystemKeys || { echo "backup doesn't look like the chain"; exit 1; }
echo "$original" | grep -q handleCustomHome && { echo "backup already contains our filter, refusing"; exit 1; }

payload=$(echo "$original" | sed -e 's/^.*"configs":{\(.*\)},"returnValue".*$/{"configs":{\1}}/')
echo "$payload" | grep -q '^{"configs":{"com.webos.surfacemanager.keyFilters":\[' ||
	{ echo "unexpected backup format"; exit 1; }

result=$(luna-send -n 1 luna://com.webos.service.config/setConfigs "$payload")
echo "$result" | grep -q '"returnValue":true' || { echo "setConfigs failed: $result"; exit 1; }

if luna-send -n 1 luna://com.webos.service.config/getConfigs "{\"configNames\":[\"$CHAIN\"]}" | grep -q handleCustomHome; then
	echo "chain still has our filter, leaving the file in place"; exit 1
fi
rm -f "$DIR/home-filter.js"
echo "Original Home behaviour restored. Reboot if Home still opens the custom launcher."
