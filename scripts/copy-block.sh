#!/usr/bin/env bash
# Smart copy: pick a recent output block or single line from the current pane
# and copy it cleanly (with wrapped lines joined and ANSI stripped).
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PANE_ID="${1:?missing pane_id}"
COPIER="$SCRIPT_DIR/smart-copy.sh"

TMPDIR_BLOCKS="$(mktemp -d)"
trap 'rm -rf "$TMPDIR_BLOCKS"' EXIT

python3 - "$PANE_ID" "$TMPDIR_BLOCKS" <<'PY'
import os, re, subprocess, sys

pane_id, out_dir = sys.argv[1], sys.argv[2]
ansi = re.compile(r"\x1b\[[0-9;]*[a-zA-Z]|\x1b\][^\x07]*\x07")
proc = subprocess.run(
    ["tmux", "capture-pane", "-p", "-J", "-S", "-1000", "-t", pane_id],
    capture_output=True, text=True
)
raw = ansi.sub("", proc.stdout)

# 1) Blocks (paragraph / code block separated by blank lines)
blocks, cur = [], []
for line in raw.splitlines():
    if line.strip() == "":
        if cur:
            blocks.append("\n".join(cur))
            cur = []
    else:
        cur.append(line.rstrip())
if cur:
    blocks.append("\n".join(cur))

blocks.reverse()
seen, idx = set(), 0
with open(os.path.join(out_dir, "blocks.tsv"), "w") as index_f:
    for blk in blocks:
        if blk in seen:
            continue
        seen.add(blk)
        idx += 1
        fpath = os.path.join(out_dir, f"b{idx:04d}.txt")
        with open(fpath, "w") as f:
            f.write(blk)
        lines = blk.splitlines()
        first = lines[0].strip()[:160]
        tag = f"\033[1;35m[{len(lines):2d}L]\033[0m"
        index_f.write(f"{tag}\t{first}\t{fpath}\n")

# 2) Individual non-empty lines (most recent first)
lines_seen, lidx = set(), 0
with open(os.path.join(out_dir, "lines.tsv"), "w") as index_f:
    for line in reversed(raw.splitlines()):
        clean = line.strip()
        if not clean or clean in lines_seen:
            continue
        lines_seen.add(clean)
        lidx += 1
        fpath = os.path.join(out_dir, f"l{lidx:04d}.txt")
        with open(fpath, "w") as f:
            f.write(clean)
        tag = "\033[1;36mLINE\033[0m"
        index_f.write(f"{tag}\t{clean[:160]}\t{fpath}\n")
PY

out="$(fzf \
  --ansi \
  --delimiter=$'\t' \
  --with-nth='1,2' \
  --no-sort \
  --prompt='📋 block> ' \
  --header='Enter/^y: copy | ^i: insert | ^b: blocks | ^l: single lines' \
  --expect='enter,ctrl-y,ctrl-i' \
  --bind "ctrl-b:change-prompt(📋 block> )+reload(cat '$TMPDIR_BLOCKS/blocks.tsv')" \
  --bind "ctrl-l:change-prompt(📝 line>  )+reload(cat '$TMPDIR_BLOCKS/lines.tsv')" \
  < "$TMPDIR_BLOCKS/blocks.tsv"
)" || exit 0

key="$(printf '%s\n' "$out" | sed -n '1p')"
row="$(printf '%s\n' "$out" | sed -n '2p')"
[ -n "$row" ] || exit 0

IFS=$'\t' read -r _tag _first fpath <<< "$row"
[ -f "$fpath" ] || exit 0

case "$key" in
  ctrl-i)
    tmux load-buffer "$fpath"
    tmux paste-buffer -t "$PANE_ID"
    ;;
  enter|ctrl-y|"")
    "$COPIER" < "$fpath"
    nlines="$(wc -l < "$fpath" | tr -d ' ')"
    tmux display-message "Copied ($([ "$nlines" -eq 0 ] && echo 1 || echo "$((nlines + 1))")L)"
    ;;
esac
