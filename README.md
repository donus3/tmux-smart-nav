# tmux-smart-nav

Unified, zero-bloat tmux plugin for modern AI-agent & developer terminal workflows (Linux & macOS):

- **Smart Navigator (`M-f` / `Prefix + F`)**: Extracts verified existing files (`path:line:col`, Python tracebacks, git diff paths), URLs & localhost ports, and verified Git SHAs from your pane + scrollback with live `bat`/`git show` previews.
- **Vim Visual Copy (`M-v` / `Prefix + v`)**: Opens your pane + scrollback in Neovim (with your `flash.nvim` jump labels & full Vim motions/text-objects); `y` copies to clipboard and auto-closes, `Enter` pastes straight into the pane.
- **Smart Block / Line Copy (`M-y` / `Prefix + Y`)**: Fuzzy-pick any recent output block (`^b`) or single line (`^l`) with wrapped lines joined and ANSI stripped.
- **Event-Driven AI Agent Status (`M-a`)**: Zero-polling tmux window badges (`⚙` working, `⏳` waiting + bell, `✓` done) wired to Claude Code hooks, plus instant jump to the next waiting/done agent across all sessions.

## Requirements

- `tmux >= 3.2` (for `display-popup`)
- `fzf`, `python3`, `bat`, `nvim`
- Clipboard: `pbcopy` (macOS), `wl-copy` (Wayland), or `xclip` (X11)

## Installation (TPM)

Add to `~/.tmux.conf` (load **after** `tmux-tilish` / `tmux-pain-control` so keybinds aren't overwritten):

```tmux
set -g @plugin 'donus3/tmux-smart-nav'
```

Then press `Prefix + I` to install via TPM.

### Manual Installation

```bash
git clone https://github.com/donus3/tmux-smart-nav ~/.config/tmux/plugins/tmux-smart-nav
```

Add to `~/.tmux.conf` (after `run '~/.tmux/plugins/tpm/tpm'`):

```tmux
run-shell '~/.config/tmux/plugins/tmux-smart-nav/smart-nav.tmux'
```

## Keybindings

| Key | Action |
| :--- | :--- |
| `M-f` / `Prefix + F` | Smart File (`path:line`), URL, Git SHA navigator (`Enter` open, `^y` copy, `^i` insert, `^o` new window) |
| `M-v` / `Prefix + v` | Vim visual copy (`s`/`,f` flash jump, `v`/`V`/`^v` select, `y` copy & close, `Enter` paste to pane) |
| `M-y` / `Prefix + Y` | Smart code-block (`^b`) / single-line (`^l`) copy |
| `M-a` | Jump to next waiting or done AI agent window across all sessions |

## Optional: AI Agent Status Badges (Claude Code)

Add hooks to `~/.claude/settings.json` (adjust the plugin path if installed via TPM at `~/.tmux/plugins/tmux-smart-nav`):

```json
{
  "hooks": {
    "UserPromptSubmit": [{ "matcher": "", "hooks": [{ "type": "command", "command": "~/.tmux/plugins/tmux-smart-nav/scripts/agent-status.sh set working" }] }],
    "PreToolUse": [{ "matcher": "", "hooks": [{ "type": "command", "command": "~/.tmux/plugins/tmux-smart-nav/scripts/agent-status.sh set working" }] }],
    "Notification": [{ "matcher": "", "hooks": [{ "type": "command", "command": "~/.tmux/plugins/tmux-smart-nav/scripts/agent-status.sh set waiting" }] }],
    "Stop": [{ "matcher": "", "hooks": [{ "type": "command", "command": "~/.tmux/plugins/tmux-smart-nav/scripts/agent-status.sh set done" }] }]
  }
}
```

And in `~/.tmux.conf`:

```tmux
set -g monitor-bell on
set -g bell-action any
set-hook -g after-select-window 'run-shell -b "~/.tmux/plugins/tmux-smart-nav/scripts/agent-status.sh clear-done #{window_id}"'
set-hook -g pane-focus-in 'run-shell -b "~/.tmux/plugins/tmux-smart-nav/scripts/agent-status.sh clear-done #{window_id}"'

# Optional cross-session summary in status-right
set -g status-right "#(~/.tmux/plugins/tmux-smart-nav/scripts/agent-status.sh summary)"
```
