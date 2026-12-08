#!/bin/bash
# awake on [hours] [--display] [--noroot|--allowlidsleep] [--password PW] | off | setpw | status -- never sleep
# (even lid closed), never lock, no screen saver; display may still turn off per System Settings (unless --display)
# (default 0 = until `awake off`). `on` asks for your login password once (sysadminctl needs it to
# change the lock delay); the background supervisor keeps it in memory only and restores the old delay on exit.
# `on` also runs `sudo pmset -a disablesleep 1`; a guard started then restores it when the supervisor exits.
# `awake sudoers` prints a rule that makes that passwordless, so `on` never prompts.
PIDF=$HOME/.awake.pid
PREVF=$HOME/.awake.lockdelay   # lock delay to restore; exists only while lock is relaxed
SSF=$HOME/.awake.ssidle        # screen saver idleTime to restore (seconds or "unset"); exists only while saver is disabled
SLF=$HOME/.awake.disablesleep  # disablesleep value to restore (0 or 1); exists only while sleep is disabled
LOGF=$HOME/.awake.log
CONFF=$HOME/.awake.conf
BRIGHT=$HOME/.awake.bright     # brightness helper, built from brightness.swift on first use
SRCDIR=$(dirname "$(realpath "$0")")
help() { cat <<'EOT'
AWAKE(1)                      User Commands                      AWAKE(1)

NAME
    awake - keep the Mac from sleeping or locking, on demand

SYNOPSIS
    awake on [HOURS] [--display] [--noroot | --allowlidsleep] [--password PW]
    awake off [--password PW]
    awake off --all
    awake status [--json]
    awake hold --for DURATION --owner NAME [--pid PID] [--display]
    awake release --owner NAME | --all
    awake holds [--json]
    awake setpw
    awake sudoers
    awake --help | -h | help

DESCRIPTION
    While "on", the Mac will not go to sleep, even with the lid closed, the
    screen will not lock (no password needed on wake), and the screen saver
    will not start. By default the display is NOT held on: it still turns off
    on the normal System Settings timer (use --display to keep it on). "off"
    returns the Mac to its normal behaviour.

COMMANDS
    on [HOURS]
        Start. HOURS is optional; default 0 (see CONFIG), meaning no
        timeout (until `awake off`). Integers only. If already on, prints the
        pid and exits; a different HOURS is ignored (run `awake off` first).
    off
        Stop caffeinate, restore the saved screen-lock delay, screen saver
        idle time and disablesleep value, remove state.
        Also repairs a stale state left by a crash or reboot (see EDGE CASES).
    status
        Prints ON/off, the current screen-lock delay, the screen saver
        idleTime, SleepDisabled, and any assertion
        currently preventing idle system sleep (from any process, not only awake).
    setpw
        Store your login password in the login keychain (item "awake",
        account $USER). `security` prompts for it without echo. Rarely
        needed: a password typed at `on` is saved there once it works.
        Any process running as you can read it; remove with
        `security delete-generic-password -s awake`.
    sudoers
        Print a sudoers rule that lets you run exactly `pmset -a disablesleep
        0` and `... 1` as root without a password, so `on` never prompts
        (no Touch ID sheet). The first `on` that asks for sudo installs it
        itself (validated by visudo; config sudoers=0 turns that off). By hand:
          awake sudoers > /tmp/awake.sudoers &&
          sudo visudo -cf /tmp/awake.sudoers &&
          sudo install -m 440 -o root -g wheel /tmp/awake.sudoers /etc/sudoers.d/awake
        Remove: sudo rm /etc/sudoers.d/awake. Effect: any process running as
        you can toggle disablesleep (nothing else; no root shell).
    --help, -h, help
        This page. Accepted anywhere on the command line.

OPTIONS
    --display
        (on only) Also keep the display on (adds -d to caffeinate). Holding a
        display-sleep assertion is the most reliable way to prevent the screen
        saver: loginwindow skips the idle saver while display sleep is blocked
        ("PMNoDisplaySleepEnabled so do not launch screen saver"). Use it if
        the saver still starts with idleTime 0 alone.
    --noroot, --allowlidsleep
        (on only) Synonyms: do not run `sudo pmset -a disablesleep 1`. No sudo
        is used and closing the lid sleeps the Mac as usual.
    --password PW, --password=PW
        Use PW as the login password for this run. Visible in `ps` and shell
        history while it runs; prefer setpw or the prompt.

CONFIG
    ~/.awake.conf is sourced by bash on every run, and created on first run
    with every setting commented out. Command-line flags win over it.
        hours=0         default HOURS for `awake on` (0 = until off)
        display=0       1 = keep the display on, as --display
        disablesleep=1  0 = do not run pmset, as --noroot
        lock=1          0 = leave the screen lock alone; no login password
        saver=1         0 = leave the screen saver alone
        dimlid=1        0 = leave the built-in display brightness alone
                        (1: 0 when the lid closes, 50% when it opens)
        hold_max=12h    longest `awake hold --for` accepted
        sudoers=1       0 = do not install /etc/sudoers.d/awake at the first sudo

PASSWORD SOURCES (first match wins)
    1. --password flag
    2. keychain item "awake" (security find-generic-password -s awake)
    3. interactive prompt (no echo); saved to the keychain item once
       sysadminctl accepts it, so it is asked only once. A keychain
       password that stops working (password changed) prompts again.
    Needed on `on` (to disable the lock) and again to restore it if the
    background supervisor is gone when you run `off`.

DESIGN
    Three independent concerns, handled by these mechanisms:
    Sleep:   `caffeinate -i -s [-d] [-t SECONDS]`
             -i  prevents idle system sleep.
             -s  prevents system sleep, but only while on AC power.
             -d  only with --display: keeps the display on.
             Never -u (does not wake display).
    Lid:     `sudo pmset -a disablesleep 1`
             Also blocks lid-close sleep, on AC and battery. Restoring must
             work unattended when the timer expires. With the rule from
             `awake sudoers`, `on` starts a guard as you that polls the
             supervisor pid and runs `sudo -n pmset` when it is gone,
             whatever killed it. Without the rule, sudo is only used while
             you are here: `on` asks for sudo and starts the same guard as
             root (`sudo -b`). No password is kept either way.
             Every `sudo pmset` runs under `env -i`, so sudo passes none of
             your variables; an approval layer that exempts exactly these
             commands (sesame) then lets them through without asking.
    Lock:   `sysadminctl -screenLock off -password -`
             The lock is the "require password after screen saver / display
             off" delay. macOS only changes it if given the user's login
             password; root/sudo/Touch ID are not sufficient, which is why
             awake needs the password at all. `-password -` reads it from
             stdin, so it is not placed on argv (except via --password).
    Saver:   `defaults -currentHost write com.apple.screensaver idleTime -int 0`
             (0 = never). With no idleTime set, macOS starts the saver at
             display-sleep time, and loginwindow then raises its shield, so
             the session reads as locked (CGSSessionScreenIsLocked=1) even
             with the lock off. No password needed. The old value (or
             "unset") is restored exactly on exit.
    awake does not touch display-sleep settings.

HOW IT WORKS
    on:   unless the sudoers rule is installed, authenticate sudo (abort if
          that fails; nothing changed yet) and install the rule ->
          read password -> record current lock delay in ~/.awake.lockdelay
          -> set lock off -> verify the delay no longer reads as a number
          (else abort and discard the record) -> record screen saver
          idleTime (or "unset") in ~/.awake.ssidle -> set idleTime 0 ->
          set disablesleep 1, recording the old value in ~/.awake.disablesleep
          -> start a detached supervisor `awake _run HOURS [--display]` with
          the password on its stdin -> write supervisor pid to ~/.awake.pid
          -> start the guard on that pid.
    supervisor: runs caffeinate and owns the deadline. If caffeinate exits
          before the deadline (another process ran `killall caffeinate`),
          it starts a new one for the remaining time. When the deadline
          passes or the supervisor gets TERM/INT/HUP, it restores the saved
          idleTime and lock delay and deletes ~/.awake.pid. The password
          lives only in its memory.
    guard: you (sudoers rule) or root; when the supervisor pid is gone, restores disablesleep and
          deletes ~/.awake.disablesleep.
    off:  sends TERM to the supervisor, waits up to 10s for it and the guard
          to restore; if ~/.awake.ssidle, ~/.awake.disablesleep or
          ~/.awake.lockdelay still exists, restores it itself (idleTime needs
          no password; disablesleep asks via sudo).
    Start, stop and restores are logged with timestamps to ~/.awake.log.

HOLDS (FOR PROGRAMS)
    A hold keeps the Mac from idle-sleeping while a program runs. It needs no
    password, sudo or Keychain and never touches the session (lock, saver,
    disablesleep, ~/.awake.pid). One detached `caffeinate -i -s [-d] -t SECS
    [-w PID]` per hold, so it ends by itself; state in ~/.awake.holds/NAME.json.
    hold --for DURATION --owner NAME [--pid PID] [--display]
        DURATION: 90s, 45m, 2h or seconds; required; at most hold_max (config,
        default 12h). NAME: [A-Za-z0-9._:-]{1,64}. An existing NAME is
        renewed (new expiry = now + DURATION). --pid: also end when that
        process exits. --display: also keep the display on.
    release --owner NAME | --all     idempotent
    holds [--json]                   one line per hold; JSON: owner, until
                                     and started (epoch s), pid, display,
                                     bound_pid
    status [--json]                  first line unchanged, then `holds: N`
                                     and the hold lines; JSON: {"session":
                                     {"on","pid"}, "holds": [...]}
    off                              ends the session only; holds keep running
                                     (named in the output). off --all also
                                     releases every hold.
    A hold does not set disablesleep: closing the lid can sleep the Mac.
    Hold exit status: 0 ok; 1 caffeinate failed to start or state write
    failed; 2 usage. Only a recorded pid with a matching start time and a
    caffeinate command line is signalled; nothing is killed by name.

FILES
    ~/.awake.holds/      one NAME.json per hold, and .lock
    ~/.awake.pid         supervisor pid; present only while on
    ~/.awake.bright      brightness helper, compiled with swiftc from
                         brightness.swift next to the script on first `on`
    ~/.awake.lockdelay   lock delay to restore (seconds or "immediate");
                         present only while the lock is relaxed
    ~/.awake.ssidle      screen saver idleTime to restore (seconds or
                         "unset"); present only while the saver is disabled
    ~/.awake.disablesleep  disablesleep value to restore (0 or 1); present
                         only while sleep is disabled
    ~/.awake.conf        settings, see CONFIG
    ~/.awake.log         append-only log of start/stop/restore
    keychain item "awake"  optional stored login password

NUANCES
    - disablesleep keeps the Mac fully running with the lid closed, on battery
      too. In a bag it drains the battery and runs hot; use --noroot if the
      Mac may be carried while on.
    - With --noroot, "never sleep" is strongest on AC. On battery -s has no
      effect; only -i applies, which stops IDLE sleep but not lid-close,
      low-battery, or thermal sleep. Closing the lid generally sleeps the Mac
      regardless (clamshell mode needs AC plus an external display).
    - The old disablesleep value is restored, not 0: if it was already 1
      before `on`, it stays 1 after `off`.
    - The display turning off is intended (unless --display). On AC it
      follows System Settings > Battery/Lock Screen; check with
      `pmset -g custom` (displaysleep 0 = never turns off).
    - idleTime 0 takes effect without logout: loginwindow re-reads it each
      time it re-arms its idle timer (verified on macOS 26: log shows
      "idleTime: 0 ... targetUserIdle = 0.0"), so not instantly but within
      one idle period or on the next activity/display event.
      If the saver still appears, use --display (see OPTIONS).
    - While on, System Settings > Lock Screen shows the saver as "Never";
      changing it there while on is overwritten by the restore on exit.
    - Starting `on` while on battery prints a loud red banner, rings the
      terminal bell, and continues without pausing;
      `status` repeats the banner if it is still on while on battery. It
      does not block, and it does not alert if you unplug later.
    - Lid dimming (dimlid=1): the supervisor polls the lid every 2s and sets
      the built-in display to 0 when it closes, 50% when it opens (a fixed
      level, not the previous one). If awake ends with the lid closed it sets
      50% so the next open isn't black. Needs swiftc (Xcode Command Line
      Tools) once to build the helper; without it, dimming is skipped and
      logged.
    - While on, anyone with physical access can use the Mac once the display
      wakes. Do not leave it on unattended in public.
    - Other caffeinate processes or apps holding sleep assertions are
      untouched and keep working; `status` lists them.
    - The keychain item is readable by processes running as you once you
      click "Always Allow"; without it you get a Keychain dialog each time.
    - The "lock really changed" check is a heuristic: it fails only if
      sysadminctl still reports a numeric delay or "immediate".

EDGE CASES
    - Wrong password: on aborts, lock unchanged, no state kept.
    - Supervisor killed with SIGKILL, or reboot/power loss while on:
      caffeinate dies, but the lock stays OFF and ~/.awake.lockdelay remains.
      Run `awake off` (asks for the password) to restore it. Until then the
      Mac is unlocked. ~/.awake.ssidle likewise remains and the saver stays
      disabled; `awake off` restores it too (no password needed for that).
    - Reboot while on: the guard dies too and disablesleep stays 1 with
      ~/.awake.disablesleep remaining. Run `awake off` to restore it. `on
      --noroot` does not touch it, only warns.
    - sudo unavailable (no terminal, wrong password): `on` aborts before
      changing anything; use --noroot.
    - Stale ~/.awake.pid with a reused pid: the pid is only trusted if its
      command line contains "awake _run".
    - `on` after an unclean death keeps the ORIGINAL saved delay rather than
      recording the relaxed (off) state; same for the saved idleTime.
    - Wrong password on `on`: the saver is not touched (idleTime is only
      changed after the lock change is verified).
    - Password changed after storing it: restore/disable fails; re-run
      `awake setpw`.
    - Password containing a newline is unsupported.
    - Sleep forced by the system (critical battery, overheating, Apple menu
      > Sleep, power button) cannot be prevented.

EXIT STATUS
    0 success; 1 failed to disable the lock, or bad usage.

EXAMPLES
    awake setpw            # one-time
    awake on               # until `awake off`
    awake on 2             # 2 hours
    awake on 12 --display  # 12 hours, display kept on too
    awake on --noroot      # no sudo; lid close sleeps as usual
    awake status
    awake off

SEE ALSO
    caffeinate(8), pmset(1), sysadminctl(8), security(1), defaults(1)
EOT
}
on_battery() { pmset -g batt | head -1 | grep -q "Battery Power"; }
warn_battery() {   # $1 = 1 if disablesleep is (going to be) in effect; one line, the caller goes on
  local pct; pct=$(pmset -g batt | grep -oE '[0-9]+%' | head -1)
  printf '\033[1;97;41m ON BATTERY (%s) \033[0m %s\n' "${pct:-?}" \
    "$([ "$1" = 1 ] && echo 'lid close will not sleep: do not bag it' || echo 'drains the battery')"
} >&2
running() { [ -f "$PIDF" ] && ps -p "$(cat "$PIDF")" -o command= 2>/dev/null | grep -qE 'awake(\.sh)? _run'; }
# password: --password flag > keychain item "awake" (store with `awake setpw`) > prompt
# PWSRC says where it came from: a typed one that works is saved to the keychain (pwsave), so it is asked once.
getpw() {
  [ -n "$PW" ] && { PWSRC=${PWSRC:-flag}; return; }
  [ "$PWSRC" = stale ] || { PW=$(security find-generic-password -s awake -a "$USER" -w 2>/dev/null) && [ -n "$PW" ] && { PWSRC=keychain; return; }; }
  read -rsp "login password ($1; saved to keychain): " PW; echo; PWSRC=prompt
}
pwsave() {   # brief argv exposure only to processes running as you, which can read the item anyway
  [ "$PWSRC" = prompt ] || return 0
  security add-generic-password -U -s awake -a "$USER" -w "$PW" >/dev/null 2>&1 && alog "pw: saved to keychain item awake"
}
lockset() { sysadminctl -screenLock "$1" -password - <<<"$PW" 2>&1; }  # needs $PW
lockstate() { sysadminctl -screenLock status 2>&1; }
alog() { echo "$(date '+%F %T') [$$] $*" >> "$LOGF"; }
# screen saver idleTime: save once (keeps original after an unclean death), set 0 = never; restore exact prior state
ssread() { defaults -currentHost read com.apple.screensaver idleTime 2>/dev/null || echo unset; }
ssoff() {
  [ -f "$SSF" ] || ssread > "$SSF"
  defaults -currentHost write com.apple.screensaver idleTime -int 0
  alog "saver: idleTime $(cat "$SSF") -> $(ssread)"
}
ssrestore() {
  local prev; prev=$(cat "$SSF" 2>/dev/null) || return 0
  case "$prev" in unset|'') defaults -currentHost delete com.apple.screensaver idleTime 2>/dev/null ;;
    *) defaults -currentHost write com.apple.screensaver idleTime -int "$prev" ;; esac
  rm -f "$SSF"; alog "saver: restored idleTime to $prev (reads $(ssread))"
}
# pmset as root with an empty environment: sudo then passes nothing of yours (macOS keeps __CF_USER_TEXT_ENCODING,
# SSH_AUTH_SOCK, EDITOR...), so an approval layer that exempts the exact command (sesame) sees a plain run and does
# not ask. AWAKE_SUDO_ENV: tests only (stub PATH and state dir).
SUDOENV="PATH=/usr/bin:/bin:/usr/sbin:/sbin ${AWAKE_SUDO_ENV:-}"
pmsetroot() { env -i $SUDOENV sudo "$@"; }   # $SUDOENV unquoted: NAME=value words
sleepread() { pmset -g | awk '/SleepDisabled/ { print $2; f=1 } END { if (!f) print 0 }'; }
# needs a live sudo timestamp (sudo -v). Record only after success, keeping the original after an unclean death
sleepoff() {
  local prev; prev=$(cat "$SLF" 2>/dev/null) || prev=$(sleepread)
  pmsetroot -n pmset -a disablesleep 1 || return 1
  echo "$prev" > "$SLF"; alog "sleep: disablesleep $prev -> $(sleepread)"
}
# sudoers rule from `awake sudoers` installed? Rewrite the current value (a no-op) with -k, which ignores a
# cached sudo login, and -n. Not `sudo -l`: that only says the command is allowed, not that it needs no password.
nopw() { pmsetroot -k -n pmset -a disablesleep "$(sleepread)" >/dev/null 2>&1; }
sudoersrule() { echo "$USER ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1"; }
# sudo is fresh (sudo -v just ran): install the rule so later `on`/`off` never ask for sudo. visudo checks it first.
sudoersinstall() {
  local t; t=$(mktemp) || return 0; sudoersrule > "$t"
  if sudo -n visudo -cf "$t" >/dev/null 2>&1 && sudo -n install -m 440 "$t" "$SUDOERSF" 2>/dev/null; then
    echo "installed $SUDOERSF: awake will not ask for sudo again"; alog "sudoers: installed $SUDOERSF"
  else alog "sudoers: install failed"; fi
  rm -f "$t"
}
# guard: restores when pid $1 is gone. kill -0 not `running`: the pid has not exec'd `awake _run` yet.
# Runs as you if the sudoers rule allows pmset without a password, else as root (sudo -b) while sudo is fresh.
sleepguard() {
  local body='trap "" HUP
    while kill -0 "$1" 2>/dev/null; do sleep 2; done
    env -i $5 sudo -n pmset -a disablesleep "$2" && rm -f "$3" && echo "$(date "+%F %T") [$$] guard: restored disablesleep to $2" >> "$4"'
  local a=(awake-guard "$1" "$(cat "$SLF")" "$SLF" "$LOGF" "$SUDOENV")
  if [ "$NOPW" = 1 ]; then nohup /bin/sh -c "$body" "${a[@]}" </dev/null >/dev/null 2>&1 & disown
  else sudo -n -b /bin/sh -c "$body" "${a[@]}" </dev/null >/dev/null 2>&1; fi \
    || { echo "warning: sleep guard not started; disablesleep stays 1 until \`awake off\`" >&2; alog "sleep: guard failed"; }
}
sleeprestore() {   # interactive path for `off`, when the guard is gone
  local prev; prev=$(cat "$SLF" 2>/dev/null) || return 0
  if pmsetroot pmset -a disablesleep "$prev"; then rm -f "$SLF"; alog "sleep: restored disablesleep to $prev"
  else echo "failed to restore disablesleep to $prev; run \`awake off\` again" >&2; alog "sleep: restore failed"; fi
}
brightok() {   # (re)build the helper if missing or older than its source; needs swiftc (Xcode CLT)
  [ -x "$BRIGHT" ] && [ ! "$SRCDIR/brightness.swift" -nt "$BRIGHT" ] && return 0
  swiftc -O "$SRCDIR/brightness.swift" -o "$BRIGHT" 2>>"$LOGF" && return 0
  alog "lid: cannot build brightness helper, lid dimming off"; return 1
}
lidwatch() {   # $1 = supervisor pid. Built-in display to 0 when the lid closes, 0.5 when it opens
  local was=No now
  while kill -0 "$1" 2>/dev/null; do
    now=$(ioreg -r -k AppleClamshellState -d 1 | awk '/"AppleClamshellState"/ { print $NF; exit }')
    if [ -n "$now" ] && [ "$now" != "$was" ]; then
      if [ "$now" = Yes ]; then "$BRIGHT" 0 && alog "lid: closed, brightness 0"
      else "$BRIGHT" 0.5 && alog "lid: opened, brightness 0.5"; fi
      was=$now
    fi
    sleep 2
  done
  [ "$was" = Yes ] && "$BRIGHT" 0.5 && alog "lid: awake ended with lid closed, brightness 0.5"   # don't wake up to a black screen
}
restore() {   # saver first: needs no password, so it runs even if the lock restore fails
  ssrestore
  local prev; prev=$(cat "$PREVF" 2>/dev/null) || return 0
  lockset "${prev:-300}" >/dev/null; rm -f "$PREVF"; alog "lock: restored delay to ${prev:-300}"
}
# --- holds begin: a hold is one detached `caffeinate -i -s [-d] -t SECS [-w PID]`, recorded in ~/.awake.holds/NAME.json.
# Holds never read or touch the session files above (H-1). A process is signalled only if its recorded pid still has
# the recorded start time and a caffeinate command line; nothing is ever killed by name.
HOLDD=$HOME/.awake.holds; HLOCK=$HOLDD/.lock
hnow() { echo "${AWAKE_NOW:-$(date +%s)}"; }   # AWAKE_NOW: tests only (fake clock)
hdur() {   # 90s | 45m | 2h | 120 -> seconds
  local n=${1%[smh]} u
  case "$n" in ''|*[!0-9]*) return 1 ;; esac
  [ ${#n} -le 9 ] || return 1
  u=${1:${#n}}
  case "$u" in ''|s) echo $((10#$n)) ;; m) echo $((10#$n * 60)) ;; h) echo $((10#$n * 3600)) ;; *) return 1 ;; esac
}
hfile() { echo "$HOLDD/$(printf %s "$1" | sed 's/%/%25/g; s/:/%3A/g; s#/#%2F#g').json"; }
jget() { sed -n "s/.*\"$2\":\"\{0,1\}\([^\",}]*\).*/\1/p" "$1"; }
hstart() { ps -o lstart= -p "$1" 2>/dev/null | sed 's/^ *//; s/ *$//'; }
hlive_pid() {   # $1 pid, $2 recorded start time: still our caffeinate?
  [ -n "$1" ] && [ "$(hstart "$1")" = "$2" ] && ps -o command= -p "$1" 2>/dev/null | grep -qE '^(/usr/bin/)?caffeinate -i -s'
}
hlive() { hlive_pid "$(jget "$1" pid)" "$(jget "$1" pid_start)"; }
hkill_pid() {   # $1 pid, $2 start time; signals only a verified caffeinate
  hlive_pid "$1" "$2" || return 0
  kill "$1" 2>/dev/null
  for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$1" 2>/dev/null || return 0; sleep 0.2; done
}
hprune() {
  local f
  for f in "$HOLDD"/*.json; do [ -f "$f" ] || continue
    hlive "$f" || { alog "hold: pruned $(jget "$f" owner) (process gone)"; rm -f "$f"; }
  done
}
hcount() { local f n=0; for f in "$HOLDD"/*.json; do [ -f "$f" ] && n=$((n + 1)); done; echo $n; }
hl() {   # run function "$@" under the holds lock (re-exec, so caffeinate never inherits the lock fd)
  mkdir -p "$HOLDD"
  if [ -n "$AWAKE_HOLD_LOCKED" ]; then "$@"; return; fi
  AWAKE_HOLD_LOCKED=1 /usr/bin/lockf -k -t 30 "$HLOCK" "$0" _h "$@"
  local rc=$?; [ $rc = 75 ] && { echo "awake: holds lock busy" >&2; rc=1; }; return $rc
}
hold_do() {   # owner secs display bound_pid
  local owner=$1 secs=$2 disp=$3 bpid=$4 f oldpid oldst cpid st t unt args verb=start
  hprune; f=$(hfile "$owner")
  [ -f "$f" ] && hlive "$f" && { oldpid=$(jget "$f" pid); oldst=$(jget "$f" pid_start); verb=renew; }
  args=(-i -s); [ "$disp" = 1 ] && args+=(-d); args+=(-t "$secs"); [ -n "$bpid" ] && args+=(-w "$bpid")
  nohup caffeinate "${args[@]}" </dev/null >/dev/null 2>&1 &
  cpid=$!; disown
  for _ in 1 2 3 4 5 6 7 8 9 10; do st=$(hstart "$cpid"); [ -n "$st" ] && break; sleep 0.1; done
  [ -n "$st" ] || { echo "awake: failed to start caffeinate" >&2; alog "hold: $owner failed to start"; return 1; }
  t=$(hnow); unt=$((t + secs))
  printf '{"owner":"%s","pid":%s,"pid_start":"%s","started":%s,"until":%s,"display":%s,"bound_pid":%s}\n' \
    "$owner" "$cpid" "$st" "$t" "$unt" "$([ "$disp" = 1 ] && echo true || echo false)" "${bpid:-null}" > "$f.tmp.$$" \
    && mv "$f.tmp.$$" "$f" || { echo "awake: cannot write $f" >&2; kill "$cpid" 2>/dev/null; rm -f "$f.tmp.$$"; return 1; }
  [ -n "$oldpid" ] && [ "$oldpid" != "$cpid" ] && hkill_pid "$oldpid" "$oldst"   # new assertion exists first: no gap
  alog "hold: $verb $owner ${secs}s${bpid:+ bound to pid $bpid}$([ "$disp" = 1 ] && echo ' display') (pid $cpid)"
  echo "hold $owner until $(date -r "$unt" '+%F %T') (pid $cpid)"
}
release_do() {   # owner, or --all
  local f n=0 o
  hprune
  if [ "$1" = --all ]; then
    for f in "$HOLDD"/*.json; do [ -f "$f" ] || continue
      o=$(jget "$f" owner); hkill_pid "$(jget "$f" pid)" "$(jget "$f" pid_start)"; rm -f "$f"; alog "hold: released $o"; n=$((n + 1))
    done
    echo "released $n hold$([ $n = 1 ] || echo s)"
  else
    f=$(hfile "$1")
    if [ -f "$f" ]; then hkill_pid "$(jget "$f" pid)" "$(jget "$f" pid_start)"; rm -f "$f"; alog "hold: released $1"; echo "released $1"
    else echo "no hold $1"; fi
  fi
}
hleft() { local s=$1; [ $s -lt 0 ] && s=0
  if [ $s -lt 60 ]; then echo "${s}s"; elif [ $s -lt 3600 ]; then echo "$((s / 60))m"; else printf '%dh%02dm' $((s / 3600)) $((s % 3600 / 60)); fi; }
holds_do() {   # [--json]
  local f first=1 t o p u s d b; hprune; t=$(hnow)
  [ "$1" = --json ] && printf '['
  for f in "$HOLDD"/*.json; do [ -f "$f" ] || continue
    o=$(jget "$f" owner); p=$(jget "$f" pid); u=$(jget "$f" until); s=$(jget "$f" started)
    d=$(jget "$f" display); b=$(jget "$f" bound_pid)
    if [ "$1" = --json ]; then
      [ $first = 1 ] || printf ','
      printf '{"owner":"%s","until":%s,"pid":%s,"started":%s,"display":%s,"bound_pid":%s}' "$o" "$u" "$p" "$s" "$d" "$b"
    else
      echo "$o  until $(date -r "$u" '+%F %T')  left $(hleft $((u - t)))  pid $p$([ "$d" = true ] && echo '  [display]')$([ "$b" != null ] && echo "  [pid-bound $b]")"
    fi
    first=0
  done
  [ "$1" = --json ] && echo ']'
  return 0
}
hstatus_do() { hprune; echo "holds: $(hcount)"; holds_do; }
hstatus_json() { hprune; echo "{\"session\": {\"on\": $1, \"pid\": $2}, \"holds\": $(holds_do --json)}"; }   # $1 true|false, $2 pid|null
hoff_msg() {   # after `off`: say which holds survive (H-3)
  local f names= n=0; hprune
  for f in "$HOLDD"/*.json; do [ -f "$f" ] || continue; n=$((n + 1)); names="$names${names:+, }$(jget "$f" owner)"; done
  [ $n = 0 ] && return 0
  alog "off: $n hold(s) left running: $names"
  echo "$n hold$([ $n = 1 ] || echo s) still active ($names); they end by themselves or with \`awake release --all\`"
}
husage() { echo "awake: $1" >&2; echo "usage: awake hold --for DURATION --owner NAME [--pid PID] [--display] | release --owner NAME | --all | holds [--json]" >&2; exit 2; }
hname_ok() { [[ $1 =~ ^[A-Za-z0-9._:-]{1,64}$ ]] || husage "bad owner name (use [A-Za-z0-9._:-], 1-64 chars)"; }
hold_cli() {
  local dur= owner= bpid= disp=0 secs max
  while [ $# -gt 0 ]; do
    case "$1" in
      --display) disp=1; shift ;;
      --for|--owner|--pid) [ $# -ge 2 ] || husage "$1 needs a value"
        case "$1" in --for) dur=$2 ;; --owner) owner=$2 ;; --pid) bpid=$2 ;; esac; shift 2 ;;
      --for=*) dur=${1#*=}; shift ;; --owner=*) owner=${1#*=}; shift ;; --pid=*) bpid=${1#*=}; shift ;;
      *) husage "unknown argument: $1" ;;
    esac
  done
  [ -n "$dur" ] || husage "--for DURATION is required"
  [ -n "$owner" ] || husage "--owner NAME is required"
  hname_ok "$owner"
  secs=$(hdur "$dur") && [ "$secs" -gt 0 ] || husage "bad duration: $dur"
  max=$(hdur "$hold_max") || max=43200
  [ "$secs" -le "$max" ] || husage "duration $dur exceeds hold_max ($hold_max)"
  if [ -n "$bpid" ]; then
    [[ $bpid =~ ^[0-9]{1,9}$ ]] || husage "bad --pid: $bpid"
    kill -0 "$bpid" 2>/dev/null || husage "--pid $bpid is not running"
  fi
  hl hold_do "$owner" "$secs" "$disp" "$bpid"
}
release_cli() {
  local owner= all=
  while [ $# -gt 0 ]; do
    case "$1" in
      --all) all=1; shift ;;
      --owner) [ $# -ge 2 ] || husage "--owner needs a value"; owner=$2; shift 2 ;; --owner=*) owner=${1#*=}; shift ;;
      *) husage "unknown argument: $1" ;;
    esac
  done
  [ -n "$owner" ] && [ -n "$all" ] && husage "use --owner NAME or --all, not both"
  [ -n "$owner$all" ] || husage "release needs --owner NAME or --all"
  [ -n "$all" ] && { hl release_do --all; return; }
  hname_ok "$owner"; hl release_do "$owner"
}
# --- holds end
for a in "$@"; do case "$a" in --help|-h|help) help; exit 0 ;; esac; done
[ -f "$CONFF" ] || cat > "$CONFF" <<'EOT'
# awake config, sourced by bash. Uncomment to change a default; flags win over these. See `awake --help`.
# hours=0          # default HOURS for `awake on` (0 = until `awake off`)
# display=0        # 1 = also keep the display on, as --display
# disablesleep=1   # 0 = do not run `sudo pmset -a disablesleep 1`, as --noroot
# lock=1           # 0 = leave the screen lock alone; no login password needed
# saver=1          # 0 = leave the screen saver alone
# dimlid=1         # 0 = leave brightness alone (1 = built-in display to 0 on lid close, 50% on open)
# hold_max=12h     # longest `awake hold --for` accepted
# sudoers=1        # 0 = do not install /etc/sudoers.d/awake the first time `on` asks for sudo
EOT
hours=0; display=0; disablesleep=1; lock=1; saver=1; dimlid=1; hold_max=12h; sudoers=1
SUDOERSF=${AWAKE_SUDOERS:-/etc/sudoers.d/awake}   # AWAKE_SUDOERS: tests only
. "$CONFF"
cmd=${1:-status}; shift
case "$cmd" in   # holds: own flag parsing, never the session's (H-1, 4.5)
  hold) hold_cli "$@"; exit $? ;;
  release) release_cli "$@"; exit $? ;;
  holds) case "$1" in ''|--json) ;; *) husage "unknown argument: $1" ;; esac; hl holds_do "$1"; exit $? ;;
  _h) case "$1" in hold_do|release_do|holds_do|hstatus_do|hstatus_json|hoff_msg) "$@"; exit $? ;; *) exit 2 ;; esac ;;
esac
PW=; DISP=; pos=()
[ "$display" = 1 ] && DISP=1
while [ $# -gt 0 ]; do
  case "$1" in --display) DISP=1; shift ;; --noroot|--allowlidsleep) disablesleep=0; shift ;; --password) PW=$2; shift 2 ;; --password=*) PW=${1#*=}; shift ;; *) pos+=("$1"); shift ;; esac
done
set -- "$cmd" "${pos[@]}"
case "$cmd" in
  on)
    running && { echo "already on (pid $(cat "$PIDF"))"; exit 0; }
    h=${2:-$hours}
    on_battery && warn_battery "$disablesleep"
    if [ "$disablesleep" = 1 ]; then   # authenticate while someone is here, before anything changes
      if nopw; then NOPW=1; else
        sudo -v || { echo "sudo failed, nothing changed (--noroot skips disablesleep)"; alog "on: sudo failed"; exit 1; }
        [ "$sudoers" = 1 ] && sudoersinstall
      fi
    elif [ -f "$SLF" ]; then
      echo "warning: disablesleep still set by a previous run; \`awake off\` restores it" >&2
    fi
    if [ "$lock" = 1 ]; then
      getpw "to disable screen lock"
      st=$(lockstate)
      if [ ! -f "$PREVF" ]; then   # keep original value if a previous run died uncleanly
        case "$st" in *immediate*) echo immediate > "$PREVF" ;; *) echo "$st" | grep -oE '[0-9]+ seconds' | cut -d' ' -f1 > "$PREVF" ;; esac
        [ -s "$PREVF" ] || echo 300 > "$PREVF"
      fi
      lockset off >/dev/null
      if [ "$PWSRC" = keychain ] && lockstate | grep -qE 'delay is [0-9]+ seconds|immediate'; then
        echo "keychain password rejected (changed?)"; PW=; PWSRC=stale; getpw "to disable screen lock"; lockset off >/dev/null
      fi
      if lockstate | grep -qE 'delay is [0-9]+ seconds|immediate'; then
        echo "failed to disable lock (wrong password?): $(lockstate)"; rm -f "$PREVF"; alog "on: failed to disable lock"; exit 1
      fi
      pwsave
    elif [ -f "$PREVF" ]; then   # supervisor must still be able to restore a previous run's lock
      getpw "to restore screen lock"
    fi
    [ "$saver" = 1 ] && ssoff
    if [ "$disablesleep" = 1 ] && ! sleepoff; then
      echo "failed to set disablesleep, restoring"; restore; alog "on: failed to set disablesleep"; exit 1
    fi
    nohup "$0" _run "$h" ${DISP:+--display} <<<"$PW" >/dev/null 2>&1 &
    pid=$!; echo $pid > "$PIDF"; disown
    [ "$disablesleep" = 1 ] && sleepguard "$pid"
    alog "on: ${h}h${DISP:+ --display}, lock=$lock saver=$saver disablesleep=$disablesleep, supervisor pid $pid"
    echo "awake on $([ "$h" = 0 ] && echo 'until `awake off`' || echo "for ${h}h")${DISP:+, display kept on}" ;;
  _run)   # supervisor: password on stdin
    # The supervisor owns the deadline, not caffeinate: if something else kills caffeinate (`killall caffeinate`),
    # it is restarted for the remaining time instead of ending awake. Only `off` (TERM) or the deadline end it.
    read -r PW
    h=${2:-0}; end=0; [ "$h" != 0 ] && end=$((SECONDS + h * ${AWAKE_HOUR:-3600}))   # AWAKE_HOUR: tests only
    [ "$dimlid" = 1 ] && brightok && { lidwatch $$ & }
    stop=; cpid=; trap 'stop=1; [ -n "$cpid" ] && kill $cpid 2>/dev/null' TERM INT HUP
    while [ -z "$stop" ]; do
      args=(-i -s); [ -n "$DISP" ] && args+=(-d)
      if [ "$end" != 0 ]; then left=$((end - SECONDS)); [ $left -le 0 ] && break; args+=(-t $left); fi
      caffeinate "${args[@]}" & cpid=$!; alog "supervisor: caffeinate ${args[*]} (pid $cpid)"
      while kill -0 $cpid 2>/dev/null; do wait $cpid; done
      [ -n "$stop" ] && break
      [ "$end" != 0 ] && [ $SECONDS -ge "$end" ] && break
      alog "supervisor: caffeinate $cpid ended early (killed by something else?), restarting"; sleep 1
    done
    alog "supervisor: $([ -n "$stop" ] && echo stopped || echo time up), restoring"; restore; rm -f "$PIDF"; alog "supervisor: exit" ;;
  off)
    if running; then
      kill "$(cat "$PIDF")"
      for _ in {1..20}; do running || [ -f "$SLF" ] || break; sleep 0.5; done   # guard restores after supervisor exits
    fi
    alog "off: requested"
    ssrestore   # no-op unless the supervisor died without restoring
    sleeprestore   # likewise, unless the guard is gone too (reboot)
    if [ -f "$PREVF" ]; then   # supervisor gone without restoring (crash/reboot)
      getpw "to restore screen lock"; restore
    fi
    rm -f "$PIDF"; echo "awake off; $(lockstate | sed 's/^[^ ]* [^ ]* //'); screen saver idleTime $(ssread); SleepDisabled $(sleepread)"
    if [[ " ${pos[*]} " == *" --all "* ]]; then hl release_do --all; else hl hoff_msg; fi ;;   # H-3: holds survive plain off
  sudoers)   # rule for /etc/sudoers.d/awake: `on` then never prompts; install steps in --help
    sudoersrule ;;
  setpw)   # store login password in keychain (prompted by `security`)
    security add-generic-password -U -s awake -a "$USER" -w && echo "stored in keychain item 'awake'" ;;
  status)
    if [[ " ${pos[*]} " == *" --json "* ]]; then   # no sysadminctl/defaults here: programs call this
      if running; then hl hstatus_json true "$(cat "$PIDF")"; else hl hstatus_json false null; fi; exit $?
    fi
    running && echo "awake: ON (pid $(cat "$PIDF"))" || echo "awake: off"
    running && on_battery && warn_battery "$([ -f "$SLF" ] && echo 1)"
    lockstate | sed 's/^[^ ]* [^ ]* [^ ]* //'
    echo "screen saver idleTime: $(ssread)$([ -f "$SSF" ] && echo " (saved: $(cat "$SSF"))")"
    echo "SleepDisabled: $(sleepread)$([ -f "$SLF" ] && echo " (saved: $(cat "$SLF"))")"
    pmset -g assertions | grep -E 'PreventUserIdleSystemSleep +[0-9]'
    hl hstatus_do ;;
  *) echo "usage: awake on [hours] [--display] [--noroot|--allowlidsleep] [--password PW] | off [--all] | setpw | status [--json] | sudoers | hold | release | holds | --help"; exit 1 ;;
esac
