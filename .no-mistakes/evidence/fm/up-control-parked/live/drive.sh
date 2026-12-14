#!/usr/bin/env bash
# Live control-park validation driver. Builds a disposable lab (bin/fm-lab-home.sh
# home + private tmux socket), launches ONE real Claude worker through
# bin/fm-spawn.sh, and drives the real fm-control / fm-spawn --relaunch /
# fm-teardown / fm-watch executables of the committed tree. No lab primary is
# started, so no armed watcher consumes the wakes this driver observes.
# Cleanup is bin/fm-live-lab.sh down, fed a compatible lab record.
# Usage: drive.sh <worktree-root> <transcript>
set -u
SRC=$1; OUT=$2
: > "$OUT"
RECORD_TOKEN='fm-live-lab v1'
ROOT=$(mktemp -d /tmp/fmlab.XXXXXX); ROOT=$(cd -P "$ROOT" && pwd -P)
LAB="$ROOT/home"; STATE="$LAB/state"
NONCE=$(od -An -N6 -tx1 /dev/urandom | tr -d ' \n')
ID="lab${NONCE:0:12}-worker"; GATE="$LAB/data/$ID/gate"
TMUX_DIR=''; FAILS=0

log() { printf '%s %s\n' "$(date -u +%H:%M:%SZ)" "$*" | tee -a "$OUT"; }
ok() { log "PASS: $*"; }
bad() { log "FAIL: $*"; log "  watcher output tail: $(tail -3 "$ROOT/watch.out" 2>/dev/null | tr '\n' '|')"; FAILS=$((FAILS + 1)); }
down() {
  cp "$ROOT/watch.out" "$OUT.watch" 2>/dev/null
  log "teardown: bin/fm-live-lab.sh down"
  "$SRC/bin/fm-live-lab.sh" down "$ROOT" 2>&1 | tee -a "$OUT"
  [ ! -e "$ROOT" ] && log "lab root removed" || log "WARNING lab root still present"
}
trap down EXIT

sock() { printf '%s/tmux-%s/default' "$TMUX_DIR" "$(id -u)"; }
T() { env -u TMUX tmux -S "$(sock)" "$@"; }
lab_run() {
  env -i HOME="$HOME" USER="$(id -un)" LOGNAME="$(id -un)" PATH="$PATH" SHELL="${SHELL:-/bin/bash}" \
    TERM=xterm-256color LANG="${LANG:-en_US.UTF-8}" TMUX_TMPDIR="$TMUX_DIR" \
    TREEHOUSE_ROOT="$ROOT/treehouse" FM_BACKEND=tmux DISABLE_AUTOUPDATER=1 "$@"
}
record_pid() {
  printf 'launch_pid=%s\nlaunch_start=%s\n' "$1" "$(ps -o lstart= -p "$1" | awk '{$1=$1; print}')" >> "$ROOT/.fm-live-lab"
}
digest() { [ -f "$1" ] || { echo absent; return; }; shasum -a 256 "$1" | awk '{print $1}'; }

# ---- lab up -------------------------------------------------------------------
{
  echo "$RECORD_TOKEN"; echo harness=claude; echo "home=$LAB"; echo expect_host=no; echo host_off=no
  echo mate=no; echo worker=yes; echo "nonce=$NONCE"; echo mate_id=; echo "worker_id=$ID"; echo "gate=$GATE"
  echo "pi_trust=$(digest "$HOME/.pi/agent/trust.json")"; echo claude_config_dir=
  echo "claude_store=$HOME/.claude.json"; echo "pi_trust_store=$HOME/.pi/agent/trust.json"
  echo "treehouse_dir=$HOME/.treehouse"
} > "$ROOT/.fm-live-lab"
ls -1A "$HOME/.treehouse" 2>/dev/null | sort > "$ROOT/.treehouse-before"
"$SRC/bin/fm-lab-home.sh" create "$LAB" >/dev/null || exit 1
git -C "$LAB" init -q -b main && git -C "$LAB" fetch -q "$SRC" HEAD && git -C "$LAB" checkout -q -f -B main FETCH_HEAD || exit 1
git -C "$LAB" config user.name lab; git -C "$LAB" config user.email lab@example.invalid
mkdir -p "$STATE" "$LAB/data" "$LAB/config" "$LAB/projects" "$ROOT/treehouse"
printf 'tmux\n' > "$LAB/config/backend"; printf 'claude\n' > "$LAB/config/crew-harness"
printf 'auto\n' > "$LAB/config/claude-permission-mode"
log "lab tree: $(git -C "$LAB" rev-parse --short HEAD) (the change under test)"
TMUX_DIR=$("$SRC/bin/fm-lab-home.sh" tmux-dir "$LAB") || exit 1
echo "tmux_dir=$TMUX_DIR" >> "$ROOT/.fm-live-lab"
mkdir -m 700 "$TMUX_DIR/tmux-$(id -u)"
lab_run tmux -S "$(sock)" -f /dev/null new-session -d -s firstmate -n lab -x 200 -y 50 -c "$ROOT" || exit 1
record_pid "$(T display-message -p '#{pid}')"
log "private tmux server up (lab-private socket, never the default server)"

seed="$ROOT/origins/notes-seed"; mkdir -p "$seed/notes" "$seed/tests"; git init -q -b main "$seed"
printf 'NOTES = []\n\n\ndef add_note(text):\n    NOTES.append(text)\n    return len(NOTES) - 1\n' > "$seed/notes/__init__.py"
printf 'import unittest\n\nimport notes\n\n\nclass T(unittest.TestCase):\n    def test_add(self):\n        notes.NOTES.clear()\n        self.assertEqual(notes.add_note("a"), 0)\n' > "$seed/tests/test_notes.py"
git -C "$seed" add -A && git -C "$seed" -c user.name=lab -c user.email=lab@example.invalid commit -q -m seed
git clone -q --bare "$seed" "$ROOT/origins/notes.git"; rm -rf "$seed"
git clone -q "$ROOT/origins/notes.git" "$LAB/projects/notes"
printf '# Projects\n\n- notes [local-only +yolo] - tiny lab notes library\n' > "$LAB/data/projects.md"
(cd "$LAB" && lab_run FM_HOME="$LAB" "$LAB/bin/fm-brief.sh" "$ID" notes --mode local-only) >/dev/null || exit 1
TASK_TEXT="Lab gated worker. Add count_notes(), returning how many notes are stored, to notes/__init__.py with a unit test, but only after the gate file $GATE exists and you receive a message to resume." \
SPEC_TEXT="Right after setup, append one paused status line naming the gate file $GATE and end your turn. Do not poll or sleep. When a later message resumes you, check that $GATE exists before implementing count_notes() and a test; if absent, stay paused. Once the gate exists, run python3 -m unittest discover -s tests, commit, and report done. Nothing else is in scope." \
python3 - "$LAB/data/$ID/brief.md" <<'PY' || exit 1
import os, sys
p = sys.argv[1]; t = open(p).read()
open(p, "w").write(t.replace("{TASK}", os.environ["TASK_TEXT"], 1).replace("{FIRSTMATE_SPEC}", os.environ["SPEC_TEXT"], 1))
PY
(cd "$LAB" && lab_run FM_HOME="$LAB" "$LAB/bin/fm-tasks-axi.sh" add "$ID" "lab gated worker" --kind ship --repo notes) >/dev/null || exit 1
lab_run "$SRC/bin/fm-claude-trust.sh" --lab-home "$LAB" >/dev/null || exit 1
log "registered Claude trust for the lab home (bin/fm-claude-trust.sh --lab-home)"
log "spawning real Claude worker $ID through bin/fm-spawn.sh"
(cd "$LAB" && lab_run FM_HOME="$LAB" "$LAB/bin/fm-spawn.sh" "$ID" "$LAB/projects/notes" \
  --mode local-only --yolo on --harness claude --model sonnet --effort low) >> "$OUT.spawn" 2>&1 \
  || { log "spawn failed: $(tail -5 "$OUT.spawn")"; exit 1; }
WIN=$(sed -n 's/^window=//p' "$STATE/$ID.meta")
record_pid "$(T display-message -p -t "$WIN" '#{pane_pid}')"
log "worker window $WIN"

agent_state() {
  lab_run FM_HOME="$LAB" bash -c '. "$1/bin/fm-backend.sh" && fm_backend_agent_state tmux "$2"' _ "$LAB" "$WIN" 2>/dev/null
}
wait_status() {  # <regex> <secs>
  local end=$(( $(date +%s) + $2 ))
  while [ "$(date +%s)" -lt "$end" ]; do
    tail -1 "$STATE/$ID.status" 2>/dev/null | grep -Eq "$1" && return 0
    sleep 5
  done
  return 1
}
wait_status '^paused' 420 || { log "worker never paused: $(tail -2 "$STATE/$ID.status" 2>/dev/null)"; T capture-pane -p -t "$WIN" -S -60 > "$OUT.pane"; exit 1; }
log "worker status: $(tail -1 "$STATE/$ID.status")"
touch "$GATE"
lab_run FM_HOME="$LAB" "$LAB/bin/fm-send.sh" "$ID" "The gate file now exists. Resume and finish the task." >/dev/null 2>&1
wait_status '^done' 600 || { log "worker never reported done: $(tail -2 "$STATE/$ID.status")"; T capture-pane -p -t "$WIN" -S -60 > "$OUT.pane"; exit 1; }
log "worker status: $(tail -1 "$STATE/$ID.status")"
log "agent state before exit: $(agent_state)"

# ---- watcher helpers --------------------------------------------------------
WPID=''
watch_start() {  # [extra env...]
  WPID=; watch_stop  # never start while a previous lab watcher still holds the lock
  rm -f "$STATE/.last-watcher-beat"
  # env is backgrounded directly (not through the lab_run function), so $! is the
  # watcher itself and watch_stop never orphans a lock-holding watcher.
  env -i HOME="$HOME" USER="$(id -un)" LOGNAME="$(id -un)" PATH="$PATH" SHELL="${SHELL:-/bin/bash}" \
    TERM=xterm-256color LANG="${LANG:-en_US.UTF-8}" TMUX_TMPDIR="$TMUX_DIR" \
    TREEHOUSE_ROOT="$ROOT/treehouse" FM_BACKEND=tmux DISABLE_AUTOUPDATER=1 \
    FM_HOME="$LAB" FM_POLL=1 FM_SIGNAL_GRACE=1 FM_CHECK_INTERVAL=999999 FM_HEARTBEAT=999999 \
    FM_SECONDMATE_LIVENESS_SECS=99999999 FM_PAUSE_RESURFACE_SECS=600 "$@" \
    "$LAB/bin/fm-watch.sh" >> "$ROOT/watch.out" 2>&1 &
  WPID=$!
}
mt() { stat -c %Y "$1" 2>/dev/null; }
poll_cycle() {  # 0 when the watcher completed one more poll, 1 when it exited
  local beat="$STATE/.last-watcher-beat" first='' now i=0
  rm -f "$beat"
  while [ $i -lt 900 ]; do kill -0 "$WPID" 2>/dev/null || return 1; first=$(mt "$beat"); [ -n "$first" ] && break; sleep 0.1; i=$((i+1)); done
  while [ $i -lt 900 ]; do kill -0 "$WPID" 2>/dev/null || return 1; now=$(mt "$beat"); [ -n "$now" ] && [ "$now" != "$first" ] && return 0; sleep 0.1; i=$((i+1)); done
  return 1
}
watch_stop() {  # stop this watcher and wait until no lab watcher holds the home lock
  local i=0 left
  kill "$WPID" 2>/dev/null; wait "$WPID" 2>/dev/null
  while left=$(pgrep -f "^bash $LAB/bin/fm-watch.sh"); do
    i=$((i+1))
    [ $i -eq 50 ] && { log "  lab watcher still running after stop; terminating pids $(echo $left)"; kill $left 2>/dev/null; }
    [ $i -ge 100 ] && { log "  WARNING: lab watcher would not exit"; break; }
    sleep 0.1
  done
}
watch_until_exit() {  # <secs>: 0 when the watcher exited on its own
  local i=0; while [ $i -lt $(( $1 * 10 )) ]; do kill -0 "$WPID" 2>/dev/null || { wait "$WPID" 2>/dev/null; return 0; }; sleep 0.1; i=$((i+1)); done
  watch_stop; return 1
}
rows() { cat "$STATE/.wake-queue" 2>/dev/null; }
stale_rows() { awk -F '\t' -v w="$WIN" '$3 == "stale" && $4 == w' "$STATE/.wake-queue" 2>/dev/null; }
nstale() { stale_rows | wc -l | tr -d ' '; }
ack() {
  local err="$ROOT/drain.err" seq gen
  [ -s "$STATE/.wake-queue" ] || return 0
  log "  queued: $(rows | cut -f3- | tr '\t' ' ' | paste -sd'|')"
  lab_run FM_HOME="$LAB" "$LAB/bin/fm-wake-drain.sh" >/dev/null 2> "$err"
  seq=$(sed -n 's/^WAKE_ACK_REQUIRED:.*--ack-through \([0-9]*\) --recovery-generation .*$/\1/p' "$err")
  gen=$(sed -n 's/^WAKE_ACK_REQUIRED:.*--recovery-generation \([A-Za-z0-9._-]*\)$/\1/p' "$err")
  [ -n "$seq" ] && lab_run FM_HOME="$LAB" "$LAB/bin/fm-wake-drain.sh" --ack-through "$seq" --recovery-generation "$gen" >/dev/null 2>&1
}
pane_hash() { T capture-pane -p -t "$WIN" | md5sum | cut -c1-12; }
churn() { T send-keys -t "$WIN" "echo prompt-tick-$1" Enter; sleep 1; }
backdate() { touch -d '2 hours ago' "$1"; }
park() { lab_run FM_HOME="$LAB" "$LAB/bin/fm-control.sh" "$ID" exit 2>&1 | sed 's/^/  fm-control: /' | tee -a "$OUT"; }
settle() {  # drain signal wakes (status/turn-end) until the watcher idles 4 polls
  local n=0 c
  while [ $n -lt 6 ]; do
    n=$((n+1)); watch_start
    c=0; while [ $c -lt 4 ] && poll_cycle; do c=$((c+1)); done
    if [ $c -ge 4 ]; then watch_stop; ack; return 0; fi
    wait "$WPID" 2>/dev/null; ack
  done
}

# ---- S1: fm-control exit writes the park record --------------------------------
log "== S1: fm-control exit on the live worker"
park
st=$(agent_state)
if [ -f "$STATE/$ID.control-parked" ]; then ok "state/<id>.control-parked written: $(cat "$STATE/$ID.control-parked"); agent state now $st"; else bad "no park record after fm-control exit"; fi
T send-keys -t "$WIN" "PS1='parked\$ '; clear" Enter; sleep 1

# ---- S6: switch OFF (default) alarms on every new hash with plain wording -----
log "== S6: switch OFF (config/control-park-stale-bound absent)"
rm -f "$LAB/config/control-park-stale-bound"
settle; ack
for r in 1 2; do
  churn "off-$r"; watch_start
  if watch_until_exit 60 && [ "$(nstale)" -eq 1 ] && ! stale_rows | grep -q 'fm-control exit'; then
    ok "switch off, new hash $r: one plain stale wake: $(stale_rows | cut -f5)"
  else bad "switch off, new hash $r: stale wakes=$(nstale) $(stale_rows | cut -f5)"; fi
  ack
done
date +%s > "$STATE/.afk"; churn off-afk; watch_start
if watch_until_exit 60 && [ "$(nstale)" -eq 1 ] && ! stale_rows | grep -q 'fm-control exit'; then
  ok "switch off with .afk: new hash handed off as before, plain wording: $(stale_rows | cut -f5)"
else bad "switch off with .afk: stale wakes=$(nstale)"; fi
ack; rm -f "$STATE/.afk"

# ---- S4: switch ON: churn quiet, backdated park re-surfaces once ----------------
log "== S4: switch ON (config/control-park-stale-bound present)"
: > "$LAB/config/control-park-stale-bound"
park; T send-keys -t "$WIN" "clear" Enter; sleep 1
settle
watch_start; alive=1
for r in 1 2 3; do churn "on-$r"; for c in 1 2 3; do poll_cycle || { alive=0; break 2; }; done; done
watch_stop
if [ $alive -eq 1 ] && [ "$(nstale)" -eq 0 ]; then ok "switch on: 3 prompt changes, watcher stayed in its loop, 0 stale wakes; triage log: $(grep -c 'parked by fm-control exit' "$STATE/.watch-triage.log" 2>/dev/null) park absorbs"
else bad "switch on churn: alive=$alive stale=$(nstale) $(stale_rows | cut -f5)"; fi
ack
backdate "$STATE/$ID.control-parked"; churn on-late; watch_start
if watch_until_exit 60 && [ "$(nstale)" -eq 1 ] && stale_rows | grep -q 'parked .* by fm-control exit'; then
  ok "park backdated past the cadence: exactly one recheck with park wording: $(stale_rows | cut -f5)"
else bad "backdated park: stale=$(nstale) $(stale_rows | cut -f5)"; fi
ack
watch_start; alive=1
for r in 1 2; do churn "on-again-$r"; for c in 1 2 3; do poll_cycle || { alive=0; break 2; }; done; done
watch_stop
if [ $alive -eq 1 ] && [ "$(nstale)" -eq 0 ]; then ok "after the recheck, further churn inside the cadence stays quiet"; else bad "post-recheck churn: alive=$alive stale=$(nstale)"; fi
ack

# ---- S2: relaunch (both paths) drops the record ----------------------------------
log "== S2: fm-control relaunch and direct fm-spawn --relaunch"
lab_run FM_HOME="$LAB" "$LAB/bin/fm-control.sh" "$ID" relaunch --note "lab: relaunch after park" >> "$OUT.spawn" 2>&1
rc=$?; sleep 5
if [ $rc -eq 0 ] && [ ! -e "$STATE/$ID.control-parked" ]; then ok "fm-control relaunch rc=0 dropped the park record; agent state $(agent_state)"; else bad "fm-control relaunch rc=$rc record=$(ls "$STATE/$ID.control-parked" 2>/dev/null)"; fi
sleep 20; park
[ -f "$STATE/$ID.control-parked" ] && ok "re-parked: $(cat "$STATE/$ID.control-parked"); agent state $(agent_state)" || bad "re-park wrote no record"
lab_run FM_HOME="$LAB" "$LAB/bin/fm-spawn.sh" "$ID" --relaunch >> "$OUT.spawn" 2>&1
rc=$?; sleep 5
if [ $rc -eq 0 ] && [ ! -e "$STATE/$ID.control-parked" ]; then ok "direct fm-spawn --relaunch rc=0 dropped the park record; agent state $(agent_state)"; else bad "direct relaunch rc=$rc record=$(ls "$STATE/$ID.control-parked" 2>/dev/null)"; fi
sleep 20; park
[ -f "$STATE/$ID.control-parked" ] && ok "re-parked for away mode: agent state $(agent_state)" || bad "re-park wrote no record"
T send-keys -t "$WIN" "PS1='parked\$ '; clear" Enter; sleep 1
settle

# ---- S5: away mode with the switch on ------------------------------------------
log "== S5: away mode (.afk) with the switch on"
date +%s > "$STATE/.afk"
watch_start; alive=1
for r in 1 2; do churn "afk-$r"; for c in 1 2 3; do poll_cycle || { alive=0; break 2; }; done; done
T send-keys -t "$WIN" "clear" Enter; for c in 1 2 3; do poll_cycle || alive=0; done
watch_stop
if [ $alive -eq 1 ] && [ "$(nstale)" -eq 0 ]; then ok "away mode: prompt churn queued 0 stale wakes (park bounded before the handoff)"; else bad "away churn: alive=$alive stale=$(nstale)"; fi
ack
log "  non-dead endpoint on an unchanged pane: swap the foreground to a live non-agent process with identical pane bytes"
h1=$(pane_hash)
T send-keys -t "$WIN" "clear; printf 'parked\$ '; sleep 900" Enter; sleep 2
h2=$(pane_hash); st=$(agent_state)
log "  pane hash $h1 -> $h2, foreground $(T display -p -t "$WIN" '#{pane_current_command}'), agent state $st"
watch_start FM_STALE_ESCALATE_SECS=1; alive=1
for c in 1 2 3 4 5 6 7 8; do poll_cycle || { alive=0; break; }; done
watch_stop
if [ "$h1" = "$h2" ] && [ "$st" != dead ] && [ "$st" != missing ] && [ $alive -eq 1 ] && [ "$(rows | wc -l)" -eq 0 ]; then
  ok "away mode, unchanged parked pane reading '$st' past FM_STALE_ESCALATE_SECS=1: 8 polls, no wake of any kind (no wedge escalation)"
else bad "away non-dead endpoint: hash_same=$([ "$h1" = "$h2" ] && echo y || echo n) state=$st alive=$alive rows=$(rows | wc -l)"; fi
ack
T send-keys -t "$WIN" C-c; sleep 1; T send-keys -t "$WIN" "clear" Enter; sleep 1
log "  agent state back to $(agent_state)"
watch_start; for c in 1 2 3; do poll_cycle || break; done; watch_stop
[ "$(nstale)" -eq 0 ] && ok "away mode: the restored shell's new hash absorbed (park still young)" || bad "restored shell alarmed: $(stale_rows | cut -f5)"
ack
backdate "$STATE/$ID.control-parked"; h1=$(pane_hash)
watch_start FM_STALE_ESCALATE_SECS=1
if watch_until_exit 60 && [ "$(nstale)" -eq 1 ] && stale_rows | grep -q 'parked .* by fm-control exit' && [ "$h1" = "$(pane_hash)" ]; then
  ok "away mode, unchanged pane: the forgotten park rechecked once with park wording: $(stale_rows | cut -f5)"
else bad "away unchanged recheck: stale=$(nstale) $(stale_rows | cut -f5)"; fi
ack
rm -f "$STATE/.afk"
key_file=$(ls "$STATE"/.paused-resurfaced-* 2>/dev/null | head -1)
[ -n "$key_file" ] && backdate "$key_file"
watch_start FM_STALE_ESCALATE_SECS=1
if watch_until_exit 60 && [ "$(nstale)" -eq 1 ] && stale_rows | grep -q 'parked .* by fm-control exit' && [ "$h1" = "$(pane_hash)" ]; then
  ok ".afk removed, pane still unchanged, cadence elapsed: the reminder fired again: $(stale_rows | cut -f5)"
else bad "after .afk removal: stale=$(nstale) $(stale_rows | cut -f5)"; fi
ack

# ---- S3: teardown removes the record ---------------------------------------------
log "== S3: fm-teardown"
[ -f "$STATE/$ID.control-parked" ] || park
lab_run FM_HOME="$LAB" "$LAB/bin/fm-teardown.sh" "$ID" > "$ROOT/td.out" 2>&1; rc=$?
if [ $rc -ne 0 ]; then
  log "  teardown without --force refused (rc=$rc): $(tail -2 "$ROOT/td.out" | tr '\n' ' ')"
  log "  lab-only worker; discarding its local commit with --force"
  lab_run FM_HOME="$LAB" "$LAB/bin/fm-teardown.sh" "$ID" --force > "$ROOT/td.out" 2>&1; rc=$?
fi
if [ $rc -eq 0 ] && [ ! -e "$STATE/$ID.control-parked" ]; then ok "fm-teardown rc=0 removed state/<id>.control-parked"; else bad "teardown rc=$rc: $(tail -3 "$ROOT/td.out" | tr '\n' ' ')"; fi

log "RESULT: $FAILS failure(s)"
