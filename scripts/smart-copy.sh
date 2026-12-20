#!/usr/bin/env bash
# Cross-platform clipboard writer (Wayland, X11, macOS, plus tmux buffer).
set -euo pipefail

data="$(cat)"
[ -n "$data" ] || exit 0

# Always load into tmux paste buffer
printf '%s' "$data" | tmux load-buffer - 2>/dev/null || true

if [ -n "${WAYLAND_DISPLAY:-}" ] && command -v wl-copy >/dev/null 2>&1; then
  printf '%s' "$data" | wl-copy
elif [ -n "${DISPLAY:-}" ] && command -v xclip >/dev/null 2>&1; then
  printf '%s' "$data" | xclip -selection clipboard
elif command -v pbcopy >/dev/null 2>&1; then
  printf '%s' "$data" | pbcopy
fi
