#!/usr/bin/env bash
# Ensure a Remote Control "hub" background session exists in $HOME and
# restore background sessions that were running at last logout/shutdown.
#
# Usage: hub.sh [start|ensure|snapshot|stop|status|daemon]
#   start     (default) resume the saved hub session or create one, then
#             resume every background session listed in restore.list
#             (unless HUB_RESTORE=0)
#   ensure    hub only, no restore; run by claude-hub-watchdog.timer
#   snapshot  write the ids of currently running background sessions to
#             restore.list (wired to ExecStop, so it runs at logout/shutdown)
#   stop      snapshot, then stop the hub session (conversation kept)
#   status    print hub id, running state, and Remote Control URL
#   daemon    run the background-session supervisor in the foreground and
#             outlive its upgrade hand-over; ExecStart of claude-daemon.service
#
# State in ~/.config/claude-hub/: hub.id, restore.list
# Env: HUB_DIR  directory the hub session runs in (default: $HOME); must be
#               a dir Claude Code already trusts, see start().

set -euo pipefail

STATE_DIR="$HOME/.config/claude-hub"
ID_FILE="$STATE_DIR/hub.id"
HUB_NAME="${HUB_NAME:-hub}"
HUB_RESTORE="${HUB_RESTORE:-1}"
RESTORE_FILE="$STATE_DIR/restore.list"
URL_TIMEOUT="${HUB_URL_TIMEOUT:-60}"
mkdir -p "$STATE_DIR"

strip_ansi() { sed 's/\x1b\[[0-9;?]*[A-Za-z]//g'; }

hub_id() { [[ -f "$ID_FILE" ]] && tr -d '[:space:]' <"$ID_FILE" || true; }

# Short ids of live background workers, one per line.
running_ids() {
  claude agents --json 2>/dev/null | python3 -c '
import json,sys
for a in json.load(sys.stdin):
    if a.get("kind")=="background" and a.get("pid") and a.get("id"):
        print(a["id"])' 2>/dev/null || true
}

# Pid of the live background worker with this short id; empty when none.
live_pid() {
  claude agents --json 2>/dev/null | python3 -c '
import json,sys
for a in json.load(sys.stdin):
    if a.get("kind")=="background" and a.get("pid") and a.get("id")==sys.argv[1]:
        print(a["pid"]); break' "$1" 2>/dev/null || true
}

is_running() { running_ids | grep -qx "$1"; }

# `claude stop` returns before the worker is gone; resuming in that window
# makes the daemon fork a copy. Wait until the id is no longer live.
wait_stopped() {
  for ((i=0; i<30; i++)); do is_running "$1" || return 0; sleep 1; done
  return 1
}

# Delete session records (~/.claude/sessions/<pid>.*) that processes of an
# earlier boot left behind for this session. On WSL the pid namespace changes
# between boots, and the CLI treats a record from another namespace as still
# running: every resume then forks a copy. Only call this for a session that is
# not live. A record goes only if it is from another namespace AND older than
# this namespace's init.
drop_stale_records() {
  python3 - "$1" "$HOME/.claude/sessions" "$(ps -o etimes= -p 1)" <<'PYEOF' || true
import glob, json, os, sys, time
full, root, up = sys.argv[1], sys.argv[2], int(sys.argv[3])
ns, boot = os.readlink("/proc/self/ns/pid"), time.time() - up
for path in glob.glob(os.path.join(root, "*.json")):
    try:
        with open(path) as f:
            d = json.load(f)
        domain = d.get("pidDomain") or ""
        if d.get("sessionId") != full or not domain or domain.endswith(ns):
            continue
        if os.path.getmtime(path) >= boot:
            continue
        for old in glob.glob(glob.escape(path[:-len("json")]) + "*"):
            os.remove(old)
    except (OSError, ValueError):
        continue
PYEOF
}

# Id of the copy in `claude --bg --resume` output; empty if resumed in place.
copy_id() { printf '%s\n' "$1" | strip_ansi | sed -n 's/.*started a copy as \([0-9a-f]\{8\}\).*/\1/p' | head -1; }

discard_copy() {
  claude stop "$1" >/dev/null 2>&1 || true
  wait_stopped "$1" || true
  claude rm "$1" >/dev/null 2>&1 || true
}

# Resume a session by full UUID without flags. If the daemon forked a copy
# (id still tearing down), discard the copy, wait, and try once more. Returns 2
# if it forks again; that copy is discarded too, so no copy is ever left over.
resume_quiet() {
  local short="$1" full="$2" out copy try
  for try in 1 2; do
    wait_stopped "$short" || true
    drop_stale_records "$full"
    out="$(claude --bg --resume "$full" 2>&1)" || { printf '%s\n' "$out"; return 1; }
    copy="$(copy_id "$out")"
    [[ -n "$copy" ]] || { printf '%s\n' "$out"; return 0; }
    discard_copy "$copy"
  done
  echo "resume of $short keeps forking a copy"
  return 2
}

# Real transcripts only (<uuid>.jsonl). The CLI can leave
# <uuid>.orphaned-<ts>-<hash>.jsonl copies behind; passing one of those names
# to --resume opens the picker, and the session hangs there with no URL.
transcript_for() {
  ls "$HOME"/.claude/projects/*/"$1"*.jsonl 2>/dev/null \
    | grep -E '/[0-9a-f-]{36}\.jsonl$' | head -1 || true
}
# Full session UUID for a short id. `--resume <short id>` is treated as a
# search term (opens the picker, forks); only the full UUID resumes in place.
full_id() { local t; t="$(transcript_for "$1")"; [[ -n "$t" ]] && basename "$t" .jsonl; }

rc_url() {
  # Live source: ~/.claude/sessions/<pid>.json carries the current
  # bridgeSessionId (the URL changes whenever the session is resumed).
  # Take it only from the live worker's own file: files of dead processes stay
  # behind, and their URL would make a dead session look connected.
  local f b pid
  pid="$(live_pid "$1")"
  f="$HOME/.claude/sessions/$pid.json"
  if [[ -n "$pid" && -f "$f" ]]; then
    b="$(sed -n 's/.*"bridgeSessionId":"\([^"]*\)".*/\1/p' "$f")"
    [[ -n "$b" ]] && { echo "https://claude.ai/code/$b"; return 0; }
  fi
  return 0
}

wait_url() {
  local id="$1" url=""
  for ((i=0; i<URL_TIMEOUT; i++)); do
    url="$(rc_url "$id")"; [[ -n "$url" ]] && { echo "$url"; return 0; }
    sleep 1
  done
  return 1
}

start() {
  local restore="${1:-1}"
  # Claude Code 2.1.286 refuses --bg in an untrusted dir, and $HOME can only
  # be trusted per interactive session; HUB_DIR points the hub at a trusted dir.
  cd "${HUB_DIR:-$HOME}"
  local id; id="$(hub_id)"

  # A live pid is not enough: a session stuck at the resume picker never
  # connects. No URL in its logs means it never did, so stopping it loses
  # nothing; fall through to resume (or create, if it has no transcript).
  if [[ -n "$id" ]] && is_running "$id" && ! URL_TIMEOUT=20 wait_url "$id" >/dev/null; then
    echo "hub: $id running without Remote Control; restarting it"
    claude stop "$id" >/dev/null 2>&1 || true
    wait_stopped "$id" || true
    if [[ -z "$(full_id "$id")" ]]; then
      claude rm "$id" >/dev/null 2>&1 || true
      id=""
    fi
  fi

  if [[ -n "$id" ]] && is_running "$id"; then
    echo "hub: $id already running"
  elif [[ -n "$id" ]] && [[ -n "$(full_id "$id")" ]]; then
    # Resume without flags first: a known ex-background session keeps its
    # saved options (--remote-control, --name); passing flags would fork a
    # copy. If the daemon no longer knows it (fresh boot), no Remote Control
    # URL appears; then stop it and resume again with explicit flags, which
    # keeps the same id when there are no saved options.
    # Status 2 (it only forks) also takes the flagged path, which adopts the
    # copy as the new hub, so the next watchdog run finds a live hub.
    local rc=0
    out="$(resume_quiet "$id" "$(full_id "$id")")" || rc=$?
    (( rc == 0 || rc == 2 )) || { echo "hub: resume failed:" >&2; echo "$out" >&2; exit 1; }
    if printf '%s' "$out" | grep -q 'saved options'; then
      echo "hub: resumed $id (saved options)"
    else
      echo "hub: resumed $id without saved options; checking Remote Control"
      if (( rc == 2 )) || ! URL_TIMEOUT=20 wait_url "$id" >/dev/null; then
        claude stop "$id" >/dev/null 2>&1 || true
        out="$(claude --bg --resume "$(full_id "$id")" --remote-control "$HUB_NAME" --name "$HUB_NAME" 2>&1)" || { echo "hub: flagged resume failed:" >&2; echo "$out" >&2; exit 1; }
        newid="$(printf '%s\n' "$out" | strip_ansi | sed -n 's/.*backgrounded · \([0-9a-f]\{8\}\).*/\1/p' | head -1)"
        if [[ -n "$newid" && "$newid" != "$id" ]]; then
          echo "hub: resume forked to $newid; adopting it"
          id="$newid"; printf '%s\n' "$id" >"$ID_FILE"
        fi
        echo "hub: resumed $id with explicit flags"
      fi
    fi
  else
    # --name pins the peer/RC display name (persists as the session title).
    out="$(claude --bg --remote-control "$HUB_NAME" --name "$HUB_NAME" 2>&1)" || { echo "hub: spawn failed:" >&2; echo "$out" >&2; exit 1; }
    id="$(printf '%s\n' "$out" | strip_ansi | sed -n 's/.*backgrounded · \([0-9a-f]\{8\}\).*/\1/p' | head -1)"
    [[ -n "$id" ]] || { echo "hub: could not parse id from:" >&2; echo "$out" >&2; exit 1; }
    printf '%s\n' "$id" >"$ID_FILE"
    echo "hub: created $id"
  fi

  if url="$(wait_url "$id")"; then
    echo "hub: $url"
  else
    echo "hub: warning: no Remote Control URL within ${URL_TIMEOUT}s (claude logs $id)" >&2
  fi

  [[ "$restore" == 1 && "$HUB_RESTORE" == 1 && -f "$RESTORE_FILE" ]] || return 0
  local sid t
  while read -r sid; do
    [[ -n "$sid" && "$sid" != "$id" ]] || continue
    if is_running "$sid"; then echo "restore: $sid already running"; continue; fi
    t="$(transcript_for "$sid")"
    [[ -n "$t" ]] || { echo "restore: $sid has no transcript, skipping"; continue; }
    # Resume without flags so the saved options (cwd, --remote-control name) apply.
    if out="$(resume_quiet "$sid" "$(basename "$t" .jsonl)")"; then
      echo "restore: resumed $sid"
    else
      echo "restore: $sid failed: $(printf '%s' "$out" | tail -1)" >&2
    fi
  done <"$RESTORE_FILE"
}

snapshot() {
  local ids; ids="$(running_ids)"
  printf '%s\n' "$ids" | sed '/^$/d' >"$RESTORE_FILE"
  echo "snapshot: $(wc -l <"$RESTORE_FILE") session(s) -> $RESTORE_FILE"
}

stop() {
  snapshot
  local id; id="$(hub_id)"
  [[ -n "$id" ]] || { echo "hub: no hub id saved"; return 0; }
  claude stop "$id" 2>&1 || true
}

status() {
  local id; id="$(hub_id)"
  [[ -n "$id" ]] || { echo "hub: none"; return 1; }
  if is_running "$id"; then
    echo "hub: $id running"; echo "url: $(rc_url "$id")"
  else
    echo "hub: $id stopped"; return 1
  fi
}

# Pid of the running supervisor; empty when there is none.
daemon_pid() {
  claude daemon status 2>/dev/null | sed -n 's/^pid:[[:space:]]*\([0-9][0-9]*\).*/\1/p' | head -1 || true
}

# When the claude binary is updated, the supervisor starts a successor, hands
# the sessions over to it and exits. Were the supervisor the unit's main
# process, systemd would take that exit as the service ending and SIGKILL the
# rest of the cgroup: the successor and every background session. So this
# shell is the main process, and it exits only once no supervisor is left.
daemon() {
  local pid="" next rc stopping=0
  # KillMode=mixed sends SIGTERM to this shell only; pass it on.
  trap 'stopping=1; kill -TERM "$pid" 2>/dev/null || true' TERM INT
  claude daemon run &
  pid=$!
  while :; do
    # `wait` returns early on a trapped signal, and at once (127) for a
    # successor, which is not our child; loop until the pid is really gone.
    while kill -0 "$pid" 2>/dev/null; do
      rc=0; wait "$pid" 2>/dev/null || rc=$?
      (( rc != 127 )) || sleep 2
    done
    (( stopping )) && break
    next="$(daemon_pid)"
    [[ -n "$next" && "$next" != "$pid" ]] || break
    echo "daemon: supervisor $pid handed over to $next"
    pid="$next"
  done
}

# start/ensure can run concurrently (login unit + watchdog timer); serialize
# so they cannot both create a hub.
case "${1:-start}" in
  start|ensure)
    exec 9>"$STATE_DIR/.lock"
    flock -w 120 9 || { echo "hub: could not acquire lock" >&2; exit 1; }
    ;;
esac

case "${1:-start}" in
  start)    start 1 ;;
  ensure)   start 0 ;;
  snapshot) snapshot ;;
  stop)     stop ;;
  status) status ;;
  daemon)   daemon ;;
  *) echo "usage: hub.sh [start|ensure|snapshot|stop|status|daemon]" >&2; exit 2 ;;
esac
