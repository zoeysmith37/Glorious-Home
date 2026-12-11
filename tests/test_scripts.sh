#!/bin/sh
# Regression tests for the TV-side scripts: the Home filter (install, rollback and its JS),
# and the watcher (customhome-autostart.sh). Runs against a fake luna-send in a scratch
# folder; nothing on this machine outside that folder is touched.
#   sh tests/test_scripts.sh
HERE=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d)
export CH_ROOT=$T/root CH_WINDOW=6 PATH="$T/bin:$PATH"
APP=org.glorious.home
pass=0; fail=0
ok()  { pass=$((pass + 1)); echo "PASS $1"; }
bad() { fail=$((fail + 1)); echo "FAIL $1 - $2"; }
cleanup() { [ -f "$CH_ROOT/tmp/customhome-autostart.pid" ] && kill "$(cat "$CH_ROOT/tmp/customhome-autostart.pid")" 2>/dev/null; pkill -f "$T/root" 2>/dev/null; rm -rf "$T"; }
trap cleanup EXIT

# ---------- fake TV ----------
mkdir -p "$T/bin" "$CH_ROOT/tmp" "$CH_ROOT/var/log" "$CH_ROOT/usr/lib/qt5/qml/KeyFilters" \
	"$CH_ROOT/usr/palm/applications/com.webos.app.home" "$CH_ROOT/media/developer/apps/usr/palm/applications/$APP"
echo 'x = applicationManager.launch(id)' > "$CH_ROOT/usr/lib/qt5/qml/KeyFilters/appLaunch.js"
S=$T/state; mkdir -p "$S"
echo Active > "$S/power"; echo "$APP" > "$S/fg"; echo 1 > "$S/launch_ok"; : > "$S/launches"
cat > "$S/chain" <<'EOF'
[{"handler":"handleKeyBlockByApp","file":"/usr/lib/qt5/qml/KeyFilters/preProcess.js"},{"handler":"handleScreenSaver","file":"/usr/lib/qt5/qml/KeyFilters/systemUi.js"},{"handler":"handleAccessibility","file":"/usr/lib/qt5/qml/KeyFilters/appLaunch.js"},{"handler":"handleGamepadKeys","file":"/usr/lib/qt5/qml/KeyFilters/systemUi.js"},{"handler":"handleSystemKeys","file":"/usr/lib/qt5/qml/KeyFilters/systemUi.js"},{"handler":"handleHotkeys","file":"/usr/lib/qt5/qml/KeyFilters/appLaunch.js"}]
EOF
cp "$S/chain" "$S/chain.orig"
cat > "$T/bin/luna-send" <<EOF
#!/bin/sh
S=$S
EOF
cat >> "$T/bin/luna-send" <<'EOF'
for a; do case $a in luna://*) uri=$a; shift; body=$1; break;; esac; shift; done
case "$uri" in
 */getPowerState) echo "{ \"state\": \"$(cat $S/power)\", \"returnValue\": true }" ;;
 */getForegroundAppInfo) echo "{ \"returnValue\": true, \"appId\": \"$(cat $S/fg)\" }" ;;
 */launch)
   id=$(echo "$body" | sed 's/.*"id":"\([^"]*\)".*/\1/'); echo "$id" >> $S/launches
   if [ "$(cat $S/launch_ok)" = 1 ]; then echo "$id" > $S/fg; echo '{ "returnValue": true }'
   else echo '{ "returnValue": false, "errorText": "not installed" }'; fi ;;
 */getConfigs) printf '{"subscribed":false,"configs":{"com.webos.surfacemanager.keyFilters":%s},"returnValue":true}\n' "$(cat $S/chain)" ;;
 */setConfigs) echo "$body" | sed 's/^{"configs":{"com.webos.surfacemanager.keyFilters":\(.*\)}}$/\1/' > $S/chain; echo '{"returnValue":true}' ;;
esac
EOF
chmod +x "$T/bin/luna-send"
lglaunch() { # LG Home appears, launched by $1
	echo "x sam [] SAM NL_APP_LAUNCH_BEGIN {\"app_id\":\"com.webos.app.home\",\"caller_id\":\"$1\",\"mode\":\"hotKey\"}" >> "$CH_ROOT/var/log/messages"
	echo com.webos.app.home > "$S/fg"
}
launches() { wc -l < "$S/launches" | tr -d ' '; }
LOGF=$CH_ROOT/tmp/customhome-autostart.log

# ---------- FILTER: install, the JS itself, rollback ----------
if sh "$HERE/scripts/install-home-filter.sh" "$APP" >/dev/null 2>&1 && grep -q 'handleCustomHome.*handleSystemKeys' "$S/chain"; then
	ok filter_installs_before_handleSystemKeys
else bad filter_installs_before_handleSystemKeys "chain: $(cat "$S/chain")"; fi

if command -v node >/dev/null; then
	node - "$CH_ROOT/var/lib/customhome/home-filter.js" <<'EOF' && ok filter_js_press_hold_repeat_and_errors || bad filter_js_press_hold_repeat_and_errors "see above"
const src = require('fs').readFileSync(process.argv[2], 'utf8');
let now = 1000, calls = [];
const ctx = { Qt: { Key_Super_L: 16777299 }, KeyPolicy: { Accepted: 'A', NextPolicy: 'N' }, Date: { now: () => now },
  console: { warn: () => {} }, applicationManager: { launch: (id, p) => calls.push([id, JSON.parse(p)]) } };
const f = new Function(...Object.keys(ctx), src + '; return handleCustomHome;')(...Object.values(ctx));
const H = ctx.Qt.Key_Super_L, eq = (a, b, m) => { if (JSON.stringify(a) !== JSON.stringify(b)) { console.log(m, JSON.stringify(a)); process.exit(1); } };
eq(f(65, true, false), 'N', 'other keys must pass on');
eq([f(H, true, false), (now += 300, f(H, false, false))], ['A', 'A'], 'short press');
eq(calls.pop(), ['org.glorious.home', { activateType: 'home', launchType: 'homeKey' }], 'short press opens Custom Home');
f(H, true, false); now += 900; f(H, true, true); now += 900; f(H, false, false);   // autorepeat mustn't restart the clock
eq(calls.pop(), ['org.glorious.home', { lgHome: true }], 'hold asks Custom Home for LG Home');
ctx.applicationManager.launch = () => { throw new Error('boom'); };
f(H, true, false); eq(f(H, false, false), 'N', 'an error hands the key back to LG');
EOF
else echo "SKIP filter_js (no node)"; fi

if sh "$HERE/scripts/rollback-home-filter.sh" >/dev/null 2>&1 && cmp -s "$S/chain" "$S/chain.orig" && [ ! -f "$CH_ROOT/var/lib/customhome/home-filter.js" ]; then
	ok filter_rollback_restores_chain_exactly
else bad filter_rollback_restores_chain_exactly "chain: $(cat "$S/chain")"; fi

# ---------- WATCHER ----------
start_watcher() { : > "$LOGF"; : > "$S/launches"; ( sh "$HERE/scripts/customhome-autostart.sh" run "$1" </dev/null >/dev/null 2>&1 & ); sleep 2; }
stop_watcher() { kill "$(cat "$CH_ROOT/tmp/customhome-autostart.pid")" 2>/dev/null; sleep 1; rm -f "$CH_ROOT/tmp/customhome-autostart.pid"; }

# boot to HDMI 1 -> swap
echo com.webos.app.hdmi1 > "$S/fg"; echo Active > "$S/power"
start_watcher boot; sleep 2
[ "$(cat "$S/fg")" = "$APP" ] && ok watcher_boot_replaces_hdmi1 || bad watcher_boot_replaces_hdmi1 "front: $(cat "$S/fg")"
sleep 6   # let the power-on window close
# console wakes the TV on HDMI 1 -> leave it
echo "Active Standby" > "$S/power"; sleep 2; echo com.webos.app.hdmi1 > "$S/fg"; echo Active > "$S/power"; sleep 3
[ "$(cat "$S/fg")" = com.webos.app.hdmi1 ] && ok watcher_wake_to_console_left_alone || bad watcher_wake_to_console_left_alone "front: $(cat "$S/fg")"
# back out of an app -> LG Home (launched by surface-manager) -> swap
lglaunch com.webos.surfacemanager; sleep 3
[ "$(cat "$S/fg")" = "$APP" ] && ok watcher_back_out_to_lg_home_swaps || bad watcher_back_out_to_lg_home_swaps "front: $(cat "$S/fg")"
# hold Home -> Custom Home opens LG Home -> leave it
lglaunch "$APP"; sleep 3
[ "$(cat "$S/fg")" = com.webos.app.home ] && ok watcher_lg_home_from_custom_home_left_alone || bad watcher_lg_home_from_custom_home_left_alone "front: $(cat "$S/fg")"

# ICON-1: reinstall wiped the link -> the next launch puts it back
L=$CH_ROOT/media/developer/apps/usr/palm/applications/$APP/root
rm -f "$L"; echo "$APP" > "$S/fg"; sleep 2; lglaunch com.webos.surfacemanager; sleep 3
[ -L "$L" ] && [ "$(readlink "$L")" = / ] && ok watcher_restores_missing_icon_link || bad watcher_restores_missing_icon_link "link: $(ls -la "$L" 2>&1)"

# WATCH-2: Custom Home can't open -> back off instead of retrying every few seconds
echo 0 > "$S/launch_ok"; echo "$APP" > "$S/fg"; sleep 2; : > "$S/launches"; lglaunch com.webos.surfacemanager; sleep 10
n=$(launches)
[ "$n" -le 1 ] && grep -q "trying again in 30 seconds" "$LOGF" && ok watcher_backs_off_when_launch_fails || bad watcher_backs_off_when_launch_fails "$n launches in 10s"
echo 1 > "$S/launch_ok"
stop_watcher

echo "$pass passed, $fail failed"
[ "$fail" = 0 ]
