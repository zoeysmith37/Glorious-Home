#!/bin/sh
# Keep Custom Home as the TV's home screen instead of LG Home.
#
#   sh customhome-autostart.sh install   copy into place, start at every boot, start now
#   sh customhome-autostart.sh remove    stop it and remove it
#   sh customhome-autostart.sh status    show whether it's running, plus the log
#
# Runs in the background and checks the TV every second:
#  - After a power-on (most are wakes from standby, not real boots): for WINDOW seconds,
#    LG Home or Live TV in front gets swapped for Custom Home. Anything else, such as an
#    HDMI input a console woke the TV on, is left alone. After a real boot, whatever LG
#    started on is swapped.
#  - Any other time LG Home appears, such as after backing out of an app, it's swapped too,
#    unless Custom Home opened it on purpose (holding Home, or its LG Home tile). LG's
#    launch log records which app asked, so the watcher can tell.

APP=org.glorious.home
LG_HOME=com.webos.app.home
LIVE_TV=com.webos.app.livetv
WINDOW=${CH_WINDOW:-45}
# R is empty on the TV; the tests set it to a scratch folder
R=${CH_ROOT:-}
DIR=$R/var/lib/customhome
SELF="$DIR/autostart.sh"
HOOK=$R/var/lib/webosbrew/init.d/50-customhome
PIDFILE=$R/tmp/customhome-autostart.pid
LOG=$R/tmp/customhome-autostart.log
MESSAGES=$R/var/log/messages
APPDIRS="$R/media/developer/apps/usr/palm/applications/$APP $R/media/cryptofs/apps/usr/palm/applications/$APP"

log() { echo "$(date '+%H:%M:%S') $*" >> "$LOG"; }

foreground() {
	luna-send -n 1 luna://com.webos.applicationManager/getForegroundAppInfo '{}' 2>/dev/null |
		sed -n 's/.*"appId" *: *"\([^"]*\)".*/\1/p'
}

# Reinstalling Custom Home wipes its folder, including the root -> / link it needs for
# app icons (ICON-1). Put it back before every launch; it's one cheap check.
ensure_icon_link() {
	for d in $APPDIRS; do
		[ -d "$d" ] || continue
		if [ ! -L "$d/root" ]; then
			rm -rf "$d/root" 2>/dev/null
			ln -s / "$d/root" 2>/dev/null && log "icon link was missing, put it back"
		fi
		return 0
	done
}

# open Custom Home; fails if LG refuses (for example it isn't installed)
launch_home() {
	ensure_icon_link
	luna-send -w 5000 -n 1 luna://com.webos.applicationManager/launch "{\"id\":\"$APP\"}" 2>/dev/null |
		grep -q '"returnValue" *: *true'
}

# was the latest LG Home launch asked for by Custom Home (hold Home, or its LG Home tile)?
lg_home_wanted() {
	tail -n 3000 "$MESSAGES" 2>/dev/null | grep 'NL_APP_LAUNCH_BEGIN' |
		grep '"app_id":"com.webos.app.home"' | tail -n 1 | grep -q "\"caller_id\":\"$APP\""
}

# after a power-on: give LG up to WINDOW seconds to show its Home, and swap ours in
# $1 = boot: after a real boot, replace whatever LG started on (with Live TV locked it falls back
# to HDMI 1). On wakes from standby, only LG Home and Live TV are replaced, so a console that
# turned the TV on keeps it.
take_over() {
	mode=${1:-wake}
	end=$(( $(date +%s) + WINDOW ))
	launched=0
	while [ "$(date +%s)" -lt "$end" ]; do
		fg=$(foreground)
		case "$fg" in
			"$LG_HOME"|"$LIVE_TV")
				log "$fg in front, opening $APP"
				launch_home || { log "couldn't open $APP"; return; }
				# keep an eye out for a few seconds in case LG Home comes back over it
				[ "$launched" = 1 ] || end=$(( $(date +%s) + 8 ))
				launched=1 ;;
			"$APP")
				[ "$launched" = 1 ] || { log "$APP already in front"; return; } ;;
			"")
				: ;; # nothing in front yet, keep waiting
			*)
				if [ "$mode" = boot ] && [ "$launched" = 0 ]; then
					log "booted to $fg, opening $APP"
					launch_home || { log "couldn't open $APP"; return; }
					end=$(( $(date +%s) + 8 ))
					launched=1
				else
					log "woke to $fg, leaving it alone"; return
				fi ;;
		esac
		sleep 2
	done
}

run() {
	echo $$ > "$PIDFILE"
	bootmode=${1:-wake}
	log "started ($bootmode)"
	# wait for the app manager after a real boot
	i=0
	until luna-send -n 1 luna://com.webos.applicationManager/getForegroundAppInfo '{}' 2>/dev/null | grep -q '"returnValue" *: *true'; do
		i=$((i + 1)); [ "$i" -gt 90 ] && { log "app manager never came up"; break; }
		sleep 2
	done
	prev=""
	allowed=0
	# check the power state every second (luna-send's subscription output can sit in a
	# buffer when piped, so a plain poll is more dependable)
	while true; do
		state=$(luna-send -w 3000 -n 1 luna://com.webos.service.tvpower/power/getPowerState '{}' 2>/dev/null |
			sed -n 's/.*"state" *: *"\([^"]*\)".*/\1/p')
		if [ -n "$state" ]; then
			if [ "$state" = Active ] && [ "$prev" != Active ]; then
				log "power on"
				take_over "$bootmode"
				bootmode=wake
			fi
			[ "$state" != "$prev" ] && [ "$state" != Active ] && log "power: $state"
			prev=$state
			# any other time LG Home turns up (such as after backing out of an app), swap it,
			# unless Custom Home opened it on purpose
			if [ "$state" = Active ]; then
				if [ "$(foreground)" = "$LG_HOME" ]; then
					if [ "$allowed" = 0 ]; then
						if lg_home_wanted; then
							log "LG Home opened from Custom Home, leaving it"
							allowed=1
						else
							log "LG Home in front, opening $APP"
							if launch_home; then sleep 2
							else
								# don't hammer LG every few seconds if Custom Home can't open (WATCH-2)
								log "couldn't open $APP, trying again in 30 seconds"
								sleep 30
							fi
						fi
					fi
				else
					allowed=0
				fi
			fi
		fi
		sleep 1
	done
}

running() { [ -f "$PIDFILE" ] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; }

case "${1:-}" in
	run)
		running && exit 0
		run "${2:-wake}" ;;
	install)
		mkdir -p "$DIR" "$(dirname "$HOOK")"
		[ "$(readlink -f "$0")" = "$SELF" ] || cp "$0" "$SELF"
		chmod 755 "$SELF"
		cat > "$HOOK" <<EOF
#!/bin/sh
# start Custom Home's power-on watcher (remove with: sh $SELF remove)
[ -x $SELF ] && ( $SELF run boot </dev/null >/dev/null 2>&1 & )
EOF
		chmod 755 "$HOOK"
		running || ( "$SELF" run </dev/null >/dev/null 2>&1 & )
		sleep 1
		echo "Installed. It starts at every boot and is running now."
		echo "Test: put the TV in standby, wait 10 seconds, turn it back on." ;;
	remove)
		if running; then
			pid=$(cat "$PIDFILE")
			pkill -P "$pid" 2>/dev/null
			kill "$pid" 2>/dev/null
		fi
		rm -f "$HOOK" "$SELF" "$PIDFILE"
		echo "Removed. LG Home is back to showing at power-on." ;;
	status)
		if running; then echo "running (pid $(cat "$PIDFILE"))"; else echo "not running"; fi
		[ -f "$HOOK" ] && echo "starts at boot: yes" || echo "starts at boot: no"
		[ -f "$LOG" ] && { echo "--- log"; tail -n 20 "$LOG"; } ;;
	*)
		echo "usage: $0 install | remove | status"; exit 1 ;;
esac
