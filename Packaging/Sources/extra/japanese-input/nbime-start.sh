#!/bin/sh
# Starts the NBInputMethod engine servers of the current user (NEXTSPACE-J).
#   nbime-start.sh [ENGINE...]       start these (default: the one chosen
#                                    in the settings), if not running
#   nbime-start.sh restart [ENGINE...]  stop all, start these (or the chosen)
#   nbime-start.sh only ENGINE        start it, stop the other (the tray,
#                                     when the engine is switched)
#   nbime-start.sh stop
# Only the engine in use runs: the other starts when it's chosen (the IME
# runs this script when it can't reach a server). Each server runs under
# a small loop that starts it again 2 s after it dies.
# Engines: mozc (nbime-mozc, Mozc 3.33) and mozlumi (nbime-mozlumi).
# The programs: where this script is (/usr/lib/nbime/bin from the
# package, ~/Library/NBIME/bin from a build).
N=$(cd "$(dirname "$0")/.." && pwd)
SOCK=/tmp/nbime-$(id -u)
LOGS=$HOME/Library/Logs
mkdir -p "$SOCK" "$LOGS" && chmod 700 "$SOCK"
ENGINES="mozc mozlumi"

pidof_engine() { [ -r "$SOCK/$1.pid" ] && cat "$SOCK/$1.pid"; }
supervised() { p=$(pidof_engine "$1") && [ -n "$p" ] && kill -0 "$p" 2>/dev/null; }
alive() {
	[ -S "$SOCK/$1.sock" ] && python3 -c '
import socket, sys
s = socket.socket(socket.AF_UNIX); s.settimeout(2); s.connect(sys.argv[1])
s.sendall(b"PING\n"); sys.exit(0 if s.recv(64).startswith(b"OK") else 1)' \
	    "$SOCK/$1.sock" 2>/dev/null
}

stop() {
	for e in ${1:-$ENGINES}; do
		if supervised $e; then
			# The loop's process group: the loop and its server.
			kill -- "-$(pidof_engine $e)" 2>/dev/null || kill "$(pidof_engine $e)"
		fi
		rm -f "$SOCK/$e.pid"
	done
	for e in ${1:-$ENGINES}; do
		pkill -U "$(id -u)" -x "nbime-$e"
	done
	sleep 1
}

start() {
	e=$1
	prog=$N/bin/nbime-$e
	[ -x "$prog" ] || { echo "$e: not installed"; return; }
	if supervised $e || alive $e; then
		echo "$e: running"
		return
	fi
	setsid sh -c 'echo $$ > "$1/$2.pid"; while :; do "$3" --engine_name="$2"; sleep 2; done' \
	    nbime-loop "$SOCK" "$e" "$prog" >>"$LOGS/NBIME-$e.log" 2>&1 </dev/null &
	echo "$e: started"
}

# One string setting (XML or old-style plist, as GNUstep wrote it).
setting() {
	f=$HOME/Library/Preferences/org.nextbsd.NBInputMethod.plist
	[ -r "$f" ] && tr -d '\n' < "$f" |
	    grep -o "$1</key> *<string>[A-Za-z0-9]*\|$1 = \"*[A-Za-z0-9]*" |
	    head -1 | grep -o '[A-Za-z0-9]*$'
}

case $1 in
stop)	stop; exit 0 ;;
restart) stop; shift ;;
only)	shift
	for e in $ENGINES; do [ "$e" = "$1" ] || stop $e; done ;;
esac

if [ $# -eq 0 ]; then
	e=$(setting Engine)
	case $e in mozc|mozlumi) ;; *) e=mozc ;; esac
	set -- $e
fi
for e in "$@"; do
	case " $ENGINES " in *" $e "*) start $e ;; *) echo "$e: unknown engine" ;; esac
done
