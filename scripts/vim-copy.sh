#!/usr/bin/env bash
# Vim-powered visual copy for tmux panes:
# - Opens pane scrollback in Neovim positioned at the bottom (current view)
# - Jump with `s` / `,f` (flash.nvim), `/`, `f`/`t`, or any Vim motion
# - Select with `v` / `V` / `Ctrl-v` + any motion or text object (vi", vi{, vip, s...)
# - Press `y` to yank to system clipboard + tmux buffer and auto-close
# - Press `Enter` in visual mode to paste directly into the originating pane and close
# - Press `q` to quit
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PANE_ID="${1:?missing pane_id}"
COPIER="$SCRIPT_DIR/smart-copy.sh"

TMPFILE="$(mktemp /tmp/tmux-vim-copy.XXXXXX)"
LUAFILE="$(mktemp /tmp/tmux-vim-copy-init.XXXXXX.lua)"
trap 'rm -f "$TMPFILE" "$LUAFILE"' EXIT

# Capture pane with joined wrapped lines, strip ANSI escapes, trim trailing blank lines
python3 - "$PANE_ID" "$TMPFILE" <<'PY'
import re, subprocess, sys

pane_id, out_path = sys.argv[1], sys.argv[2]
ansi = re.compile(r"\x1b\[[0-9;]*[a-zA-Z]|\x1b\][^\x07]*\x07")
proc = subprocess.run(
    ["tmux", "capture-pane", "-p", "-J", "-S", "-2000", "-t", pane_id],
    capture_output=True, text=True,
)
lines = [l.rstrip() for l in ansi.sub("", proc.stdout).splitlines()]
while lines and lines[-1] == "":
    lines.pop()
with open(out_path, "w") as f:
    f.write("\n".join(lines) + "\n")
PY

cat > "$LUAFILE" <<EOF
local pane_id = ${PANE_ID@Q}
local copier = ${COPIER@Q}

vim.opt_local.buftype = "nofile"
vim.opt_local.bufhidden = "wipe"
vim.opt_local.swapfile = false
vim.opt_local.modifiable = false
vim.opt_local.number = false
vim.opt_local.relativenumber = false
vim.opt_local.signcolumn = "no"
vim.opt_local.wrap = true
vim.opt_local.cursorline = true
vim.opt.laststatus = 2
vim.opt.statusline = " VIM-COPY │ s/,f: flash jump │ v/V/^v: visual │ y: copy & close │ Enter: paste to pane │ q: quit "

-- Position cursor at bottom of captured output
vim.cmd("normal! Gzb")

local function send_to_clipboard(text)
  if not text or text == "" then return end
  vim.fn.system(copier, text)
  local n = #text
  vim.fn.system({ "tmux", "display-message", "Copied " .. n .. " chars" })
end

local suppress_yank_close = false

-- Auto-copy & close whenever user yanks (y in visual, yy/yw/yi" in normal)
vim.api.nvim_create_autocmd("TextYankPost", {
  callback = function()
    if suppress_yank_close then return end
    local reg = vim.fn.getreg(vim.v.event.regname)
    send_to_clipboard(reg)
    vim.schedule(function()
      vim.cmd("qa!")
    end)
  end,
})

-- Convenience: 's' triggers flash.nvim jump in normal, visual, and operator-pending modes
vim.keymap.set({ "n", "x", "o" }, "s", function()
  local ok, flash = pcall(require, "flash")
  if ok then
    flash.jump()
  end
end, { buffer = true, silent = true, desc = "Flash jump" })

-- Visual Enter: yank selection & paste straight into the originating tmux pane
vim.keymap.set("x", "<CR>", function()
  suppress_yank_close = true
  vim.cmd('normal! "zy')
  local text = vim.fn.getreg("z")
  if text and text ~= "" then
    vim.fn.system({ "tmux", "load-buffer", "-" }, text)
    vim.fn.system({ "tmux", "paste-buffer", "-t", pane_id })
  end
  vim.cmd("qa!")
end, { buffer = true, silent = true, desc = "Insert selection into pane" })

-- Quick quit
vim.keymap.set("n", "q", "<cmd>qa!<CR>", { buffer = true, silent = true })
vim.keymap.set("n", "<Esc>", "<cmd>qa!<CR>", { buffer = true, silent = true })
EOF

exec nvim -n -R -c "luafile $LUAFILE" "$TMPFILE"
