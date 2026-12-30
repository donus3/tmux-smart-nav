#!/usr/bin/env bash
# Unified single-UI omni-finder for tmux-smart-nav:
# One keymap, one tabbed fzf popup for Files, URLs, Git SHAs, Fenced Code,
# Output Blocks, Single Lines, AI Agents, and seamless Ctrl-v Vim Visual Copy.
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PANE_ID="${1:?missing pane_id}"
PANE_CWD="${2:-$PWD}"
START_MODE="${3:-all}"

PICKER="$SCRIPT_DIR/picker.py"
COPIER="$SCRIPT_DIR/smart-copy.sh"
AGENT_SCRIPT="$SCRIPT_DIR/agent-status.sh"
VIM_COPY="$SCRIPT_DIR/vim-copy.sh"

# Read optional tmux configuration
SCROLLBACK="$(tmux show-option -gqv @smart_nav_scrollback 2>/dev/null || true)"
EDITOR_CMD="$(tmux show-option -gqv @smart_nav_editor 2>/dev/null || true)"
[ -n "$EDITOR_CMD" ] || EDITOR_CMD="${EDITOR:-nvim}"

CACHE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/tmux-smart-nav.XXXXXX")"
trap 'rm -rf "$CACHE_DIR"' EXIT

export SMART_NAV_PICKER="$PICKER"
export SMART_NAV_PANE_ID="$PANE_ID"
export SMART_NAV_PANE_CWD="$PANE_CWD"
export SMART_NAV_SCROLLBACK="${SCROLLBACK:-1500}"
export SMART_NAV_CACHE_DIR="$CACHE_DIR"
export SMART_NAV_AGENT_SCRIPT="$AGENT_SCRIPT"
export SMART_NAV_VIM_COPY="$VIM_COPY"

# Load initial items; if 'all' is empty, gracefully fall back to 'block' then 'agent'
ACTIVE_MODE="$START_MODE"
initial_items="$(python3 "$PICKER" "$PANE_ID" "$PANE_CWD" "$ACTIVE_MODE")"
if [ -z "$initial_items" ] && [ "$ACTIVE_MODE" = "all" ]; then
  block_items="$(python3 "$PICKER" "$PANE_ID" "$PANE_CWD" block)"
  if [ -n "$block_items" ]; then
    ACTIVE_MODE="block"
    initial_items="$block_items"
  else
    agent_items="$(python3 "$PICKER" "$PANE_ID" "$PANE_CWD" agent)"
    if [ -n "$agent_items" ]; then
      ACTIVE_MODE="agent"
      initial_items="$agent_items"
    fi
  fi
fi

if [ -z "$initial_items" ]; then
  tmux display-message "smart-nav: nothing found in pane"
  exit 0
fi

# Precompute headers for zero-latency tab switching
HDR_ALL="$(python3 "$PICKER" header all)"
HDR_FILE="$(python3 "$PICKER" header file)"
HDR_URL="$(python3 "$PICKER" header url)"
HDR_GIT="$(python3 "$PICKER" header git)"
HDR_CODE="$(python3 "$PICKER" header code)"
HDR_BLOCK="$(python3 "$PICKER" header block)"
HDR_LINE="$(python3 "$PICKER" header line)"
HDR_AGENT="$(python3 "$PICKER" header agent)"

prompt_for_mode() {
  case "$1" in
    all)   printf '🔍 all> ' ;;
    file)  printf '📄 file> ' ;;
    url)   printf '🔗 url> ' ;;
    git)   printf '🌿 git> ' ;;
    code)  printf '💻 code> ' ;;
    block) printf '📋 block> ' ;;
    line)  printf '📝 line> ' ;;
    agent) printf '🤖 agent> ' ;;
    *)     printf '🔍 all> ' ;;
  esac
}

header_for_mode() {
  case "$1" in
    all)   printf '%s' "$HDR_ALL" ;;
    file)  printf '%s' "$HDR_FILE" ;;
    url)   printf '%s' "$HDR_URL" ;;
    git)   printf '%s' "$HDR_GIT" ;;
    code)  printf '%s' "$HDR_CODE" ;;
    block) printf '%s' "$HDR_BLOCK" ;;
    line)  printf '%s' "$HDR_LINE" ;;
    agent) printf '%s' "$HDR_AGENT" ;;
    *)     printf '%s' "$HDR_ALL" ;;
  esac
}

INIT_PROMPT="$(prompt_for_mode "$ACTIVE_MODE")"
INIT_HEADER="$(header_for_mode "$ACTIVE_MODE")"

out="$(printf '%s\n' "$initial_items" | fzf \
  --ansi \
  --multi \
  --delimiter=$'\t' \
  --with-nth='1,2' \
  --no-sort \
  --cycle \
  --info=inline-right \
  --header-first \
  --prompt="$INIT_PROMPT" \
  --header="$INIT_HEADER" \
  --expect='enter,ctrl-y,ctrl-i,ctrl-o,ctrl-v' \
  --bind "ctrl-a:change-prompt(🔍 all> )+change-header(${HDR_ALL})+reload(python3 \"\$SMART_NAV_PICKER\" \"\$SMART_NAV_PANE_ID\" \"\$SMART_NAV_PANE_CWD\" all)" \
  --bind "ctrl-f:change-prompt(📄 file> )+change-header(${HDR_FILE})+reload(python3 \"\$SMART_NAV_PICKER\" \"\$SMART_NAV_PANE_ID\" \"\$SMART_NAV_PANE_CWD\" file)" \
  --bind "ctrl-u:change-prompt(🔗 url> )+change-header(${HDR_URL})+reload(python3 \"\$SMART_NAV_PICKER\" \"\$SMART_NAV_PANE_ID\" \"\$SMART_NAV_PANE_CWD\" url)" \
  --bind "ctrl-g:change-prompt(🌿 git> )+change-header(${HDR_GIT})+reload(python3 \"\$SMART_NAV_PICKER\" \"\$SMART_NAV_PANE_ID\" \"\$SMART_NAV_PANE_CWD\" git)" \
  --bind "ctrl-k:change-prompt(💻 code> )+change-header(${HDR_CODE})+reload(python3 \"\$SMART_NAV_PICKER\" \"\$SMART_NAV_PANE_ID\" \"\$SMART_NAV_PANE_CWD\" code)" \
  --bind "ctrl-b:change-prompt(📋 block> )+change-header(${HDR_BLOCK})+reload(python3 \"\$SMART_NAV_PICKER\" \"\$SMART_NAV_PANE_ID\" \"\$SMART_NAV_PANE_CWD\" block)" \
  --bind "ctrl-l:change-prompt(📝 line> )+change-header(${HDR_LINE})+reload(python3 \"\$SMART_NAV_PICKER\" \"\$SMART_NAV_PANE_ID\" \"\$SMART_NAV_PANE_CWD\" line)" \
  --bind "ctrl-t:change-prompt(🤖 agent> )+change-header(${HDR_AGENT})+reload(python3 \"\$SMART_NAV_PICKER\" \"\$SMART_NAV_PANE_ID\" \"\$SMART_NAV_PANE_CWD\" agent)" \
  --bind 'ctrl-s:toggle+down' \
  --bind "ctrl-x:execute-silent(test {3} = AGENT && \"\$SMART_NAV_AGENT_SCRIPT\" set clear {4})+reload(python3 \"\$SMART_NAV_PICKER\" \"\$SMART_NAV_PANE_ID\" \"\$SMART_NAV_PANE_CWD\" agent)+change-prompt(🤖 agent> )+change-header(${HDR_AGENT})" \
  --bind "ctrl-d:execute-silent(\"\$SMART_NAV_AGENT_SCRIPT\" clear-all-done)+reload(python3 \"\$SMART_NAV_PICKER\" \"\$SMART_NAV_PANE_ID\" \"\$SMART_NAV_PANE_CWD\" agent)+change-prompt(🤖 agent> )+change-header(${HDR_AGENT})" \
  --bind 'ctrl-/:toggle-preview' \
  --bind 'alt-j:preview-down,alt-k:preview-up,pgdn:preview-half-page-down,pgup:preview-half-page-up' \
  --preview-window='down:55%:wrap' \
  --preview 'python3 "$SMART_NAV_PICKER" preview {3} {4} {5} "$SMART_NAV_PANE_CWD"' \
)" || exit 0

key="$(printf '%s\n' "$out" | sed -n '1p')"
if [ "$key" = "ctrl-v" ]; then
  printf -v q_vim '%q' "$VIM_COPY"
  printf -v q_pane '%q' "$PANE_ID"
  tmux run-shell -b "tmux display-popup -C 2>/dev/null || true; tmux display-popup -E -w 100% -h 100% -B -- $q_vim $q_pane"
  exit 0
fi

rows="$(printf '%s\n' "$out" | sed '1d')"
[ -n "$rows" ] || exit 0

open_url() {
  if command -v open >/dev/null 2>&1; then
    open "$1" >/dev/null 2>&1 &
  elif command -v xdg-open >/dev/null 2>&1; then
    nohup xdg-open "$1" >/dev/null 2>&1 &
  elif command -v wslview >/dev/null 2>&1; then
    nohup wslview "$1" >/dev/null 2>&1 &
  fi
}

jump_to_pane() {
  local target_pane="$1"
  [ -n "$target_pane" ] || return 1
  tmux switch-client -t "$target_pane" 2>/dev/null \
    || { tmux select-window -t "$target_pane" 2>/dev/null && tmux select-pane -t "$target_pane" 2>/dev/null; }
}

open_file_in_tmux() {
  local mode="$1" target="$2" lno="$3"
  local ed_base
  ed_base="$(basename "${EDITOR_CMD%% *}")"

  local -a ed_cmd=()
  case "$ed_base" in
    code|code-insiders|cursor|codium|subl)
      if [ -n "$lno" ]; then
        ed_cmd=("$EDITOR_CMD" -g "${target}:${lno}")
      else
        ed_cmd=("$EDITOR_CMD" "$target")
      fi
      nohup "${ed_cmd[@]}" >/dev/null 2>&1 &
      tmux display-message "Opened in $ed_base: $target"
      return
      ;;
    hx|helix)
      if [ -n "$lno" ]; then
        ed_cmd=("$EDITOR_CMD" "${target}:${lno}")
      else
        ed_cmd=("$EDITOR_CMD" "$target")
      fi
      ;;
    *)
      if [ -n "$lno" ]; then
        ed_cmd=("$EDITOR_CMD" "+${lno}" "$target")
      else
        ed_cmd=("$EDITOR_CMD" "$target")
      fi
      ;;
  esac

  if [ "$mode" = "window" ]; then
    tmux new-window -c "$PANE_CWD" -- "${ed_cmd[@]}"
  else
    tmux split-window -h -t "$PANE_ID" -c "$PANE_CWD" -- "${ed_cmd[@]}"
  fi
}

# Build combined payload file for copy / insert across any mix of item kinds
build_payload_file() {
  local out_file="$1" join_sep="$2"
  : > "$out_file"
  local first_item=1
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    IFS=$'\t' read -r _badge _disp kind target meta <<< "$row"
    if [ "$first_item" -eq 0 ]; then
      printf '%b' "$join_sep" >> "$out_file"
    fi
    case "$kind" in
      CODE|BLOCK|LINE)
        [ -f "$target" ] && cat "$target" >> "$out_file"
        ;;
      FILE)
        if [ -n "$meta" ]; then
          printf '%s:%s' "$target" "$meta" >> "$out_file"
        else
          printf '%s' "$target" >> "$out_file"
        fi
        ;;
      *)
        printf '%s' "$target" >> "$out_file"
        ;;
    esac
    first_item=0
  done <<< "$rows"
}

copy_selected() {
  local payload="$CACHE_DIR/payload.txt"
  build_payload_file "$payload" '\n'
  [ -s "$payload" ] || return 0
  "$COPIER" < "$payload"
  local nlines
  nlines="$(python3 -c 'import sys; s=open(sys.argv[1]).read(); print(len(s.splitlines()) or 1)' "$payload")"
  if [ "$nlines" -eq 1 ]; then
    local preview_txt
    preview_txt="$(head -c 80 "$payload")"
    tmux display-message "Copied: $preview_txt"
  else
    tmux display-message "Copied (${nlines}L)"
  fi
}

insert_selected() {
  local payload="$CACHE_DIR/payload.txt"
  # Use newline separator if any item is multi-line block/code, otherwise space
  local sep=' '
  if printf '%s\n' "$rows" | awk -F'\t' '$3=="CODE" || $3=="BLOCK" || $3=="LINE" { found=1 } END { exit !found }'; then
    sep='\n'
  fi
  build_payload_file "$payload" "$sep"
  [ -s "$payload" ] || return 0
  tmux load-buffer -b _smart_nav_paste "$payload"
  tmux paste-buffer -d -p -b _smart_nav_paste -t "$PANE_ID"
}

case "$key" in
  ctrl-y)
    copy_selected
    ;;
  ctrl-i)
    insert_selected
    ;;
  ctrl-o)
    while IFS= read -r row; do
      [ -n "$row" ] || continue
      IFS=$'\t' read -r _badge _disp kind target meta <<< "$row"
      case "$kind" in
        FILE)  open_file_in_tmux window "$target" "$meta" ;;
        URL)   open_url "$target"; tmux display-message "Opened: $target" ;;
        GIT)   tmux new-window -c "$PANE_CWD" -- sh -c 'git -C "$1" show --color=always "$2" | less -R' _ "$PANE_CWD" "$target" ;;
        AGENT) jump_to_pane "$target" ;;
        CODE|BLOCK|LINE) copy_selected; break ;;
      esac
    done <<< "$rows"
    ;;
  enter|"")
    # Check if selection is purely copyable text items (CODE/BLOCK/LINE) -> copy all together cleanly
    if printf '%s\n' "$rows" | awk -F'\t' '$3!="CODE" && $3!="BLOCK" && $3!="LINE" { bad=1 } END { exit bad }'; then
      copy_selected
    else
      while IFS= read -r row; do
        [ -n "$row" ] || continue
        IFS=$'\t' read -r _badge _disp kind target meta <<< "$row"
        case "$kind" in
          FILE)  open_file_in_tmux split "$target" "$meta" ;;
          URL)   open_url "$target"; tmux display-message "Opened: $target" ;;
          GIT)   git -C "$PANE_CWD" show --color=always "$target" | less -R ;;
          AGENT) jump_to_pane "$target" ;;
          CODE|BLOCK|LINE)
            if [ -f "$target" ]; then
              "$COPIER" < "$target"
              tmux display-message "Copied (${meta}L)"
            fi
            ;;
        esac
      done <<< "$rows"
    fi
    ;;
esac
