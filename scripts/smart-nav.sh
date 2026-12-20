#!/usr/bin/env bash
# Interactive fzf UI for tmux-smart-nav
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PANE_ID="${1:?missing pane_id}"
PANE_CWD="${2:-$PWD}"

PICKER="$SCRIPT_DIR/picker.py"
COPIER="$SCRIPT_DIR/smart-copy.sh"

out="$(python3 "$PICKER" "$PANE_ID" "$PANE_CWD" all | fzf \
  --ansi \
  --delimiter=$'\t' \
  --with-nth='1,2' \
  --no-sort \
  --prompt='🔍  ' \
  --header='Enter: open | ^y: copy | ^i: insert | ^o: new win | ^a all ^f files ^u urls ^g git' \
  --expect='enter,ctrl-y,ctrl-i,ctrl-o' \
  --bind "ctrl-a:change-prompt(🔍  )+reload(python3 '$PICKER' '$PANE_ID' '$PANE_CWD' all)" \
  --bind "ctrl-f:change-prompt(📄  )+reload(python3 '$PICKER' '$PANE_ID' '$PANE_CWD' file)" \
  --bind "ctrl-u:change-prompt(🔗  )+reload(python3 '$PICKER' '$PANE_ID' '$PANE_CWD' url)" \
  --bind "ctrl-g:change-prompt(🌿  )+reload(python3 '$PICKER' '$PANE_ID' '$PANE_CWD' git)" \
  --preview-window='right:55%:wrap' \
  --preview "python3 '$PICKER' preview {3} {4} {5} '$PANE_CWD'" \
)" || exit 0

key="$(printf '%s\n' "$out" | sed -n '1p')"
row="$(printf '%s\n' "$out" | sed -n '2p')"
[ -n "$row" ] || exit 0

IFS=$'\t' read -r _badge disp kind target lno <<< "$row"

copy_val="$target"
[ "$kind" = "FILE" ] && [ -n "$lno" ] && copy_val="${target}:${lno}"

open_url() {
  if command -v open >/dev/null 2>&1; then
    open "$1" >/dev/null 2>&1 &
  elif command -v xdg-open >/dev/null 2>&1; then
    nohup xdg-open "$1" >/dev/null 2>&1 &
  fi
}

case "$key" in
  ctrl-y)
    printf '%s' "$copy_val" | "$COPIER"
    tmux display-message "Copied: $copy_val"
    ;;
  ctrl-i)
    tmux send-keys -t "$PANE_ID" -l "$copy_val"
    ;;
  ctrl-o)
    if [ "$kind" = "FILE" ]; then
      if [ -n "$lno" ]; then
        tmux new-window -c "$PANE_CWD" "nvim +${lno} '$target'"
      else
        tmux new-window -c "$PANE_CWD" "nvim '$target'"
      fi
    elif [ "$kind" = "URL" ]; then
      open_url "$target"
    elif [ "$kind" = "GIT" ]; then
      tmux new-window -c "$PANE_CWD" "git show --color=always '$target' | less -R"
    fi
    ;;
  enter|"")
    if [ "$kind" = "FILE" ]; then
      if [ -n "$lno" ]; then
        tmux split-window -h -t "$PANE_ID" -c "$PANE_CWD" "nvim +${lno} '$target'"
      else
        tmux split-window -h -t "$PANE_ID" -c "$PANE_CWD" "nvim '$target'"
      fi
    elif [ "$kind" = "URL" ]; then
      open_url "$target"
      tmux display-message "Opened: $target"
    elif [ "$kind" = "GIT" ]; then
      tmux display-popup -E -w 85% -h 80% -T " git show $target " "git -C '$PANE_CWD' show --color=always '$target' | less -R"
    fi
    ;;
esac
