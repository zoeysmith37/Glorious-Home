#!/bin/sh
# Build the IPK into build/. Needs ares-package (npm install -g @webos-tools/cli).
#   sh tools/build.sh            builds build/org.glorious.home_<version>_all.ipk
set -eu
cd "$(dirname "$0")/.."
ARES=${ARES:-}
PKG=${ARES:+$ARES/}ares-package
command -v "$PKG" >/dev/null || { echo "ares-package not found (npm install -g @webos-tools/cli)"; exit 1; }
version=$(python3 -c "import json; print(json.load(open('app/appinfo.json'))['version'])")
rm -rf build && mkdir -p build
"$PKG" --no-minify app -o build >/dev/null
ipk=build/org.glorious.home_${version}_all.ipk
[ -f "$ipk" ] || { echo "expected $ipk, got: $(ls build)"; exit 1; }
# the TV-side scripts travel as one archive next to the IPK
tar -czf "build/glorious-home-scripts_${version}.tar.gz" -C scripts .
echo "$ipk"
