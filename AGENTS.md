# awake: notes for agents

`awake` runs on the owner's Mac. Agents usually edit it from the Linux box (tusharpc), which cannot reach the Mac.
Read `awake --help` (the manual in `/Users/t/src/awake/awake.sh`) before changing behaviour.

## Never touch the owner's live session

- The owner usually has `awake on` running on the Mac. Never `pkill caffeinate`, `killall caffeinate`, or kill
  anything by name: it ends their session (since bca6d0b the supervisor restarts caffeinate, but still don't).
- Tests stub every system command in a throwaway `HOME`. When a test must kill something, scope it to the test's own
  supervisor: `pkill -P <pid> -x caffeinate`.

## Testing

- On the Mac: `/Users/t/src/awake/tests/run.sh`. It is the only full run.
- On the Linux box the script cannot run as is (no `/bin/bash`; no `lockf`, BSD `date` or `stat -f`). Run a copy
  with `#!/usr/bin/env bash` and an absolute `sleep`. Holds tests and a few others always fail there. Compare the
  FAIL list against the same copy of `HEAD`, not against zero. Timing tests ("battery: no pause") are flaky on the box.
- Say which of the two you ran. Never report a Linux run as "tests pass".

## sudo on the Mac goes through sesame

- sudoers has `NOPASSWD: ALL` for the owner; the sesame approval plugin asks Touch ID or the phone for every
  command, every time. There is no sudo timestamp, so `sudo -v` proves nothing and a second `sudo -n` asks again.
- `/etc/sesame-sudo/config.json` exempts exactly `/usr/bin/pmset -a disablesleep 0` and `... 1`. An exempt
  command still asks unless sudo passes no extra environment, and macOS sudo keeps `__CF_USER_TEXT_ENCODING`,
  `SSH_AUTH_SOCK`, `EDITOR` and others. Call it as `env -i PATH=... sudo ...` (`pmsetroot` in awake.sh).
- sesame refuses locally, without asking, any command that uses a file the user can write (a `mktemp` file, a
  script in the repo) and any shell or wrapper without a tty. Under `>/dev/null 2>&1` these failures are silent.
- `/etc/sudoers.d/awake` is already installed on the Mac (2026-11-14).

## Debugging on the Mac

You cannot run anything there. Hand the owner one paste-ready block that answers the question in one round:

```sh
tail -15 ~/.awake.log
log show --last 10m --style compact --predicate 'process == "sudo"' | grep -i sesame | tail
awake status
```

`~/.awake.log` records every step of on/off/guard. The sesame log line names the command and `via` (exempt,
touchid, phone). A long-lived guard or supervisor keeps running the code it started with: after `git pull`, one
more prompt from the old guard is expected.

## Login password

macOS changes the screen-lock delay only with the login password. `on` saves a typed one in the keychain item
`awake` (owner decision, 2026-12-08); `--password` is never saved.

## Git on the box

No identity is configured. Commit with
`git -c user.name="Tushar Pandey" -c user.email=tusharpandey13@gmail.com commit ...`. Plain push to `main` is allowed.
