# tmux-smart-nav

Unified, zero-bloat tmux plugin for modern AI-agent & developer terminal workflows (Linux & macOS).

**One keymap (`M-f` / `Prefix + F`), one tabbed UI** for every finding & copy workflow:

- **All (`^a`, default)**: Waiting/done AI agents + verified existing files (`path:line:col`, `file.ts(42,10)`, Python tracebacks, quoted paths, git diff paths) + URLs & localhost/0.0.0.0 ports + verified Git SHAs + fenced markdown code blocks.
- **Files (`^f`)**, **URLs (`^u`)**, **Git (`^g`)**: Dedicated filtered tabs with live `bat`/fallback/`git show` previews.
- **Code (`^k`)**, **Blocks (`^b`)**, **Lines (`^l`)**: Copy intact fenced markdown code blocks (preserving blank lines inside code!), paragraph output blocks, or single lines with live preview, wrapped lines joined, and ANSI/OSC stripped.
- **Agents (`^s`)**: Live AI agent switcher across all tmux sessions/panes (sorted by `⏳ waiting` → `✓ done` → `⚙ working`, with elapsed time & live ANSI pane preview, `^x` clear, `^d` clear all done).
- **Vim Visual Copy (`^v`)**: Seamlessly hands off the same popup into Neovim (with `flash.nvim` jump labels if installed & full Vim motions/text-objects); `y` copies & closes, `Enter` pastes straight into the pane.

## Requirements

- `tmux >= 3.2` (for `display-popup`)
- `fzf`, `python3`, `nvim` (or `$EDITOR`)
- Optional: `bat` / `batcat` (syntax-highlighted previews; falls back to built-in numbered preview)
- Clipboard: `pbcopy` (macOS), `wl-copy` (Wayland), `xclip` or `xsel` (X11), `clip.exe` (WSL), or OSC 52 (`tmux load-buffer -w`)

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

### Tmux Keymap (1 Unified Binding by Default)

| Key | Action |
| :--- | :--- |
| `M-f` / `Prefix + F` | Open the unified **smart-nav** popup (all finding types + `^v` Vim Visual Copy) |

### Inside the Unified UI

| Key | Action |
| :--- | :--- |
| `^a` / `^f` / `^u` / `^g` | Switch tab: **All** / **Files** / **URLs** / **Git SHAs** |
| `^k` / `^b` / `^l` / `^s` | Switch tab: **Code** (fenced) / **Blocks** / **Lines** / **Agents** |
| `^v` | Hand off popup directly to **Vim Visual Copy** (Neovim) |
| `Enter` | Smart default: open file in split / open URL / `git show` / copy code, block, or line / jump to agent pane |
| `^y` | Copy selected item(s) to clipboard + tmux buffer |
| `^i` | Insert selected item(s) directly into originating pane (bracketed paste) |
| `^o` | Open file or git commit in a new tmux window |
| `^x` / `^d` | Clear selected agent status / clear all `done` agents |
| `Tab` | Multi-select items (copy, insert, or open multiple at once) |
| `^/` | Toggle preview window |
| `Alt-j` / `Alt-k` / `PgUp` / `PgDn` | Scroll preview |

## Configuration

All options are optional:

```tmux
# Primary unified keymap (set to 'off' to disable either)
set -g @smart_nav_root_key 'M-f'
set -g @smart_nav_key 'F'

# Optional: also enable direct-jump shortcuts (M-y/Y blocks, M-v/v vim-copy, M-a/a agent jump, M-A/A agents)
set -g @smart_nav_extra_keys 'off'
# Or bind only a single direct shortcut (e.g. instant agent hop without opening UI):
# set -g @smart_nav_agent_jump_root_key 'M-a'

# Behavior & appearance
set -g @smart_nav_editor 'nvim'           # Defaults to $EDITOR or nvim (supports nvim/vim/hx/code/cursor)
set -g @smart_nav_scrollback '1500'       # Lines of scrollback to scan
set -g @smart_nav_notify 'off'            # Set 'on' for desktop notifications (notify-send / osascript) on waiting
set -g @smart_nav_status_style 'pill'     # 'pill' (Nerd Font) or 'plain' (no Nerd Font needed)
set -g @smart_nav_status_bg '#253650'     # Pill background color for agent summary
```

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

# Optional window badge (zero-fork pure tmux format)
set -g window-status-format "#I:#W#{?#{==:#{@agent_status},waiting}, ⏳,#{?#{==:#{@agent_status},working}, ⚙,#{?#{==:#{@agent_status},done}, ✓,}}}"

# Optional cross-session summary in status-right
set -g status-right "#(~/.tmux/plugins/tmux-smart-nav/scripts/agent-status.sh summary)"
```
