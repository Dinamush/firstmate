#!/usr/bin/env bash
# usage: drive.sh <bindir-root> <label> <kind> <pr-url|-> [teardown args]; real gh/glab/treehouse/tmux/tasks-axi
set -u
root=$1 label=$2 kind=$3 url=$4; shift 4
unset NO_MISTAKES_GATE_X FM_ROOT_OVERRIDE FM_STATE_OVERRIDE FM_DATA_OVERRIDE FM_CONFIG_OVERRIDE FM_PROJECTS_OVERRIDE TMUX
LAB=$(mktemp -d /tmp/fm-lab.XXXXXX)
"$WTROOT/bin/fm-lab-home.sh" create "$LAB" >/dev/null || exit 9
TD=$("$WTROOT/bin/fm-lab-home.sh" tmux-dir "$LAB"); export TMUX_TMPDIR=$TD
S="$TD/tmux-$(id -u)/default"
export TREEHOUSE_ROOT="$LAB/pool" FM_HOME="$LAB" 
mkdir -p "$LAB/shim"; printf '#!/bin/sh\nexit 0\n' > "$LAB/shim/no-mistakes"; chmod +x "$LAB/shim/no-mistakes"
export PATH="$LAB/shim:$PATH"
[ -n "${NOFORGE:-}" ] && export HTTPS_PROXY=http://127.0.0.1:9 https_proxy=http://127.0.0.1:9
g() { git -c user.email=t@t -c user.name=t "$@"; }
git init -q --bare -b main "$LAB/origin.git"; P="$LAB/projects/demo"
git clone -q "$LAB/origin.git" "$P" 2>/dev/null; (cd "$P"; git checkout -q -b main 2>/dev/null; g commit -q --allow-empty -m init; git push -q -u origin main; git remote set-head origin main)
WT=$(cd "$P" && treehouse get --lease --lease-holder task-x1 2>/dev/null)
(cd "$WT"; git checkout -q -b fm/task-x1; echo hi > f; git add f; g commit -q -m work; [ -n "${NOPUSH:-}" ] || git push -q origin fm/task-x1 2>/dev/null)
tmux new-session -d -s firstmate -n fm-task-x1 -c "$WT" 'sleep 600'
[ $kind = scout ] && { mkdir -p "$LAB/data/task-x1"; echo r > "$LAB/data/task-x1/report.md"; }
printf '%s\n' '# Backlog' '' '## In flight' '' '## Queued' '' '## Done' > "$LAB/data/backlog.md"
tasks-axi add task-x1 "demo" --kind $kind --file "$LAB/data/backlog.md" >/dev/null; tasks-axi start task-x1 --file "$LAB/data/backlog.md" >/dev/null
{ printf '%s\n' window=firstmate:fm-task-x1 endpoint_task_id=task-x1 worktree=$WT project=$P kind=$kind mode=no-mistakes spawn_gen=g1; [ "$url" = - ] || echo pr=$url; } > "$LAB/state/task-x1.meta"
[ $kind = scout ] && "$root/bin/fm-captain-hold.sh" complete task-x1 --none
echo "=== $label"; echo "recorded pr: $url   kind=$kind  branch pushed: $([ -n "${NOPUSH:-}" ] && echo no || echo yes)"
echo "\$ bin/fm-teardown.sh task-x1 $*"
st=$(date +%s); "$root/bin/fm-teardown.sh" task-x1 "$@" 2>&1 | sed "s#$LAB#\$LAB#g"; rc=${PIPESTATUS[0]}
echo "exit=$rc  ($(( $(date +%s)-st ))s)"
echo "after: record=$([ -e "$LAB/state/task-x1.meta" ] && echo kept || echo removed) worker-window=$(tmux list-windows -t firstmate >/dev/null 2>&1 && echo alive || echo gone) work-file=$([ -e "$WT/f" ] && echo present || echo returned) backlog=$(tasks-axi show task-x1 --file "$LAB/data/backlog.md" | sed -n 's/^  state: *//p')"
echo
[ -S "$S" ] && tmux -S "$S" kill-server 2>/dev/null
"$WTROOT/bin/fm-lab-home.sh" teardown "$LAB" >/dev/null; rm -rf "$LAB"
