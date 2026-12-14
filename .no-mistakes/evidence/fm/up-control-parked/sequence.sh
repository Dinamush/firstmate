. "$(dirname "$0")/drive-control-park-live.sh" true
n=3
say "== S4 (switch ON): worker status set to a mid-work line, as a worker stopped mid-task leaves it"
printf 'working: implementing the fix\n' >> "$ST/$ID.status"; touch "$ST/$ID.control-parked"
cycle "absorb the status-change signal" 8 0
cycle "S4 prompt churn, park fresh (expect quiet, triage 'parked by fm-control exit')" 15 1
backdate_park
cycle "S4 churn, park past cadence (expect ONE park-worded wake)" 15 1
cycle "S4 churn right after the recheck (expect quiet: one per cadence)" 12 1
say "== S5 away mode (.afk), switch ON"
date +%s > "$ST/.afk"; touch "$ST/$ID.control-parked"
cycle "S5 churn while .afk (expect quiet)" 12 1
backdate_park
ESC=1 cycle "S5 unchanged pane while .afk, park past cadence (expect park-worded wake)" 15 0
touch "$ST/$ID.control-parked"
cycle "S5 fresh absorb under .afk" 8 1
cycle "S5 settle" 6 0
rm -f "$ST/.afk"; say "removed .afk"; backdate_park
ESC=1 cycle "S5 unchanged pane after .afk removed (expect park-worded wake)" 15 0
say "== S5 non-dead endpoint under .afk: run a silent foreground sleep so the endpoint reads ambiguous on an unchanged pane"
date +%s > "$ST/.afk"; touch "$ST/$ID.control-parked"
tmux -S "$S" send-keys -t "$W" 'set +o emacs; stty -echo; clear' C-m; sleep 2
cycle "S5 absorb the settled pane under .afk" 10 0
tmux -S "$S" send-keys -t "$W" 'sleep 900' C-m; sleep 2
say "agent state now: $(astate) (pane unchanged)"; backdate_park
ESC=1 cycle "S5 ambiguous endpoint at threshold under .afk (expect quiet, no escalation)" 15 0
tmux -S "$S" send-keys -t "$W" C-c; sleep 1; tmux -S "$S" send-keys -t "$W" 'stty echo; set -o emacs' C-m; rm -f "$ST/.afk"
say "== S6 switch OFF: same stopped worker"
rm -f "$LAB/config/control-park-stale-bound"; touch "$ST/$ID.control-parked"; say "park=$(park) agent=$(astate)"
cycle "S6 churn, switch off (expect plain 'stale:' wake)" 12 1
cycle "S6 churn again, switch off (expect another plain wake)" 12 1
: > "$LAB/config/control-park-stale-bound"
say "== S2 fm-control relaunch drops the record"; say "before: park=$(park)"
"$LAB/bin/fm-control.sh" "$ID" relaunch --note "lab relaunch" 2>&1 | tail -3
say "after relaunch: park=$(park) agent=$(astate)"; sleep 8; pane 3
"$LAB/bin/fm-control.sh" "$ID" exit 2>&1 | tail -1; say "after exit: park=$(park)"
say "== S2b direct fm-spawn.sh --relaunch"
"$LAB/bin/fm-spawn.sh" "$ID" --relaunch 2>&1 | tail -3
say "after fm-spawn --relaunch: park=$(park) agent=$(astate)"; sleep 8
"$LAB/bin/fm-control.sh" "$ID" exit 2>&1 | tail -1; say "after exit: park=$(park)"
say "== S3 fm-teardown removes the record"
"$LAB/bin/fm-teardown.sh" "$ID" 2>&1 | tail -4
say "after teardown: park=$(park)"
say DONE
