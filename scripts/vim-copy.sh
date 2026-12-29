#!/usr/bin/env bash
# Vim-powered visual copy for tmux panes:
# - Opens pane scrollback in Neovim positioned at the bottom (current view)
# - Jump with `s` / `,f` (flash.nvim if installed), `/`, `f`/`t`, or any Vim motion
# - Select with `v` / `V` / `Ctrl-v` + any motion or text object (vi", vi{, vip, s...)
# - Press `y` to yank to system clipboard + tmux buffer and auto-close
# - Press `Enter` (visual or normal) to paste straight into the originating pane and close
# - Press `q` (or `<Esc>` when no search highlight) to quit
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PANE_ID="${1:?missing pane_id}"
COPIER="$SCRIPT_DIR/smart-copy.sh"

SCROLLBACK="$(tmux show-option -gqv @smart_nav_scrollback 2>/dev/null || true)"
SCROLLBACK="${SCROLLBACK:-2000}"

TMPDIR_VIM="$(mktemp -d "${TMPDIR:-/tmp}/tmux-vim-copy.XXXXXX")"
trap 'rm -rf "$TMPDIR_VIM"' EXIT

TMPFILE="$TMPDIR_VIM/buffer.txt"
LUAFILE="$TMPDIR_VIM/init.lua"

# Capture pane with joined wrapped lines, strip ANSI/OSC escapes, trim trailing blank lines
python3 - "$PANE_ID" "$TMPFILE" "$SCROLLBACK" <<'PY'
import re, subprocess, sys

pane_id, out_path, scrollback = sys.argv[1], sys.argv[2], sys.argv[3]
if not scrollback.isdigit():
    scrollback = "2000"

ansi = re.compile(
    r"\x1b\[[0-9;?]*[ -/]*[@-~]"
    r"|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)"
    r"|\x1b[@-Z\\-_]"
)
proc = subprocess.run(
    ["tmux", "capture-pane", "-p", "-J", "-S", f"-{scrollback}", "-t", pane_id],
    capture_output=True, text=True,
)
lines = [l.rstrip() for l in ansi.sub("", proc.stdout).splitlines()]
while lines and lines[-1] == "":
    lines.pop()
with open(out_path, "w") as f:
    f.write("\n".join(lines) + "\n")
PY

cat > "$LUAFILE" <<'EOF'
local pane_id = vim.env.SMART_NAV_PANE_ID
local copier = vim.env.SMART_NAV_COPIER

vim.opt_local.buftype = "nofile"
vim.opt_local.bufhidden = "wipe"
vim.opt_local.swapfile = false
vim.opt_local.modifiable = false
vim.opt_local.readonly = true
vim.opt_local.filetype = ""
vim.opt_local.number = false
vim.opt_local.relativenumber = false
vim.opt_local.signcolumn = "no"
vim.opt_local.wrap = true
vim.opt_local.cursorline = true
vim.opt_local.scrolloff = 3
vim.opt.laststatus = 2

local has_flash, flash = pcall(require, "flash")
local jump_hint = has_flash and "s/,f: flash jump" or "/: search"
vim.opt.statusline = " VIM-COPY │ " .. jump_hint .. " │ v/V/^v: visual │ y: copy & close │ Enter: paste to pane │ q: quit "

-- Position cursor at bottom of captured output
vim.cmd("normal! Gzb")

local function send_to_clipboard(text)
  if not text or text == "" then return end
  vim.fn.system(copier, text)
  local _, nl = text:gsub("\n", "")
  local nlines = nl + 1
  if nlines > 1 then
    vim.fn.system({ "tmux", "display-message", "Copied " .. nlines .. "L (" .. #text .. " chars)" })
  else
    vim.fn.system({ "tmux", "display-message", "Copied " .. #text .. " chars" })
  end
end

local function paste_to_pane(text)
  if not text or text == "" then return end
  vim.fn.system({ "tmux", "load-buffer", "-b", "_smart_nav_paste", "-" }, text)
  vim.fn.system({ "tmux", "paste-buffer", "-d", "-p", "-b", "_smart_nav_paste", "-t", pane_id })
end

local suppress_yank_close = false

-- Auto-copy & close whenever user yanks (y in visual, yy/yw/yi" in normal)
vim.api.nvim_create_autocmd("TextYankPost", {
  callback = function()
    if suppress_yank_close then return end
    if vim.v.event.operator ~= "y" then return end
    local contents = vim.v.event.regcontents
    local text = (type(contents) == "table" and #contents > 0)
      and table.concat(contents, "\n")
      or vim.fn.getreg(vim.v.event.regname)
    send_to_clipboard(text)
    vim.schedule(function()
      vim.cmd("qa!")
    end)
  end,
})

-- Convenience: 's' triggers flash.nvim jump if installed, otherwise opens search
if has_flash then
  vim.keymap.set({ "n", "x", "o" }, "s", function()
    flash.jump()
  end, { buffer = true, silent = true, desc = "Flash jump" })
end

-- Visual Enter: yank selection & paste straight into the originating tmux pane
vim.keymap.set("x", "<CR>", function()
  suppress_yank_close = true
  vim.cmd('normal! "zy')
  local text = vim.fn.getreg("z")
  paste_to_pane(text)
  vim.cmd("qa!")
end, { buffer = true, silent = true, desc = "Insert selection into pane" })

-- Normal Enter: paste current line straight into the originating tmux pane
vim.keymap.set("n", "<CR>", function()
  local line = vim.api.nvim_get_current_line()
  paste_to_pane(line)
  vim.cmd("qa!")
end, { buffer = true, silent = true, desc = "Insert current line into pane" })

-- Quick quit: q always quits; <Esc> clears active search highlight first, then quits
vim.keymap.set("n", "q", "<cmd>qa!<CR>", { buffer = true, silent = true })
vim.keymap.set("n", "<Esc>", function()
  if vim.v.hlsearch == 1 then
    vim.cmd("nohlsearch")
  else
    vim.cmd("qa!")
  end
end, { buffer = true, silent = true })
EOF

[ -t 0 ] || exec </dev/tty
[ -t 1 ] || exec >/dev/tty

SMART_NAV_PANE_ID="$PANE_ID" SMART_NAV_COPIER="$COPIER" \
  nvim -n -R --cmd "let g:tmux_smart_nav = 1" -c "luafile $LUAFILE" "$TMPFILE"
