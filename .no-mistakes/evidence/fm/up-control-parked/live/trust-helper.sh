#!/usr/bin/env bash
# Lab-only fallback: answer Claude's session-scoped "add directory" trust prompt in the lab worker pane.
n=0
until R=$(ls -d /tmp/fmlab.*/ 2>/dev/null | head -1) && [ -n "$R" ] && ls "$R"home/state/*.meta >/dev/null 2>&1; do sleep 2; done
D=$(sed -n 's/^tmux_dir=//p' "$R.fm-live-lab"); S=$D/tmux-$(id -u)/default
while [ -d "$R" ] && [ -S "$S" ]; do
  W=$(sed -n 's/^window=//p' "$R"home/state/*.meta 2>/dev/null | head -1)
  if [ -n "$W" ] && env -u TMUX tmux -S "$S" capture-pane -p -t "$W" 2>/dev/null | grep -q 'Yes, add it'; then
    env -u TMUX tmux -S "$S" send-keys -t "$W" Down; sleep 1; env -u TMUX tmux -S "$S" send-keys -t "$W" Enter; n=$((n+1))
    echo "$(date -u +%H:%M:%SZ) answered trust prompt $n"
  fi
  sleep 3
done
echo "answered=$n"
