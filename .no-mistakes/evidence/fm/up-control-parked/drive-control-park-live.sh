#!/usr/bin/env bash
# Live driver: control-park record + watcher bound, against a real lab worker
# spawned by bin/fm-spawn.sh (via bin/fm-live-lab.sh up --worker) on a private
# tmux socket. Uses the lab home's own bin/ (checked out at the target commit).
set -u
LAB=/tmp/fmlab.park/home
ID=lab841a85411d42-worker
export TMUX_TMPDIR=/tmp/fml.KBD408
S=$TMUX_TMPDIR/tmux-$(id -u)/default
W=firstmate:fm-$ID
ST=$LAB/state
OUT=${OUT:-/tmp/fmpark-out}
mkdir -p "$OUT"
unset TMUX NO_MISTAKES_GATE FM_GATE_REFUSE_BYPASS FM_ROOT_OVERRIDE FM_STATE_OVERRIDE FM_DATA_OVERRIDE FM_CONFIG_OVERRIDE FM_PROJECTS_OVERRIDE
export FM_HOME=$LAB
say() { printf '%s %s\n' "$(date -u +%H:%M:%SZ)" "$*"; }
pane() { tmux -S "$S" capture-pane -p -t "$W" | grep -v '^$' | tail -"${1:-3}"; }
astate() { bash -c '. "$1/bin/fm-backend.sh" >/dev/null 2>&1; fm_backend_agent_state tmux "$2"' _ "$LAB" "$W"; }
park() { if [ -f "$ST/$ID.control-parked" ]; then echo "present: $(cat "$ST/$ID.control-parked")"; else echo absent; fi; }
n=0
# cycle <label> <secs> [churn 0|1]: run the real watcher for up to <secs>;
# with churn=1, redraw the stopped worker's shell every 3s (a prompt clock).
cycle() {
  local label=$1 secs=$2 churn=${3:-0} o pid t=0 reason
  n=$((n+1)); o=$OUT/cycle-$n.out; : > "$o"
  rm -f "$ST/.last-watcher-beat"
  FM_WATCH_HANDLING_SUCCESSOR=1 FM_POLL=1 FM_SIGNAL_GRACE=1 FM_CHECK_INTERVAL=999999 FM_HEARTBEAT=999999 \
    FM_PAUSE_RESURFACE_SECS=600 FM_STALE_ESCALATE_SECS="${ESC:-240}" \
    "$LAB/bin/fm-watch.sh" > "$o" 2>&1 &
  pid=$!
  while [ $t -lt 900 ] && kill -0 $pid 2>/dev/null && [ ! -s "$ST/.last-watcher-beat" ]; do sleep 0.1; t=$((t+1)); done
  t=0
  while [ $t -lt "$secs" ] && kill -0 $pid 2>/dev/null; do
    [ "$churn" = 1 ] && [ $((t % 3)) = 0 ] && tmux -S "$S" send-keys -t "$W" "echo prompt-clock $(date +%T)" C-m
    sleep 1; t=$((t+1))
  done
  if kill -0 $pid 2>/dev/null; then kill $pid; wait $pid 2>/dev/null; reason=; else wait $pid; reason=$(head -1 "$o"); fi
  say "CYCLE $n [$label] -> ${reason:+WOKE: $reason}${reason:-quiet (watcher still polling after ${secs}s)}"
  [ -s "$ST/.wake-queue" ] && say "   wake-queue: $(tr '\n' ' ' < "$ST/.wake-queue")"
  grep -h 'parked by fm-control\|fm-lab' "$ST/.watch-triage.log" 2>/dev/null | tail -2 | sed 's/^/   triage: /'
  "$LAB/bin/fm-wake-drain.sh" >/dev/null 2>&1 || true
  rm -f "$ST/.wake-queue"
  : > "$ST/.watch-triage.log" 2>/dev/null || true
}
backdate_park() { touch -d '@'$(( $(date +%s) - 5000 )) "$ST/$ID.control-parked"; say "backdated park record mtime by 5000s (past FM_PAUSE_RESURFACE_SECS=600)"; }
"$@"
