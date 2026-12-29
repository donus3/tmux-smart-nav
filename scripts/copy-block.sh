#!/usr/bin/env bash
# Backwards-compatible entry point: opens the unified smart-nav UI directly on the Blocks tab.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PANE_ID="${1:?missing pane_id}"
PANE_CWD="${2:-$(tmux display-message -p -t "$PANE_ID" '#{pane_current_path}' 2>/dev/null || pwd)}"
exec "$SCRIPT_DIR/smart-nav.sh" "$PANE_ID" "$PANE_CWD" block
