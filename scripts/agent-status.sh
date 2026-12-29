#!/usr/bin/env bash
# Event-driven tmux AI agent status tracker (zero polling).
# Tracks per-pane status (@agent_pane_status) and rolls up to window badge (@agent_status).
# Usage:
#   agent-status.sh set <working|waiting|done|clear> [pane_id]
#   agent-status.sh clear-done [window_id]
#   agent-status.sh clear-all-done
#   agent-status.sh jump
#   agent-status.sh list          (interactive fzf dashboard with live pane preview)
#   agent-status.sh list-rows     (internal: TSV rows for fzf dashboard)
#   agent-status.sh badge [window_id]
#   agent-status.sh summary

set -u

[ -n "${TMUX:-}" ] || exit 0

SCRIPT_PATH="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
cmd="${1:-}"
arg="${2:-}"
arg3="${3:-}"

# Roll up pane-level @agent_pane_status into window-level @agent_status
# Priority: waiting > done > working > (unset)
sync_window_status() {
  local win_id="$1"
  [ -n "$win_id" ] || return 0
  local rolled
  rolled="$(tmux list-panes -t "$win_id" -F '#{@agent_pane_status}' 2>/dev/null | awk '
    $0=="waiting"{w=1}
    $0=="done"{d=1}
    $0=="working"{r=1}
    END{
      if (w) print "waiting"
      else if (d) print "done"
      else if (r) print "working"
    }')"
  if [ -n "$rolled" ]; then
    tmux set-window-option -t "$win_id" @agent_status "$rolled" 2>/dev/null || true
  else
    tmux set-window-option -u -t "$win_id" @agent_status 2>/dev/null || true
  fi
}

send_desktop_notify() {
  local title="$1" body="$2"
  local enabled
  enabled="$(tmux show-option -gqv @smart_nav_notify 2>/dev/null || true)"
  [ "$enabled" = "on" ] || return 0
  if command -v notify-send >/dev/null 2>&1; then
    notify-send -a "tmux-smart-nav" "$title" "$body" >/dev/null 2>&1 &
  elif command -v osascript >/dev/null 2>&1; then
    osascript -e "display notification \"$body\" with title \"$title\"" >/dev/null 2>&1 &
  fi
}

jump_to_pane() {
  local target_pane="$1"
  [ -n "$target_pane" ] || return 1
  tmux switch-client -t "$target_pane" 2>/dev/null \
    || { tmux select-window -t "$target_pane" 2>/dev/null && tmux select-pane -t "$target_pane" 2>/dev/null; }
}

case "$cmd" in
  set)
    state="$arg"
    target="${arg3:-${TMUX_PANE:-}}"
    [ -n "$target" ] || exit 0
    win_id="$(tmux display-message -p -t "$target" '#{window_id}' 2>/dev/null)" || exit 0
    now="$(date +%s)"

    case "$state" in
      working)
        tmux set-option -p -t "$target" @agent_pane_status "working" 2>/dev/null
        tmux set-option -p -t "$target" @agent_pane_ts "$now" 2>/dev/null
        ;;
      waiting)
        tmux set-option -p -t "$target" @agent_pane_status "waiting" 2>/dev/null
        tmux set-option -p -t "$target" @agent_pane_ts "$now" 2>/dev/null
        # Trigger terminal bell on pane tty if accessible so monitor-bell fires
        pane_tty="$(tmux display-message -p -t "$target" '#{pane_tty}' 2>/dev/null)"
        [ -n "$pane_tty" ] && [ -w "$pane_tty" ] && printf '\a' > "$pane_tty" 2>/dev/null || true
        # Optional desktop notification if pane is not actively focused
        pane_focused="$(tmux display-message -p -t "$target" '#{?#{&&:#{pane_active},#{&&:#{window_active},#{session_attached}}},1,0}' 2>/dev/null)"
        if [ "$pane_focused" != "1" ]; then
          loc="$(tmux display-message -p -t "$target" '#{session_name}:#{window_index} (#{window_name})' 2>/dev/null)"
          send_desktop_notify "Agent waiting for input" "$loc"
        fi
        ;;
      done)
        # Only mark done if user isn't actively viewing this exact pane
        pane_focused="$(tmux display-message -p -t "$target" '#{?#{&&:#{pane_active},#{&&:#{window_active},#{session_attached}}},1,0}' 2>/dev/null)"
        if [ "$pane_focused" = "1" ]; then
          tmux set-option -p -u -t "$target" @agent_pane_status 2>/dev/null
          tmux set-option -p -u -t "$target" @agent_pane_ts 2>/dev/null
        else
          tmux set-option -p -t "$target" @agent_pane_status "done" 2>/dev/null
          tmux set-option -p -t "$target" @agent_pane_ts "$now" 2>/dev/null
        fi
        ;;
      clear)
        tmux set-option -p -u -t "$target" @agent_pane_status 2>/dev/null
        tmux set-option -p -u -t "$target" @agent_pane_ts 2>/dev/null
        ;;
    esac

    sync_window_status "$win_id"
    tmux refresh-client -S 2>/dev/null || true
    ;;

  clear-done)
    win_id="${arg:-$(tmux display-message -p '#{window_id}' 2>/dev/null)}"
    [ -n "$win_id" ] || exit 0
    changed=0
    while IFS=$'\t' read -r pid st; do
      if [ "$st" = "done" ]; then
        tmux set-option -p -u -t "$pid" @agent_pane_status 2>/dev/null || true
        tmux set-option -p -u -t "$pid" @agent_pane_ts 2>/dev/null || true
        changed=1
      fi
    done < <(tmux list-panes -t "$win_id" -F $'#{pane_id}\t#{@agent_pane_status}' 2>/dev/null)

    win_st="$(tmux show-option -wqv -t "$win_id" @agent_status 2>/dev/null || true)"
    if [ "$changed" -eq 1 ] || [ "$win_st" = "done" ]; then
      sync_window_status "$win_id"
      tmux refresh-client -S 2>/dev/null || true
    fi
    ;;

  clear-all-done)
    while IFS=$'\t' read -r pid wid st; do
      if [ "$st" = "done" ]; then
        tmux set-option -p -u -t "$pid" @agent_pane_status 2>/dev/null || true
        tmux set-option -p -u -t "$pid" @agent_pane_ts 2>/dev/null || true
        sync_window_status "$wid"
      fi
    done < <(tmux list-panes -a -F $'#{pane_id}\t#{window_id}\t#{@agent_pane_status}' 2>/dev/null)
    tmux refresh-client -S 2>/dev/null || true
    ;;

  jump)
    cur_pane="$(tmux display-message -p '#{pane_id}' 2>/dev/null || true)"
    # Priority 1: waiting (other pane first, then current), Priority 2: done
    target="$(tmux list-panes -a -F $'#{@agent_pane_status}\t#{pane_id}\t#{@agent_pane_ts}' 2>/dev/null | awk -F'\t' -v cur="$cur_pane" '
      $1=="waiting" { if ($2 != cur) w_other[++wo]=$2; else w_cur=$2 }
      $1=="done"    { if ($2 != cur) d_other[++do_]=$2; else d_cur=$2 }
      END {
        if (wo > 0) print w_other[1]
        else if (do_ > 0) print d_other[1]
        else if (w_cur != "") print w_cur
        else if (d_cur != "") print d_cur
      }')"
    if [ -n "$target" ]; then
      jump_to_pane "$target"
    else
      tmux display-message "No agents waiting or done"
    fi
    ;;

  list-rows)
    python3 - <<'PY'
import os, subprocess, time

now = int(time.time())
proc = subprocess.run(
    [
        "tmux", "list-panes", "-a", "-F",
        "#{@agent_pane_status}\t#{@agent_pane_ts}\t#{pane_id}\t#{session_name}:#{window_index}.#{pane_index}\t#{window_name}\t#{pane_current_path}"
    ],
    capture_output=True, text=True,
)
if proc.returncode != 0:
    raise SystemExit(0)

prio = {"waiting": 0, "done": 1, "working": 2}
badges = {
    "waiting": "\033[1;33m⏳ WAIT\033[0m",
    "done":    "\033[1;32m✓  DONE\033[0m",
    "working": "\033[1;36m⚙  WORK\033[0m",
}

def fmt_age(ts_str: str) -> str:
    if not ts_str.isdigit():
        return "   "
    delta = max(0, now - int(ts_str))
    if delta < 60:
        return f"{delta:2d}s"
    if delta < 3600:
        return f"{delta // 60:2d}m"
    return f"{delta // 3600:2d}h"

rows = []
for line in proc.stdout.splitlines():
    cols = line.split("\t")
    if len(cols) < 6:
        continue
    st, ts, pid, loc, wname, cwd = cols[:6]
    if st not in prio:
        continue
    ts_int = int(ts) if ts.isdigit() else now
    rows.append((prio[st], ts_int, st, ts, pid, loc, wname, cwd))

rows.sort(key=lambda r: (r[0], r[1]))
for _, _, st, ts, pid, loc, wname, cwd in rows:
    proj = os.path.basename(cwd.rstrip("/")) or cwd
    age = fmt_age(ts)
    disp = f"{loc}  \033[2m({age})\033[0m  {wname}  \033[2m[{proj}]\033[0m"
    print(f"{badges[st]}\t{disp}\t{pid}")
PY
    ;;

  list)
    rows="$("$SCRIPT_PATH" list-rows)"
    if [ -z "$rows" ]; then
      tmux display-message "No active AI agents tracked across sessions"
      exit 0
    fi
    export SMART_NAV_AGENT_SCRIPT="$SCRIPT_PATH"
    out="$(printf '%s\n' "$rows" | fzf \
      --ansi \
      --delimiter=$'\t' \
      --with-nth='1,2' \
      --no-sort \
      --cycle \
      --info=inline-right \
      --prompt='🤖 agents> ' \
      --header='Enter: jump | ^x: clear selected | ^d: clear all done | ^r: refresh | ^/: preview' \
      --expect='enter' \
      --bind 'ctrl-x:execute-silent("$SMART_NAV_AGENT_SCRIPT" set clear {3})+reload("$SMART_NAV_AGENT_SCRIPT" list-rows)' \
      --bind 'ctrl-d:execute-silent("$SMART_NAV_AGENT_SCRIPT" clear-all-done)+reload("$SMART_NAV_AGENT_SCRIPT" list-rows)' \
      --bind 'ctrl-r:reload("$SMART_NAV_AGENT_SCRIPT" list-rows)' \
      --bind 'ctrl-/:toggle-preview' \
      --preview-window='down:60%:wrap' \
      --preview 'tmux capture-pane -ep -S -40 -t {3} 2>/dev/null | tail -n 35' \
    )" || exit 0

    row="$(printf '%s\n' "$out" | sed -n '2p')"
    [ -n "$row" ] || exit 0
    IFS=$'\t' read -r _badge _disp pid <<< "$row"
    [ -n "$pid" ] && jump_to_pane "$pid"
    ;;

  badge)
    win_id="${arg:-$(tmux display-message -p '#{window_id}' 2>/dev/null)}"
    [ -n "$win_id" ] || exit 0
    st="$(tmux show-option -wqv -t "$win_id" @agent_status 2>/dev/null || true)"
    case "$st" in
      waiting) printf '⏳' ;;
      working) printf '⚙' ;;
      done)    printf '✓' ;;
    esac
    ;;

  summary)
    # Count live panes (automatically ignores closed/killed panes)
    counts="$(tmux list-panes -a -F '#{@agent_pane_status}' 2>/dev/null | awk '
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
      style="$(tmux show-option -gqv @smart_nav_status_style 2>/dev/null || true)"
      bg="$(tmux show-option -gqv @smart_nav_status_bg 2>/dev/null || true)"
      bg="${bg:-#253650}"
      if [ "$style" = "plain" ]; then
        printf ' %s#[default]' "$counts"
      else
        # Gracefully fall back to default bg when Catppuccin @thm_mantle is unset
        printf '#[fg=%s,bg=#{?#{@thm_mantle},#{@thm_mantle},default}]#[bg=%s] %s#[fg=%s,bg=#{?#{@thm_mantle},#{@thm_mantle},default}]#[default]' \
          "$bg" "$bg" "$counts" "$bg"
      fi
    fi
    ;;
esac
