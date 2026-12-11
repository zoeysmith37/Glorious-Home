#!/bin/sh
# Turn off LG's ad/promo settings, lock LG apps you never use, and stop LG background
# services you don't need (to free memory).
#
#   sh lg-tidy.sh apply      apply now and at every boot (saves the originals first)
#   sh lg-tidy.sh restore    undo everything
#   sh lg-tidy.sh status     show what's applied
#
# A locked app refuses to launch (error -102, "app is locked"). Nothing on disk is changed.
# Running apply again is safe: it only changes what isn't done yet.
# Stopped services are masked until the next boot and stopped again at every boot, and
# blocked programs are re-blocked at every boot.
# To keep an app or service, delete its line below before running apply.

LOCK="
amazon.alexa.view
amazon.alexapr
yandex.alice
com.webos.app.dangbei-overlay
com.webos.app.assistant
com.webos.app.remoteservice
com.webos.app.store-demo
com.webos.app.sync-demo
com.webos.app.helpandtips
com.webos.app.tvuserguide
com.webos.app.self-diagnosis
com.webos.app.learning
com.webos.app.livepick
com.webos.app.sportsteamsettings
com.webos.app.homeoffice
com.webos.app.homeconnect
com.webos.app.igallery
com.webos.app.gamehome
com.webos.app.totalmusic
com.webos.app.rdp
com.webos.app.livetv
com.webos.app.livemenu
com.webos.app.channeledit
com.webos.app.channelsetting
com.webos.app.livehbbtv
com.webos.app.liveinteractivecontent
com.webos.app.livedmost
com.webos.app.liveginga
com.webos.app.livetvopapp
com.webos.app.crb
com.webos.app.dvrpopup
com.webos.app.recordings
com.webos.app.scheduler
airplay
com.webos.app.miracast
com.webos.app.voice
com.webos.app.voiceweb
com.webos.app.lgchannels
com.webos.app.browser
"
# programs Luna starts on demand: replaced with /bin/true (a bind mount, undone by unmounting)
BLOCK="
/usr/sbin/airplay
/usr/sbin/homekit
/usr/sbin/iconnectivity
"
# background services to stop (kept: DLNA, Google Cast and its mDNS, inputs, picture, sound)
SERVICES="
airplay-adaptor
miracast
voiceconductor
voiceinput
com.webos.service.microphone
aiservice
appcasting
ssdp-discovery-lgtv
contentminer
nudge
com.webos.service.pushclient
remotelogger
com.webos.service.mycar
com.webos.service.camera
rec-info-adapter
rec-listmgr
tv-reservation-agent
iepg
"
# category key value-to-set
SETTINGS="
general adCookie off
general welcomeFeature off
option webOSPromotionVideo off
"

DIR=/var/lib/lg-tidy
ORIG="$DIR/settings-original.txt"
LOCKED="$DIR/locked.txt"
STOPPED="$DIR/stopped.txt"
BLOCKED="$DIR/blocked.txt"
MOUNTS=${MOUNTS:-/proc/mounts}
SELF="$DIR/lg-tidy.sh"
HOOK=/var/lib/webosbrew/init.d/60-lg-tidy
LOG=/tmp/lg-tidy.log
QUIET=0

say() { [ "$QUIET" = 1 ] && echo "$*" >> "$LOG" || echo "$*"; }
call() { sleep 1 | luna-send -w 3000 -n 1 "$@" 2>/dev/null; }
ok() { echo "$1" | grep -q '"returnValue":true'; }

get_setting() { # category key -> value
	call luna://com.webos.settingsservice/getSystemSettings "{\"category\":\"$1\",\"keys\":[\"$2\"]}" |
		sed -n "s/.*\"$2\":\"\([^\"]*\)\".*/\1/p"
}
set_setting() { # category key value
	call luna://com.webos.settingsservice/setSystemSettings "{\"category\":\"$1\",\"settings\":{\"$2\":\"$3\"}}"
}
lock() { # id true|false
	# webOS 24 only accepts lockApp from LG's package manager, so the call says it's from there
	sleep 1 | luna-send -w 3000 -n 1 -a com.webos.service.packagemanager luna://com.webos.applicationManager/lockApp "{\"id\":\"$1\",\"lock\":$2}"
}

active() { systemctl is-active -q "$1.service" 2>/dev/null; }

# other running services that need this one; stopping it would take them down too
needed_by() {
	systemctl list-dependencies --reverse --plain --no-pager "$1.service" 2>/dev/null |
		sed 's/^[^a-zA-Z0-9]*//' | grep '\.service$' | grep -v "^$1\.service$" |
		while read -r u; do systemctl is-active -q "$u" 2>/dev/null && echo "${u%.service}"; done
}

stop_services() {
	for svc in $SERVICES; do
		systemctl cat "$svc.service" >/dev/null 2>&1 || { say "skip service $svc: not on this TV"; continue; }
		if ! active "$svc"; then
			systemctl mask --runtime -q "$svc.service" 2>/dev/null
			say "service $svc already stopped"
			continue
		fi
		deps=$(needed_by "$svc" | tr '\n' ' ')
		if [ -n "$deps" ]; then say "skip service $svc: needed by $deps"; continue; fi
		systemctl mask --runtime -q "$svc.service" 2>/dev/null
		if systemctl stop "$svc.service" 2>/dev/null && ! active "$svc"; then
			grep -qx "$svc" "$STOPPED" 2>/dev/null || echo "$svc" >> "$STOPPED"
			say "stopped $svc"
		else
			systemctl unmask --runtime -q "$svc.service" 2>/dev/null
			say "FAILED to stop $svc"
		fi
	done
}

mounted() { awk -v p="$1" '$2 == p {f=1} END {exit !f}' "$MOUNTS"; }

block_programs() {
	for bin in $BLOCK; do
		[ -f "$bin" ] || { say "skip $bin: not on this TV"; continue; }
		if mounted "$bin"; then say "$bin already blocked"
		elif mount --bind /bin/true "$bin" 2>/dev/null; then say "blocked $bin"
		else say "FAILED to block $bin"; continue; fi
		grep -qx "$bin" "$BLOCKED" 2>/dev/null || echo "$bin" >> "$BLOCKED"
		killall -KILL "$(basename "$bin")" 2>/dev/null
	done
}

apply() {
	mkdir -p "$DIR"
	installed=$(call luna://com.webos.applicationManager/listApps '{}' | grep -o '"id":"[^"]*"' | sed 's/"id":"\(.*\)"/\1/')
	[ -n "$installed" ] || { say "couldn't read the app list; nothing changed"; return 1; }

	echo "$SETTINGS" | while read -r cat key val; do
		[ -n "$key" ] || continue
		cur=$(get_setting "$cat" "$key")
		[ -n "$cur" ] || { say "skip setting $cat/$key: not on this TV"; continue; }
		grep -q "^$cat $key " "$ORIG" 2>/dev/null || echo "$cat $key $cur" >> "$ORIG"
		if [ "$cur" = "$val" ]; then say "setting $cat/$key already $val"
		elif ok "$(set_setting "$cat" "$key" "$val")"; then say "setting $cat/$key: $cur -> $val"
		else say "FAILED setting $cat/$key"; fi
	done

	for id in $LOCK; do
		echo "$installed" | grep -qx "$id" || { say "skip $id: not installed"; continue; }
		if ok "$(lock "$id" true)"; then
			grep -qx "$id" "$LOCKED" 2>/dev/null || echo "$id" >> "$LOCKED"
			call luna://com.webos.applicationManager/closeByAppId "{\"id\":\"$id\",\"forceMode\":true}" >/dev/null
			say "locked $id"
		else
			say "FAILED to lock $id"
		fi
	done

	stop_services
	block_programs

	if [ "$QUIET" = 0 ]; then
		[ "$(readlink -f "$0")" = "$SELF" ] || cp "$0" "$SELF"
		chmod 755 "$SELF"
		mkdir -p "$(dirname "$HOOK")"
		cat > "$HOOK" <<EOF
#!/bin/sh
# reapply lg-tidy at boot, a minute in so LG's services are up (undo: sh $SELF restore)
[ -x $SELF ] && ( sleep 60; $SELF boot ) </dev/null >/dev/null 2>&1 &
EOF
		chmod 755 "$HOOK"
		say "Reapplies at every boot. Undo with: sh $SELF restore"
	fi
}

restore() {
	rm -f "$HOOK"
	if [ -f "$LOCKED" ]; then
		while read -r id; do
			[ -n "$id" ] || continue
			if ok "$(lock "$id" false)"; then say "unlocked $id"; else say "FAILED to unlock $id"; fi
		done < "$LOCKED"
		rm -f "$LOCKED"
	fi
	if [ -f "$BLOCKED" ]; then
		while read -r bin; do
			[ -n "$bin" ] || continue
			if ! mounted "$bin" || umount "$bin" 2>/dev/null; then say "unblocked $bin"; else say "FAILED to unblock $bin"; fi
		done < "$BLOCKED"
		rm -f "$BLOCKED"
	fi
	for svc in $SERVICES; do systemctl unmask --runtime -q "$svc.service" 2>/dev/null; done
	if [ -f "$STOPPED" ]; then
		while read -r svc; do
			[ -n "$svc" ] || continue
			systemctl unmask --runtime -q "$svc.service" 2>/dev/null
			if systemctl start "$svc.service" 2>/dev/null; then say "started $svc"; else say "FAILED to start $svc"; fi
		done < "$STOPPED"
		rm -f "$STOPPED"
	fi
	if [ -f "$ORIG" ]; then
		while read -r cat key val; do
			[ -n "$key" ] || continue
			if ok "$(set_setting "$cat" "$key" "$val")"; then say "setting $cat/$key back to $val"
			else say "FAILED to restore $cat/$key"; fi
		done < "$ORIG"
		rm -f "$ORIG"
	fi
	say "Restored. Delete $DIR if you like."
}

status() {
	[ -f "$HOOK" ] && echo "at boot: yes" || echo "at boot: no"
	echo "$SETTINGS" | while read -r cat key val; do
		[ -n "$key" ] && echo "setting $cat/$key = $(get_setting "$cat" "$key")"
	done
	[ -f "$LOCKED" ] && echo "locked: $(wc -l < "$LOCKED") apps" && sed 's/^/  /' "$LOCKED"
	if [ -f "$STOPPED" ]; then
		echo "stopped services:"
		while read -r svc; do
			if active "$svc"; then echo "  $svc (running again!)"; else echo "  $svc"; fi
		done < "$STOPPED"
	fi
	if [ -f "$BLOCKED" ]; then
		echo "blocked programs:"
		while read -r bin; do
			if mounted "$bin"; then echo "  $bin"; else echo "  $bin (not blocked right now!)"; fi
		done < "$BLOCKED"
	fi
	free -m | sed -n '1,2p'
	[ -f "$LOG" ] && { echo "--- last boot run"; tail -n 30 "$LOG"; }
}

case "${1:-}" in
	apply) apply ;;
	boot) QUIET=1; : > "$LOG"; apply ;;
	restore) restore ;;
	status) status ;;
	*) echo "usage: $0 apply | restore | status"; exit 1 ;;
esac
