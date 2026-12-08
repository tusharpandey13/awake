#!/bin/bash
# Exercises awake against stubs in a throwaway HOME; never touches real pmset/sudo/sysadminctl/defaults.
REPO=$(cd "$(dirname "$0")/.." && pwd)
A=$REPO/awake.sh
T=$(mktemp -d); export HOME=$T/home; S=$T/stub; mkdir -p "$HOME" "$S"; export ST=$T/state; mkdir -p "$ST"
# cleanup signals only pids this run recorded (stub caffeinates in $ST/cafpids, the session supervisor), never by name
cleanup() {
  local p
  for p in $(cat "$ST/cafpids" 2>/dev/null) $(cat "$HOME/.awake.pid" 2>/dev/null); do
    ps -o command= -p "$p" 2>/dev/null | grep -qE '^caffeinate|awake(\.sh)? _run' && kill "$p" 2>/dev/null
  done
  [ -n "$KEEP" ] && echo "kept $T" || rm -rf "$T"
}
trap cleanup EXIT
echo 0 > "$ST/sd"; echo "screenLock delay is 300 seconds" > "$ST/lock"
cat > "$S/pmset" <<'E'
#!/bin/bash
case "$*" in
  "-g batt") [ -f "$ST/batt" ] && echo "Now drawing from 'Battery Power'" || echo "Now drawing from 'AC Power'" ;;
  "-g") printf ' SleepDisabled\t\t%s\n' "$(cat "$ST/sd")" ;;
  "-a disablesleep "*) [ "$ROOT" = 1 ] || { echo "pmset: not root" >&2; exit 1; }; echo "$3" > "$ST/sd" ;;
  "-g assertions") ;;
esac
E
cat > "$S/sudo" <<'E'
#!/bin/bash
echo "sudo $*" >> "$ST/sudo.log"
[ -n "$AWAKE_CANARY" ] && echo "leaked env: $*" >> "$ST/leak.log"
[ -f "$ST/sudofail" ] && exit 1
bg=
while :; do case "$1" in -v) exit 0 ;; -n) shift ;; -k) [ -f "$ST/nopw" ] || exit 1; shift ;; -b) bg=1; shift ;; *) break ;; esac; done
export ROOT=1
if [ -n "$bg" ]; then "$@" & exit 0; else exec "$@"; fi
E
cat > "$S/sysadminctl" <<'E'
#!/bin/bash
echo "sysadminctl $*" >> "$ST/calls.log"
[ "$2" != status ] && [ -f "$ST/goodpw" ] && [ "$(cat)" != "$(cat "$ST/goodpw")" ] && exit 1   # wrong login password
case "$2" in status) cat "$ST/lock" ;; off) echo "screenLock is off" > "$ST/lock" ;; *) echo "screenLock delay is $2 seconds" > "$ST/lock" ;; esac
E
cat > "$S/defaults" <<'E'
#!/bin/bash
echo "defaults $*" >> "$ST/calls.log"
case "$3" in read) cat "$ST/ss" 2>/dev/null || exit 1 ;; write) echo "$7" > "$ST/ss" ;; delete) rm -f "$ST/ss" ;; esac
E
printf '#!/bin/bash\necho "security $*" >> "$ST/calls.log"\n[ "$1" = find-generic-password ] && [ -f "$ST/kc" ] && exec cat "$ST/kc"\nexit 1\n' > "$S/security"
printf '#!/bin/bash\n[ "$1" = -cf ] && grep -q "NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1$" "$2"\n' > "$S/visudo"
export AWAKE_SUDOERS=$T/sudoers.awake
export AWAKE_CANARY=1   # stands for __CF_USER_TEXT_ENCODING & co: must not reach sudo pmset
export AWAKE_SUDO_ENV="PATH=$S:$PATH ST=$ST HOME=$HOME"   # awake runs sudo under env -i
cat > "$S/caffeinate" <<'E'
#!/bin/bash
# stub: logs argv, lives -t seconds (default 300), ends early when the -w pid exits; shows up in ps as "caffeinate ARGS"
echo "caffeinate $*" >> "$ST/caf.log"
echo "$$" >> "$ST/cafpids"
all="$*"; t=300; w=
while [ $# -gt 0 ]; do case "$1" in -t) t=$2; shift 2 ;; -w) w=$2; shift 2 ;; *) shift ;; esac; done
me=$$
[ -n "$w" ] && ( while kill -0 "$me" 2>/dev/null; do kill -0 "$w" 2>/dev/null || { kill "$me"; break; }; sleep 0.2; done ) </dev/null >/dev/null 2>&1 &
exec -a "caffeinate $all" /bin/sleep "$t"
E
cat > "$S/ioreg" <<'E'
#!/bin/bash
echo "  |   \"AppleClamshellState\" = $(cat "$ST/lid")"
E
echo No > "$ST/lid"
printf '#!/bin/bash\nexit 1\n' > "$S/swiftc"   # never build the real helper: it would change the real brightness
chmod +x "$S"/*; export PATH=$S:$PATH
printf '#!/bin/bash\necho "$1" >> "$ST/bright.log"\n' > "$HOME/.awake.bright"; chmod +x "$HOME/.awake.bright"

pass=0; fail=0
cafkids() { local k; for k in $(pgrep -P "$1"); do ps -o command= -p "$k" | grep -q "^caffeinate" && echo "$k"; done; }   # caffeinate children of pid $1
ok() { if eval "$2"; then echo "ok   $1"; pass=$((pass+1)); else echo "FAIL $1 [$2]"; fail=$((fail+1)); fi; }
sd() { cat "$ST/sd"; }
waitgone() { for _ in {1..20}; do [ -f "$HOME/.awake.disablesleep" ] || return 0; sleep .5; done; }
reset() { "$A" off --all --password pw >/dev/null 2>&1; rm -f "$ST/calls.log" "$ST/sudo.log" "$ST/sudofail" "$HOME/.awake.conf" "$ST/caf.log" "$ST/bright.log" "$ST/batt" "$ST/nopw" "$AWAKE_SUDOERS"; echo No > "$ST/lid"; echo "${1:-0}" > "$ST/sd"; }

"$A" status >/dev/null
ok "config created, all commented" '[ -f $HOME/.awake.conf ] && ! grep -qE "^[a-z]" $HOME/.awake.conf'

"$A" on 1 --password pw >/dev/null
ok "default: disablesleep set"     '[ "$(sd)" = 1 ]'
ok "default: state saved 0"        '[ "$(cat $HOME/.awake.disablesleep)" = 0 ]'
ok "default: lock off"             'grep -q off $ST/lock'
ok "awake.sh run directly: seen as on" '"$A" status | grep -q "awake: ON"'
ok "status shows SleepDisabled"    '"$A" status | grep -q "SleepDisabled: 1 (saved: 0)"'
ok "second on: already on"         '"$A" on 1 --password pw | grep -q "already on"'
"$A" off >/dev/null
ok "off: restored 0"               '[ "$(sd)" = 0 ]'
ok "off: state gone"               '[ ! -f $HOME/.awake.disablesleep ] && [ ! -f $HOME/.awake.pid ]'
ok "off: lock restored"            'grep -q "300 seconds" $ST/lock'

for f in --noroot --allowlidsleep; do
  reset; "$A" on 1 $f --password pw >/dev/null
  ok "$f: no sudo at all"          '[ ! -f $ST/sudo.log ]'
  ok "$f: disablesleep untouched"  '[ "$(sd)" = 0 ] && [ ! -f $HOME/.awake.disablesleep ]'
  ok "$f: lock still off"          'grep -q off $ST/lock'
  "$A" off >/dev/null
done

reset; "$A" on --password pw >/dev/null; pid=$(cat "$HOME/.awake.pid"); sleep 1
ok "default hours: no timeout"     'grep -q "^caffeinate -i -s$" $ST/caf.log'
kill $(cafkids "$pid"); sleep 2        # another agent kills the supervisor's caffeinate (by its recorded pid)
ok "caffeinate killed: awake survives" '"$A" status | grep -q "awake: ON" && [ "$(sd)" = 1 ] && grep -q off $ST/lock'
ok "caffeinate killed: restarted"  '[ $(grep -c . $ST/caf.log) = 2 ] && [ -n "$(cafkids "$pid")" ]'
"$A" off >/dev/null
ok "off after restart: restored"   '[ "$(sd)" = 0 ] && grep -q "300 seconds" $ST/lock && [ ! -f $HOME/.awake.pid ]'

reset; AWAKE_HOUR=6 "$A" on 1 --password pw >/dev/null; sleep 1
kill $(cafkids "$(cat $HOME/.awake.pid)"); sleep 1.5
ok "kill before deadline: restarted with time left" 'tail -1 $ST/caf.log | grep -qE -- "-t [1-4]$"'
waitgone    # timer expiry: supervisor exits, nobody at the keyboard
ok "timer expiry: guard restored"  '[ "$(sd)" = 0 ] && [ ! -f $HOME/.awake.disablesleep ]'
ok "timer expiry: lock restored"   'grep -q "300 seconds" $ST/lock'

reset; "$A" on 1 --password pw >/dev/null; pid=$(cat "$HOME/.awake.pid"); kids=$(cafkids "$pid")
kill -9 "$pid"; kill $kids; waitgone
ok "supervisor SIGKILL: guard restored" '[ "$(sd)" = 0 ]'
ok "supervisor SIGKILL: lock left for off" '[ -f $HOME/.awake.lockdelay ]'

reset 1; "$A" on 1 --password pw >/dev/null; "$A" off >/dev/null
ok "prior value 1 preserved"       '[ "$(sd)" = 1 ]'

reset; touch "$ST/sudofail"; "$A" on 1 --password pw >/dev/null 2>&1; rc=$?
ok "sudo fail: exit 1"             '[ $rc = 1 ]'
ok "sudo fail: nothing changed"    'grep -q "300 seconds" $ST/lock && [ ! -f $HOME/.awake.ssidle ] && [ ! -f $HOME/.awake.lockdelay ] && [ ! -f $HOME/.awake.pid ]'

reset; echo 1 > "$ST/sd"; echo 0 > "$HOME/.awake.disablesleep"
"$A" off >/dev/null              # reboot: stale state, no guard
ok "stale state: off restores"     '[ "$(sd)" = 0 ] && [ ! -f $HOME/.awake.disablesleep ]'

reset; echo "disablesleep=0" > "$HOME/.awake.conf"; "$A" on 1 --password pw >/dev/null
ok "config disablesleep=0"         '[ ! -f $ST/sudo.log ] && [ "$(sd)" = 0 ]'
"$A" off >/dev/null

reset; printf 'hours=3\ndisplay=1\nlock=0\nsaver=0\n' > "$HOME/.awake.conf"; rm -f "$ST/ss"
"$A" on --noroot </dev/null >/dev/null; sleep 1
ok "config lock=0: no pw, untouched" 'grep -q "300 seconds" $ST/lock && [ ! -f $HOME/.awake.lockdelay ]'
ok "config saver=0: untouched"     '[ ! -f $ST/ss ] && [ ! -f $HOME/.awake.ssidle ]'
ok "config hours/display applied"  'grep -q -- "-d -t 10800" $ST/caf.log'
"$A" off >/dev/null

reset; echo "hours=3" > "$HOME/.awake.conf"; "$A" on 2 --noroot --password pw >/dev/null; sleep 1
ok "flag HOURS beats config"       'grep -q -- "-t 7200" $ST/caf.log'
"$A" off >/dev/null

reset; touch "$ST/nopw"; "$A" on 1 --password pw >/dev/null
ok "sudoers rule: no sudo -v, no root guard" '! grep -qE "sudo (-v|.*-b)" $ST/sudo.log && [ "$(sd)" = 1 ]'
"$A" off >/dev/null
ok "sudoers rule: guard as you restores" '[ "$(sd)" = 0 ] && [ ! -f $HOME/.awake.disablesleep ]'
reset; out=$("$A" on 1 --password pw 2>&1); "$A" off >/dev/null
ok "first sudo: rule installed, mode 440" '[ "$(stat -c %a $AWAKE_SUDOERS 2>/dev/null || stat -f %Lp $AWAKE_SUDOERS)" = 440 ] && grep -q NOPASSWD $AWAKE_SUDOERS && echo "$out" | grep -q "installed $AWAKE_SUDOERS"'
ok "on prints 2 lines (install + on)" '[ $(grep -c . <<<"$out") = 2 ] && echo "$out" | tail -1 | grep -qx "awake on for 1h"'
reset; echo sudoers=0 > "$HOME/.awake.conf"; "$A" on 1 --password pw >/dev/null; "$A" off >/dev/null
ok "config sudoers=0: not installed" '[ ! -e $AWAKE_SUDOERS ]'
reset; rm -f "$ST/calls.log"; "$A" on 1 <<<pw >/dev/null; "$A" off --password pw >/dev/null
ok "typed password saved to keychain" 'grep -q "^security add-generic-password -U -s awake -a $USER -w pw$" $ST/calls.log'
reset; echo old > "$ST/kc"; echo new > "$ST/goodpw"; rm -f "$ST/calls.log"; out=$("$A" on 1 <<<new 2>&1)
ok "stale keychain pw: asks again, saves new" 'echo "$out" | grep -q "keychain password rejected" && grep -q off $ST/lock && grep -q "add-generic-password .* -w new$" $ST/calls.log'
"$A" off >/dev/null
rm -f "$ST/kc" "$ST/goodpw"
reset; rm -f "$ST/calls.log"; "$A" on 1 --password pw >/dev/null; "$A" off >/dev/null
ok "--password: not saved"          '! grep -q add-generic $ST/calls.log'
ok "pmset via sudo gets no inherited env" '! grep -qE "^leaked env: (-k )?(-n )?pmset" $ST/leak.log 2>/dev/null && grep -q "sudo -n pmset -a disablesleep 1" $ST/sudo.log' 
ok "sudoers rule printed"          '"$A" sudoers | grep -q "NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1"'

reset; touch "$ST/batt"; SECONDS=0; out=$("$A" on 1 --password pw 2>&1)
ok "battery: one-line warning"     'echo "$out" | grep -q "ON BATTERY" && [ $(grep -c BATTERY <<<"$out") = 1 ] && ! grep -q "Ctrl-C" <<<"$out"'
ok "battery: no pause"             '[ $SECONDS -lt 2 ]'
"$A" off >/dev/null

reset; "$A" on 1 --noroot --password pw >/dev/null; sleep 1
ok "lid open at start: untouched"  '[ ! -f $ST/bright.log ]'
echo Yes > "$ST/lid"; sleep 3
ok "lid close: brightness 0"       '[ "$(tail -1 $ST/bright.log)" = 0 ]'
echo No > "$ST/lid"; sleep 3
ok "lid open: brightness 0.5"      '[ "$(tail -1 $ST/bright.log)" = 0.5 ]'
echo Yes > "$ST/lid"; sleep 3; "$A" off >/dev/null; sleep 3
ok "off with lid closed: back to 0.5" '[ "$(tail -1 $ST/bright.log)" = 0.5 ]'

reset; echo dimlid=0 > "$HOME/.awake.conf"; "$A" on 1 --noroot --password pw >/dev/null; echo Yes > "$ST/lid"; sleep 3
ok "config dimlid=0: untouched"    '[ ! -f $ST/bright.log ]'
"$A" off >/dev/null

reset; make -s -C "$REPO" install BINDIR="$T/bin" >/dev/null
ok "make install: symlink"         '[ -L $T/bin/awake ]'
"$T/bin/awake" on 1 --password pw >/dev/null
ok "installed name: seen as on"    '"$T/bin/awake" status | grep -q "awake: ON"'
"$T/bin/awake" off >/dev/null
make -s -C "$REPO" uninstall BINDIR="$T/bin"
ok "make uninstall: removed"       '[ ! -e $T/bin/awake ]'

# ---- holds (SPEC-awake-hold.md); T-n = the spec's test list, H-n / 4.n = its rules
ok "T10/4.2 static: no pkill/killall command anywhere" '! grep -nE "^[[:space:]]*(pkill|killall)([[:space:]]|$)" "$A"'
hcode=$(sed -n '/^# --- holds begin/,/^# --- holds end/p' "$A" | grep -vE '^[[:space:]]*#' | sed 's/ #.*//')
ok "T10/4.2 static: hold code has no pkill/killall/pgrep" '! echo "$hcode" | grep -qE "pkill|killall|pgrep"'
ok "4.5 static: hold code has no sudo/sysadminctl/security/defaults/getpw/read" '! echo "$hcode" | grep -qwE "sudo|sysadminctl|security|defaults|getpw|read"'
live() { ps -o command= -p "$1" 2>/dev/null | grep -q '^caffeinate'; }
livecaf() { local n=0 p; for p in $(cat "$ST/cafpids" 2>/dev/null); do live "$p" && n=$((n+1)); done; echo $n; }
hpid() { sed -n 's/.*"pid":\([0-9]*\).*/\1/p' "$HOME/.awake.holds/$1.json"; }
holdfiles() { ls "$HOME/.awake.holds/"*.json 2>/dev/null | wc -l | tr -d ' '; }
nocalls() { [ ! -f "$ST/calls.log" ] && [ ! -f "$ST/sudo.log" ]; }

reset; rm -f "$ST/cafpids"
out=$("$A" hold --for 2s --owner a)
ok "T1 hold prints until + pid"       'echo "$out" | grep -qE "^hold a until [0-9-]+ [0-9:]+ \(pid [0-9]+\)$"'
ok "T1 one caffeinate with -i -s -t 2" '[ "$(cat $ST/caf.log)" = "caffeinate -i -s -t 2" ] && [ "$(livecaf)" = 1 ]'
ok "T1 holds lists a"                 '"$A" holds | grep -q "^a  until .*  left [0-9]*s  pid $(hpid a)$"'
sleep 3.5
ok "T1 after expiry: holds empty, no process" '[ -z "$("$A" holds)" ] && [ "$(livecaf)" = 0 ] && [ "$(holdfiles)" = 0 ]'
ok "4.4 expired hold cleaned from state" '[ ! -e $HOME/.awake.holds/a.json ]'
ok "4.6 log has start and prune"      'grep -q "hold: start a 2s" $HOME/.awake.log && grep -q "hold: pruned a" $HOME/.awake.log'

reset; rm -f "$ST/cafpids"
"$A" hold --for 60s --owner a >/dev/null; p1=$(hpid a)
"$A" hold --for 5m --owner a >/dev/null; p2=$(hpid a)
ok "T2/4.3 renew: one live caffeinate, new pid" '[ "$p1" != "$p2" ] && ! live $p1 && live $p2 && [ "$(livecaf)" = 1 ] && [ "$(holdfiles)" = 1 ]'
ok "T2/4.3 renew: new started before old died" '[ "$(grep -c . $ST/caf.log)" = 2 ] && [ "$(sed -n 1p $ST/cafpids)" = $p1 ] && [ "$(sed -n 2p $ST/cafpids)" = $p2 ]'
"$A" hold --for 10s --owner a >/dev/null
ok "T2 renew may shorten"             'grep -q "hold a" <<<"$("$A" holds | sed s/^a/hold\ a/)" && "$A" holds --json | python3 -I -c "import json,sys,time; h=json.load(sys.stdin)[0]; assert h[\"until\"]-h[\"started\"]==10"'
ok "4.6 log has renew"                'grep -q "hold: renew a" $HOME/.awake.log'

reset; rm -f "$ST/cafpids"
AWAKE_NOW=1700000000 "$A" hold --for 41m --owner a >/dev/null; "$A" hold --for 5m --owner b:1 --display >/dev/null
caffeinate -i -s -t 300 & other=$!; pa=$(hpid a); pb=$(hpid b%3A1)
ok "T3 name with : stored encoded"    '[ -f $HOME/.awake.holds/b%3A1.json ] && [ "$(holdfiles)" = 2 ]'
ok "--display adds -d, listed"        'grep -q -- "-i -s -d -t 300" $ST/caf.log && "$A" holds | grep -q "^b:1 .*\[display\]"'
ok "holds shows left 41m (fake clock)" 'AWAKE_NOW=1700000000 "$A" holds | grep -q "^a .* left 41m "'
out=$("$A" release --owner a)
ok "T3 release a: only a dies"        '! live $pa && live $pb && live $other && [ "$out" = "released a" ] && [ ! -f $HOME/.awake.holds/a.json ]'
ok "T3 release idempotent"            '[ "$("$A" release --owner a)" = "no hold a" ] && "$A" release --owner a >/dev/null'
ok "4.6 log has release"              'grep -q "hold: released a" $HOME/.awake.log'
out=$("$A" release --all)
ok "T3 release --all"                 '! live $pb && live $other && [ "$out" = "released 1 hold" ] && [ "$(holdfiles)" = 0 ]'
kill $other

reset; rm -f "$ST/cafpids"
"$A" on 1 --password pw >/dev/null; sup=$(cat $HOME/.awake.pid)
sessfiles() { cat $HOME/.awake.pid $HOME/.awake.lockdelay $HOME/.awake.ssidle $HOME/.awake.disablesleep; ls $HOME | grep awake | grep -v holds; }
before=$(sessfiles); sc=$(cafkids $sup)
"$A" hold --for 5m --owner a >/dev/null; mid=$(sessfiles); "$A" release --owner a >/dev/null
ok "T4/H-1 hold+release: session files untouched" '[ "$before" = "$mid" ] && [ "$(sessfiles)" = "$before" ]'
ok "T4 session still ON, caffeinate alive, lock off" '"$A" status | head -1 | grep -q "awake: ON (pid $sup)" && live $sc && grep -q off $ST/lock && [ "$(sd)" = 1 ]'
"$A" hold --for 5m --owner a >/dev/null; "$A" hold --for 5m --owner b >/dev/null; pa=$(hpid a)
out=$("$A" off)
ok "T4/H-3 off: session restored in full" '[ "$(sd)" = 0 ] && grep -q "300 seconds" $ST/lock && [ ! -f $HOME/.awake.pid ] && [ ! -f $HOME/.awake.disablesleep ] && [ ! -f $HOME/.awake.lockdelay ]'
ok "T4/H-3 off: holds survive and are named" 'live $pa && [ "$(holdfiles)" = 2 ] && echo "$out" | grep -qF "2 holds still active (a, b); they end by themselves or with \`awake release --all\`"'
"$A" on 1 --password pw >/dev/null
ok "H-2/H-4 on with holds active works, holds untouched" '"$A" status | head -1 | grep -q "awake: ON" && live $pa && [ "$(holdfiles)" = 2 ]'
"$A" off --all >/dev/null
ok "T4 off --all: no holds left"      '[ "$(holdfiles)" = 0 ] && ! live $pa && [ "$(livecaf)" = 0 ] && [ "$(sd)" = 0 ]'
"$A" off >/dev/null
reset; "$A" on 1 --password pw >/dev/null; "$A" hold --for 1m --owner a >/dev/null; kill $(cafkids $(cat $HOME/.awake.pid)) ; sleep 2
ok "H-5 session caffeinate killed: hold still holds" '[ "$(livecaf)" -ge 1 ] && live $(hpid a)'
"$A" off --all >/dev/null

reset; rm -f "$ST/cafpids"; touch "$ST/sudofail"; rm -f "$ST/calls.log" "$ST/sudo.log"
"$A" hold --for 1m --owner a </dev/null >/dev/null 2>&1; r1=$?
"$A" holds </dev/null >/dev/null 2>&1; r2=$?; "$A" holds --json </dev/null >/dev/null 2>&1; r3=$?
"$A" status --json </dev/null >/dev/null 2>&1; r4=$?
ok "T5/4.5 hold, holds, status --json: rc 0, no sudo/sysadminctl/security/defaults" '[ $r1 = 0 ] && [ $r2 = 0 ] && [ $r3 = 0 ] && [ $r4 = 0 ] && nocalls'
"$A" release --owner a </dev/null >/dev/null 2>&1; r5=$?
ok "T5/4.5 release: rc 0, no calls"   '[ $r5 = 0 ] && nocalls'
"$A" status </dev/null >/dev/null 2>&1; r6=$?
ok "T5 plain status (existing lines): rc 0, no sudo, no security" '[ $r6 = 0 ] && [ ! -f $ST/sudo.log ] && ! grep -q "^security" $ST/calls.log'

reset; rm -f "$ST/cafpids"
sleep 30 & sp=$!; sst=$(ps -o lstart= -p $sp | sed 's/^ *//')
mkdir -p $HOME/.awake.holds
rec() { printf '{"owner":"%s","pid":%s,"pid_start":"%s","started":1,"until":9999999999,"display":false,"bound_pid":null}\n' "$1" "$2" "$3" > "$HOME/.awake.holds/$1.json"; }
rec x $sp "$sst"
"$A" release --owner x >/dev/null
ok "T6 record -> live non-caffeinate: not signalled, record dropped" 'kill -0 $sp && [ ! -f $HOME/.awake.holds/x.json ]'
rec x $sp "$sst"; "$A" holds >/dev/null
ok "T6 holds prunes it, process alive" '[ ! -f $HOME/.awake.holds/x.json ] && kill -0 $sp'
caffeinate -i -s -t 60 & cp=$!
rec y $cp "Mon Jan  1 00:00:00 2001"; "$A" release --all >/dev/null
ok "T6 caffeinate with different lstart: not signalled, pruned" 'live $cp && [ "$(holdfiles)" = 0 ]'
kill $sp $cp

reset; rm -f "$ST/cafpids"
sleep 2 & bp=$!
"$A" hold --for 60s --owner w --pid $bp >/dev/null
ok "T7 --pid passed as -w, listed bound" 'grep -q -- "-t 60 -w $bp" $ST/caf.log && "$A" holds | grep -q "\[pid-bound $bp\]"'
sleep 5
ok "T7 hold ends after bound pid exits" '[ -z "$("$A" holds)" ] && [ "$(livecaf)" = 0 ]'
"$A" hold --for 60s --owner w --pid 999999 >/dev/null 2>&1; rc=$?
ok "--pid not running: exit 2"        '[ $rc = 2 ]'

reset; rm -f "$ST/cafpids"; : > "$ST/caf.log"
bad=0
for args in "--for 1m --owner a/b" "--for 1m --owner a@b" "--for 1m --owner" "--for 1m --owner $(printf 'x%.0s' {1..65})" "--for 1m" "--owner a" "--for 13h --owner a" "--for 0 --owner a" "--for 5x --owner a" "--for -5 --owner a" "--for 1m --owner a --bogus" "--for 1m --owner a --pid abc"; do
  "$A" hold $args >/dev/null 2>&1; [ $? = 2 ] || { bad=1; echo "  rc!=2 for: $args"; }
done
"$A" hold --for 1m --owner "a b" >/dev/null 2>&1; [ $? = 2 ] || bad=1
"$A" hold --for 1m --owner "" >/dev/null 2>&1; [ $? = 2 ] || bad=1
"$A" release --owner "a b" >/dev/null 2>&1; [ $? = 2 ] || bad=1
"$A" release >/dev/null 2>&1; [ $? = 2 ] || bad=1
"$A" release --all --owner a >/dev/null 2>&1; [ $? = 2 ] || bad=1
ok "T8 validation: all bad input exits 2" '[ $bad = 0 ]'
ok "T8 nothing started"               '[ ! -s $ST/caf.log ] && [ "$(holdfiles)" = 0 ]'
ok "T8 12h accepted at default hold_max" '"$A" hold --for 12h --owner a >/dev/null && "$A" release --all >/dev/null'
echo hold_max=1h > "$HOME/.awake.conf"
"$A" hold --for 2h --owner a >/dev/null 2>&1; rc=$?
ok "hold_max from config: 2h refused (exit 2), 1h ok" '[ $rc = 2 ] && "$A" hold --for 1h --owner a >/dev/null'
ok "duration forms 90s 45m 2h plain seconds" '"$A" hold --for 90s --owner a | grep -q "^hold a" && "$A" hold --for 45m --owner a >/dev/null && "$A" hold --for 120 --owner a >/dev/null && tail -1 $ST/caf.log | grep -q -- "-t 120$"'
"$A" release --all >/dev/null

reset; rm -f "$ST/cafpids"
for i in 1 2 3 4 5 6 7 8 9 10; do "$A" hold --for 60s --owner a >/dev/null 2>&1 & done; wait
ok "T9 10 parallel renewals: exactly one live caffeinate" '[ "$(livecaf)" = 1 ] && [ "$(holdfiles)" = 1 ] && live $(hpid a)'
"$A" release --all >/dev/null

reset; rm -f "$ST/cafpids"
ok "T11 status first line unchanged (off)" '[ "$("$A" status | head -1)" = "awake: off" ]'
"$A" hold --for 5m --owner a --pid $$ >/dev/null
ok "T11 status: first line still session, then holds: N + lines" '[ "$("$A" status | head -1)" = "awake: off" ] && "$A" status | grep -q "^holds: 1$" && "$A" status | grep -q "^a  until "'
ok "T11 status --json parses, shape" '"$A" status --json | python3 -I -c "import json,sys; d=json.load(sys.stdin); assert d[\"session\"]==dict(on=False,pid=None); assert d[\"holds\"][0][\"owner\"]==\"a\" and d[\"holds\"][0][\"bound_pid\"]==$$ and d[\"holds\"][0][\"display\"] is False"'
ok "T11 holds --json parses, keys" '"$A" holds --json | python3 -I -c "import json,sys; d=json.load(sys.stdin); assert sorted(d[0])==sorted([\"owner\",\"until\",\"pid\",\"started\",\"display\",\"bound_pid\"])"'
"$A" release --all >/dev/null
ok "T11 holds --json empty is []"     '[ "$("$A" holds --json)" = "[]" ] && "$A" status | grep -q "^holds: 0$"'
"$A" on 1 --password pw >/dev/null
ok "T11 status --json session on"     '"$A" status --json | python3 -I -c "import json,sys; d=json.load(sys.stdin); assert d[\"session\"][\"on\"] is True and d[\"session\"][\"pid\"]==$(cat $HOME/.awake.pid)"'
"$A" off >/dev/null
ok "usage: unknown holds arg exit 2"  '"$A" holds --bogus >/dev/null 2>&1; [ $? = 2 ]'
ok "internal _h refuses arbitrary commands" '"$A" _h echo hi >/dev/null 2>&1; [ $? = 2 ]'

reset; rm -f "$ST/cafpids"

echo "--- pass=$pass fail=$fail"
exit $fail
