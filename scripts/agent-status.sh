#!/usr/bin/env bash
# Event-driven tmux agent status tracker (zero polling).
# Usage:
#   agent-status.sh set <working|waiting|done|clear>
#   agent-status.sh clear-done [window_id]
#   agent-status.sh jump
#   agent-status.sh summary

set -u

[ -n "${TMUX:-}" ] || exit 0

cmd="${1:-}"
arg="${2:-}"

case "$cmd" in
  set)
    state="$arg"
    target="${TMUX_PANE:-}"
    [ -n "$target" ] || exit 0
    win_id="$(tmux display-message -p -t "$target" '#{window_id}' 2>/dev/null)" || exit 0

    case "$state" in
      working)
        tmux set-window-option -t "$win_id" @agent_status "working" 2>/dev/null
        ;;
      waiting)
        tmux set-window-option -t "$win_id" @agent_status "waiting" 2>/dev/null
        # Trigger terminal bell on pane tty if accessible so monitor-bell fires
        pane_tty="$(tmux display-message -p -t "$target" '#{pane_tty}' 2>/dev/null)"
        [ -w "$pane_tty" ] && printf '\a' > "$pane_tty" 2>/dev/null || true
        ;;
      done)
        # Only mark done if user isn't actively viewing this window
        win_active="$(tmux display-message -p -t "$win_id" '#{?#{&&:#{window_active},#{session_attached}},1,0}' 2>/dev/null)"
        if [ "$win_active" = "1" ]; then
          tmux set-window-option -u -t "$win_id" @agent_status 2>/dev/null
        else
          tmux set-window-option -t "$win_id" @agent_status "done" 2>/dev/null
        fi
        ;;
      clear)
        tmux set-window-option -u -t "$win_id" @agent_status 2>/dev/null
        ;;
    esac
    tmux refresh-client -S 2>/dev/null || true
    ;;

  clear-done)
    win_id="${arg:-$(tmux display-message -p '#{window_id}' 2>/dev/null)}"
    [ -n "$win_id" ] || exit 0
    cur="$(tmux show-window-option -qv -t "$win_id" @agent_status 2>/dev/null)"
    if [ "$cur" = "done" ]; then
      tmux set-window-option -u -t "$win_id" @agent_status 2>/dev/null
      tmux refresh-client -S 2>/dev/null || true
    fi
    ;;

  jump)
    # Priority 1: waiting, Priority 2: done
    target="$(tmux list-windows -a -F '#{@agent_status} #{session_name}:#{window_index}' 2>/dev/null | awk '$1=="waiting"{print $2; exit}')"
    if [ -z "$target" ]; then
      target="$(tmux list-windows -a -F '#{@agent_status} #{session_name}:#{window_index}' 2>/dev/null | awk '$1=="done"{print $2; exit}')"
    fi
    if [ -n "$target" ]; then
      tmux switch-client -t "$target" 2>/dev/null
    else
      tmux display-message "No agents waiting or done"
    fi
    ;;

  summary)
    counts="$(tmux list-windows -a -F '#{@agent_status}' 2>/dev/null | awk '
      $1=="waiting"{w++}
      $1=="working"{r++}
      $1=="done"{d++}
      END{
        out=""
        if (w>0) out=out sprintf("#[fg=#f6c177,bold]⏳%d#[nobold] ", w)
        if (r>0) out=out sprintf("#[fg=#9ccfd8]⚙%d ", r)
        if (d>0) out=out sprintf("#[fg=#7fd88f]✓%d ", d)
        printf "%s", out
      }')"
    if [ -n "$counts" ]; then
      printf '#[fg=#253650,bg=#{@thm_mantle}]#[bg=#253650] %s#[fg=#253650,bg=#{@thm_mantle}]' "$counts"
    fi
    ;;
esac
