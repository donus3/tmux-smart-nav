#!/usr/bin/env bash
# tmux-smart-nav: Unified File (path:line), URL, Git SHA, and Smart Copy plugin.
CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Note: display-popup does not expand #{...} inside its shell command string,
# so we wrap with run-shell to expand #{pane_id} and #{pane_current_path} first.

# M-f (and prefix + F): Smart File / Link / Git navigator with live preview
tmux bind-key -n M-f run-shell -b \
  "tmux display-popup -E -w 90% -h 80% -T ' smart-nav ' \"$CURRENT_DIR/scripts/smart-nav.sh '#{pane_id}' '#{pane_current_path}'\""
tmux bind-key F run-shell -b \
  "tmux display-popup -E -w 90% -h 80% -T ' smart-nav ' \"$CURRENT_DIR/scripts/smart-nav.sh '#{pane_id}' '#{pane_current_path}'\""

# M-y (and prefix + Y): Smart copy for code blocks / recent lines
tmux bind-key -n M-y run-shell -b \
  "tmux display-popup -E -w 85% -h 75% -T ' smart-copy ' \"$CURRENT_DIR/scripts/copy-block.sh '#{pane_id}'\""
tmux bind-key Y run-shell -b \
  "tmux display-popup -E -w 85% -h 75% -T ' smart-copy ' \"$CURRENT_DIR/scripts/copy-block.sh '#{pane_id}'\""

# M-v (and prefix + v): Vim visual copy with flash.nvim jump & full Vim motions
tmux bind-key -n M-v run-shell -b \
  "tmux display-popup -E -w 95% -h 90% -T ' vim-copy ' \"$CURRENT_DIR/scripts/vim-copy.sh '#{pane_id}'\""
tmux bind-key v run-shell -b \
  "tmux display-popup -E -w 95% -h 90% -T ' vim-copy ' \"$CURRENT_DIR/scripts/vim-copy.sh '#{pane_id}'\""

# M-a: Jump to next waiting/done AI agent window across all sessions
tmux bind-key -n M-a run-shell "$CURRENT_DIR/scripts/agent-status.sh jump"
