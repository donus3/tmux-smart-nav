#!/usr/bin/env bash
# Cross-platform clipboard writer (Wayland, X11, macOS, WSL, OSC 52 + tmux buffer).
set -euo pipefail

TMPBUF="$(mktemp "${TMPDIR:-/tmp}/tmux-smart-copy.XXXXXX")"
trap 'rm -f "$TMPBUF"' EXIT

cat > "$TMPBUF"
[ -s "$TMPBUF" ] || exit 0

# Load into tmux paste buffer (use -w for OSC 52 propagation to host terminal on tmux >= 3.2)
if [ -n "${TMUX:-}" ]; then
  tmux load-buffer -w "$TMPBUF" 2>/dev/null || tmux load-buffer "$TMPBUF" 2>/dev/null || true
fi

if [ -n "${WAYLAND_DISPLAY:-}" ] && command -v wl-copy >/dev/null 2>&1; then
  wl-copy < "$TMPBUF" >/dev/null 2>&1
elif [ -n "${DISPLAY:-}" ] && command -v xclip >/dev/null 2>&1; then
  xclip -selection clipboard < "$TMPBUF" >/dev/null 2>&1
elif [ -n "${DISPLAY:-}" ] && command -v xsel >/dev/null 2>&1; then
  xsel --clipboard --input < "$TMPBUF" >/dev/null 2>&1
elif command -v pbcopy >/dev/null 2>&1; then
  pbcopy < "$TMPBUF" >/dev/null 2>&1
elif command -v clip.exe >/dev/null 2>&1; then
  clip.exe < "$TMPBUF" >/dev/null 2>&1
fi
