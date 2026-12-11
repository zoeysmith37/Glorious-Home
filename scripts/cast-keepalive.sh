#!/bin/sh
# Keep LG's Chromecast built-in running, with LG's servers still blocked.
#
#   sh cast-keepalive.sh install   copy into place, start at every boot, start now
#   sh cast-keepalive.sh remove    stop it and remove it
#   sh cast-keepalive.sh status    show whether it's running, the Cast core's state and the log
#
# With lgtvsdp.com blocked, LG's provisioning never starts the Cast core, and the TV also
# stops it when memory runs low. This checks every INTERVAL seconds while the TV is on
# and starts the core whenever it's stopped.

INTERVAL=30
DIR=/var/lib/cast-keepalive
SELF="$DIR/cast-keepalive.sh"
HOOK=/var/lib/webosbrew/init.d/55-cast-keepalive
PIDFILE=/tmp/cast-keepalive.pid
LOG=/tmp/cast-keepalive.log
CORE=luna://com.webos.chromecast.core

log() {
	echo "$(date '+%d %b %H:%M:%S') $*" >> "$LOG"
	# keep the log small
	if [ "$(wc -l < "$LOG")" -gt 300 ]; then tail -n 150 "$LOG" > "$LOG.tmp" && mv "$LOG.tmp" "$LOG"; fi
	return 0
}

core_status() {
	luna-send -w 5000 -n 1 "$CORE/getCoreStatus" '{}' 2>/dev/null |
		sed -n 's/.*"status" *: *"\([^"]*\)".*/\1/p'
}

power_state() {
	luna-send -w 5000 -n 1 luna://com.webos.service.tvpower/power/getPowerState '{}' 2>/dev/null |
		sed -n 's/.*"state" *: *"\([^"]*\)".*/\1/p'
}

# on unless the TV clearly says otherwise; an unreadable state counts as on
tv_on() {
	case "$1" in
		*Standby*|*Suspend*|*"Screen Off"*|*"Power Off"*|*Off*) return 1 ;;
		*) return 0 ;;
	esac
}

run() {
	echo $$ > "$PIDFILE"
	log "started"
	# give LG's services time to come up after a real boot
	i=0
	until [ -n "$(core_status)" ]; do
		i=$((i + 1)); [ "$i" -gt 60 ] && { log "Cast core service not answering yet, carrying on"; break; }
		sleep 5
	done
	log "core service answering: $(core_status)"
	fails=0
	last=""
	while true; do
		pw=$(power_state)
		if [ "$pw" != "$last" ]; then log "power: ${pw:-unknown}"; last=$pw; fi
		if tv_on "$pw"; then
			st=$(core_status)
			case "$st" in
				Started)
					fails=0 ;;
				*)
					if luna-send -w 10000 -n 1 "$CORE/start" '{}' 2>/dev/null | grep -q '"returnValue" *: *true'; then
						log "core was ${st:-not answering}, started it"
						fails=0
					else
						fails=$((fails + 1))
						log "core was ${st:-not answering}, start failed ($fails in a row)"
					fi ;;
			esac
		fi
		# back off if starting keeps failing, so it doesn't hammer the TV
		if [ "$fails" -ge 5 ]; then sleep 300; else sleep "$INTERVAL"; fi
	done
}

running() { [ -f "$PIDFILE" ] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; }

case "${1:-}" in
	run)
		running && exit 0
		run ;;
	install)
		mkdir -p "$DIR" "$(dirname "$HOOK")"
		[ "$(readlink -f "$0")" = "$SELF" ] || cp "$0" "$SELF"
		chmod 755 "$SELF"
		cat > "$HOOK" <<EOF
#!/bin/sh
# keep Chromecast built-in running (remove with: sh $SELF remove)
[ -x $SELF ] && ( $SELF run </dev/null >/dev/null 2>&1 & )
EOF
		chmod 755 "$HOOK"
		running || ( "$SELF" run </dev/null >/dev/null 2>&1 & )
		sleep 1
		echo "Installed. It starts at every boot and is running now." ;;
	remove)
		running && kill "$(cat "$PIDFILE")" 2>/dev/null
		rm -f "$HOOK" "$SELF" "$PIDFILE"
		echo "Removed. The Cast core is left as it is; LG's own handling takes over again." ;;
	status)
		if running; then echo "watchdog: running (pid $(cat "$PIDFILE"))"; else echo "watchdog: not running"; fi
		[ -f "$HOOK" ] && echo "starts at boot: yes" || echo "starts at boot: no"
		echo "Cast core: $(core_status)"
		[ -f "$LOG" ] && { echo "--- log"; tail -n 20 "$LOG"; } ;;
	*)
		echo "usage: $0 install | remove | status"; exit 1 ;;
esac
