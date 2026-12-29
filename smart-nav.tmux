#!/usr/bin/env bash
# tmux-smart-nav: One keymap, one unified UI for Files, URLs, Git SHAs,
# Fenced Code, Output Blocks, Lines, AI Agents, and Vim Visual Copy.
CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

get_tmux_option() {
  local option="$1" default_value="$2" value
  value="$(tmux show-option -gqv "$option" 2>/dev/null || true)"
  if [ -z "$value" ]; then
    printf '%s' "$default_value"
  else
    printf '%s' "$value"
  fi
}

printf -v Q_DIR '%q' "$CURRENT_DIR"

bind_if_enabled() {
  local table="$1" key="$2" cmd="$3"
  [ -n "$key" ] && [ "$key" != "off" ] && [ "$key" != "none" ] || return 0
  if [ "$table" = "root" ]; then
    tmux bind-key -n "$key" run-shell -b "$cmd"
  else
    tmux bind-key "$key" run-shell -b "$cmd"
  fi
}

# Primary unified UI (all finding types + Ctrl-v Vim Copy in one popup)
NAV_CMD="tmux display-popup -E -w 90% -h 82% -T ' smart-nav ' -- ${Q_DIR}/scripts/smart-nav.sh #{q:pane_id} #{q:pane_current_path} all"
bind_if_enabled root   "$(get_tmux_option @smart_nav_root_key 'M-f')" "$NAV_CMD"
bind_if_enabled prefix "$(get_tmux_option @smart_nav_key 'F')"        "$NAV_CMD"

# Optional direct-jump shortcuts (disabled by default for a clean single-keymap setup;
# enable all with `set -g @smart_nav_extra_keys 'on'` or set individual @smart_nav_*_key options)
EXTRA="$(get_tmux_option @smart_nav_extra_keys 'off')"
def_copy_root="off"; def_copy_key="off"
def_vim_root="off";  def_vim_key="off"
def_jump_root="off"; def_jump_key="off"
def_ag_root="off";   def_ag_key="off"
if [ "$EXTRA" = "on" ]; then
  def_copy_root="M-y"; def_copy_key="Y"
  def_vim_root="M-v";  def_vim_key="v"
  def_jump_root="M-a"; def_jump_key="a"
  def_ag_root="M-A";   def_ag_key="A"
fi

BLOCK_CMD="tmux display-popup -E -w 90% -h 82% -T ' smart-nav ' -- ${Q_DIR}/scripts/smart-nav.sh #{q:pane_id} #{q:pane_current_path} block"
VIM_CMD="tmux display-popup -E -w 95% -h 90% -T ' vim-copy ' -- ${Q_DIR}/scripts/vim-copy.sh #{q:pane_id}"
AGENT_JUMP_CMD="${Q_DIR}/scripts/agent-status.sh jump"
AGENT_LIST_CMD="tmux display-popup -E -w 90% -h 82% -T ' smart-nav ' -- ${Q_DIR}/scripts/smart-nav.sh #{q:pane_id} #{q:pane_current_path} agent"

bind_if_enabled root   "$(get_tmux_option @smart_nav_copy_root_key "$def_copy_root")"       "$BLOCK_CMD"
bind_if_enabled prefix "$(get_tmux_option @smart_nav_copy_key "$def_copy_key")"             "$BLOCK_CMD"
bind_if_enabled root   "$(get_tmux_option @smart_nav_vim_root_key "$def_vim_root")"         "$VIM_CMD"
bind_if_enabled prefix "$(get_tmux_option @smart_nav_vim_key "$def_vim_key")"               "$VIM_CMD"
bind_if_enabled root   "$(get_tmux_option @smart_nav_agent_jump_root_key "$def_jump_root")" "$AGENT_JUMP_CMD"
bind_if_enabled prefix "$(get_tmux_option @smart_nav_agent_jump_key "$def_jump_key")"       "$AGENT_JUMP_CMD"
bind_if_enabled root   "$(get_tmux_option @smart_nav_agent_list_root_key "$def_ag_root")"   "$AGENT_LIST_CMD"
bind_if_enabled prefix "$(get_tmux_option @smart_nav_agent_list_key "$def_ag_key")"         "$AGENT_LIST_CMD"
