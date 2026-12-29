#!/usr/bin/env python3
"""
Unified extractor & previewer for tmux-smart-nav.
Supports modes: all, file, url, git, code, block, line, agent.
Output format (TSV): badge \t display \t kind \t target \t meta
"""

import os
import re
import shutil
import subprocess
import sys
import textwrap
import time

# Strip CSI, OSC (BEL or ST terminated, incl. OSC 8 hyperlinks), and 2-char ESC sequences
ANSI_RE = re.compile(
    r"\x1b\[[0-9;?]*[ -/]*[@-~]"
    r"|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)"
    r"|\x1b[@-Z\\-_]"
)

URL_RE = re.compile(
    r"(?:https?://|file:///)[^\s<>\"'`\]]+|(?:localhost|127\.0\.0\.1|0\.0\.0\.0):\d{2,5}(?:/[^\s<>\"'`\]]*)?"
)

# Python traceback: File "x.py", line 12
PY_TRACE_RE = re.compile(r'File "([^"]+)", line (\d+)')

# TypeScript / MSBuild / C#: path/to/file.ts(42,10) or file.ts(42)
PAREN_LINE_RE = re.compile(
    r"(?<![A-Za-z0-9_])((?:~|\.\.?|/)?[A-Za-z0-9_.\-@]+(?:/[A-Za-z0-9_.\-@+]+)*\.[A-Za-z0-9]{1,10})\((\d+)(?:,\d+)?\)"
)

# Quoted paths (may contain spaces), optional :line(:col)
QUOTED_PATH_RE = re.compile(
    r"""(?:"|')((?:~|\.\.?|/)?[^"'\n\r\t]+/[^"'\n\r\t]+(?::\d+(?::\d+)?)?)(?:"|')"""
)

# Multi-segment paths OR single filenames with an extension (e.g. .tmux.conf, main.go:42)
PATH_RE = re.compile(
    r"(?<![A-Za-z0-9_])((?:~|\.\.?|/)?[A-Za-z0-9_.\-@]+(?:/[A-Za-z0-9_.\-@+]+)+(?::\d+(?::\d+)?)?|"
    r"(?:\.?[A-Za-z0-9_\-]+\.[A-Za-z0-9]{1,10})(?::\d+(?::\d+)?)?)"
)

SHA_RE = re.compile(r"(?<![0-9a-fA-F])([0-9a-f]{7,40})(?![0-9a-fA-F])")
FENCE_RE = re.compile(r"^\s*```([A-Za-z0-9_+\-.#]*)\s*$")
BOX_TOP_RE = re.compile(r"^\s*[╭┌][─━┄┈]+[╮┐]\s*$")
BOX_BOT_RE = re.compile(r"^\s*[╰└][─━┄┈]+[╯┘]\s*$")
BOX_MID_RE = re.compile(r"^\s*[│┃](.*?)[│┃]?\s*$")
# Delta side-by-side: │ 342│ old code │ 315│ new code
DELTA_SBS_RE = re.compile(r"^[│┃]\s*(\d*)\s*[│┃](.*?)[│┃]\s*(\d*)\s*[│┃](.*)$")
# Delta unified (two line-num cols): │ 342│ 315│ code  OR single col: │ 315│ code
DELTA_UNI_RE = re.compile(r"^[│┃]\s*\d*\s*[│┃](?:\s*\d*\s*[│┃])?(.*)$")
# Delta hunk/file header: • path/to/file.py:315: ... │  or  ───────┐ / ───────┴───────
DELTA_HDR_FILE_RE = re.compile(r"^[•\s]*([A-Za-z0-9_.\-/~]+?\.[A-Za-z0-9]{1,10})(?::\d+)?")
DELTA_RULE_RE = re.compile(r"^[─━┄┈]+[┐┴┬┘┼─━┄┈]*\s*$")
GIT_DIFF_HUNK_RE = re.compile(r"^@@\s+-\d+(?:,\d+)?\s+\+\d+(?:,\d+)?\s+@@")
CODE_HINT_RE = re.compile(
    r"(?:^\s*(?:def |class |func |function |const |let |var |import |from |export |return |if |for |while |switch |case |struct |enum |pub |fn |impl |#include|#!/|set -g|bind-key|git |tmux |curl |docker |kubectl |npm |pnpm |yarn |cargo |python3? |go |make |cmake |sudo |export |alias ))"
    r"|(?:[{}\[\]];?\s*$)"
    r"|(?:=>|::|->|\|\||&&|===|!==|:=)"
    r"|(?:^\s*[+-]\s+\S)"
)

TRAILING_PUNCT = ".,;:!?]}'\">"

BADGES = {
    "FILE": "\033[1;36mFILE \033[0m",
    "URL": "\033[1;34mURL  \033[0m",
    "GIT": "\033[1;33mGIT  \033[0m",
    "CODE": "\033[1;32mCODE \033[0m",
    "BLOCK": "\033[1;35mBLOCK\033[0m",
    "LINE": "\033[1;36mLINE \033[0m",
}

AGENT_BADGES = {
    "waiting": "\033[1;33m⏳WAIT\033[0m",
    "done": "\033[1;32m✓ DONE\033[0m",
    "working": "\033[1;36m⚙ WORK\033[0m",
}


def strip_ansi(text: str) -> str:
    return ANSI_RE.sub("", text)


def clean_url(raw: str) -> str:
    """Strip trailing punctuation while preserving balanced parentheses in URLs."""
    url = raw.rstrip(TRAILING_PUNCT)
    while url.endswith(")") and url.count(")") > url.count("("):
        url = url[:-1].rstrip(TRAILING_PUNCT)
    return url


def sanitize_field(text: str) -> str:
    """Ensure TSV fields never contain tabs or newlines."""
    return text.expandtabs(4).replace("\t", " ").replace("\r", "").replace("\n", " ")


def is_git_repo(cwd: str) -> bool:
    r = subprocess.run(
        ["git", "-C", cwd, "rev-parse", "--is-inside-work-tree"],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    return r.returncode == 0


def git_root(cwd: str) -> str:
    r = subprocess.run(
        ["git", "-C", cwd, "rev-parse", "--show-toplevel"],
        capture_output=True,
        text=True,
    )
    return r.stdout.strip() if r.returncode == 0 else ""


def format_display_path(abs_path: str, cwd: str) -> str:
    try:
        norm_cwd = os.path.normpath(cwd)
        if os.path.commonpath([abs_path, norm_cwd]) == norm_cwd:
            return os.path.relpath(abs_path, norm_cwd)
    except ValueError:
        pass
    home = os.path.expanduser("~")
    if abs_path == home or abs_path.startswith(home + os.sep):
        return "~" + abs_path[len(home):]
    return abs_path


def resolve_file(raw: str, cwd: str, root: str):
    """Return (abs_path, line_num, display) if raw points to an existing file."""
    cleaned = raw.rstrip(TRAILING_PUNCT + ")")
    if cleaned.startswith("file:///"):
        cleaned = cleaned[len("file://"):]

    candidates_raw = [cleaned]
    if cleaned.startswith(("a/", "b/")):
        candidates_raw.append(cleaned[2:])

    for cand in candidates_raw:
        line = ""
        path_part = cand
        m = re.match(r"^(.+?):(\d+)(?::\d+)?$", cand)
        if m:
            path_part, line = m.group(1), m.group(2)

        expanded = os.path.expanduser(path_part)
        if os.path.isabs(expanded):
            search_paths = [os.path.normpath(expanded)]
        else:
            search_paths = [os.path.normpath(os.path.join(cwd, expanded))]
            if root and root != cwd:
                search_paths.append(os.path.normpath(os.path.join(root, expanded)))

        for p in search_paths:
            if os.path.isfile(p):
                rel = format_display_path(p, cwd)
                disp = f"{rel}:{line}" if line else rel
                return (p, line, disp)
    return None


def verify_and_describe_shas(shas: list[str], cwd: str) -> list[tuple[str, str]]:
    """Batch-verify candidate SHAs and fetch subjects in 2 total git calls (not O(N))."""
    if not shas:
        return []
    proc = subprocess.run(
        ["git", "-C", cwd, "cat-file", "--batch-check=%(objectname) %(objecttype)"],
        input="\n".join(shas) + "\n",
        capture_output=True,
        text=True,
    )
    if proc.returncode != 0:
        return []

    full_hashes = []
    seen_full = set()
    for out_line in proc.stdout.splitlines():
        parts = out_line.split()
        if len(parts) == 2 and parts[1] == "commit":
            full = parts[0]
            if full not in seen_full:
                seen_full.add(full)
                full_hashes.append(full)

    if not full_hashes:
        return []

    meta_proc = subprocess.run(
        [
            "git",
            "-C",
            cwd,
            "log",
            "--no-walk=unsorted",
            "--format=%H%x09%h%x09%cr%x09%s",
            *full_hashes,
        ],
        capture_output=True,
        text=True,
    )
    meta_by_full: dict[str, tuple[str, str, str]] = {}
    if meta_proc.returncode == 0:
        for row in meta_proc.stdout.splitlines():
            cols = row.split("\t", 3)
            if len(cols) == 4:
                meta_by_full[cols[0]] = (cols[1], cols[2], cols[3])

    results = []
    for full in full_hashes:
        short, rel_time, subj = meta_by_full.get(full, (full[:8], "", ""))
        if subj and rel_time:
            disp = f"{short}  \033[2m({rel_time})\033[0m  {subj[:60]}"
        elif subj:
            disp = f"{short}  {subj[:60]}"
        else:
            disp = short
        results.append((short, disp))
    return results


def recent_git_commits(cwd: str, limit: int = 40) -> list[tuple[str, str]]:
    """Fetch recent commits from the repo so Git mode is always useful even without SHAs in scrollback."""
    proc = subprocess.run(
        [
            "git",
            "-C",
            cwd,
            "log",
            f"-n{limit}",
            "--format=%h%x09%cr%x09%s",
        ],
        capture_output=True,
        text=True,
    )
    if proc.returncode != 0:
        return []
    results = []
    for row in proc.stdout.splitlines():
        cols = row.split("\t", 2)
        if len(cols) == 3:
            short, rel_time, subj = cols
            disp = f"{short}  \033[2m({rel_time})\033[0m  {subj[:60]}"
            results.append((short, disp))
    return results


def looks_like_code(lines: list[str]) -> bool:
    """Heuristic for rendered/un-fenced code blocks (e.g., Claude Code indented output, diffs, commands)."""
    non_empty = [l for l in lines if l.strip()]
    if not non_empty:
        return False
    # Consistently indented block (common in terminal markdown renderers like Claude Code / glow)
    indented = sum(1 for l in non_empty if l.startswith(("  ", "\t")))
    if len(non_empty) >= 2 and indented >= max(2, int(len(non_empty) * 0.7)):
        return True
    # Syntax-rich lines (code keywords, braces, operators, shell commands, diff hunks)
    hits = sum(1 for l in non_empty if CODE_HINT_RE.search(l))
    if len(non_empty) == 1:
        return hits == 1 and len(non_empty[0].strip()) >= 8
    return hits >= max(1, int(len(non_empty) * 0.35))


def _guess_lang_from_header(header_text: str) -> str:
    m = DELTA_HDR_FILE_RE.search(header_text)
    if m:
        ext = os.path.splitext(m.group(1))[1].lstrip(".").lower()
        if ext and re.fullmatch(r"[a-z0-9]+", ext):
            return ext
    return "code"


def parse_blocks_and_code(clean_text: str):
    """
    Parse output blocks while keeping fenced markdown code blocks, box-drawn
    code blocks, delta side-by-side/unified diffs, and git diff hunks intact.
    Returns (all_blocks, strict_code_blocks, rich_code_blocks).
    """
    blocks = []             # (text, lang_or_empty)
    strict_code = []        # fenced, box-drawn, or delta/git diff blocks (used in 'all' mode)
    rich_code = []          # strict_code + indented/code-like blocks (used in 'code' mode)
    cur = []
    in_fence = False
    fence_lang = ""
    fence_lines = []
    in_box = False
    box_lines = []
    in_delta = False
    delta_lang = "code"
    delta_raw = []
    delta_code = []         # cleaned code lines (right side for side-by-side, body for unified)
    in_git_diff = False
    git_diff_lines = []
    pending_delta_lang = "code"

    def flush_cur():
        nonlocal cur
        if not cur:
            return
        txt = "\n".join(cur)
        blocks.append((txt, ""))
        if looks_like_code(cur):
            dedented = textwrap.dedent(txt).strip("\n")
            if dedented:
                rich_code.append((dedented, "code"))
        cur = []

    def flush_delta():
        nonlocal in_delta, delta_lang, delta_raw, delta_code
        if not in_delta:
            return
        in_delta = False
        if delta_raw:
            blocks.append(("\n".join(delta_raw), ""))
        if delta_code:
            txt = textwrap.dedent("\n".join(delta_code)).strip("\n")
            if txt:
                strict_code.append((txt, delta_lang))
                rich_code.append((txt, delta_lang))
        delta_raw = []
        delta_code = []
        delta_lang = "code"

    def flush_git_diff():
        nonlocal in_git_diff, git_diff_lines
        if not in_git_diff:
            return
        in_git_diff = False
        if git_diff_lines:
            txt = "\n".join(git_diff_lines).strip("\n")
            if txt:
                blocks.append((txt, "diff"))
                strict_code.append((txt, "diff"))
                rich_code.append((txt, "diff"))
        git_diff_lines = []

    for line in clean_text.splitlines():
        m = FENCE_RE.match(line)
        if m and not in_box:
            flush_delta()
            flush_git_diff()
            if not in_fence:
                flush_cur()
                in_fence = True
                fence_lang = m.group(1) or "code"
                fence_lines = []
            else:
                in_fence = False
                if fence_lines:
                    txt = textwrap.dedent("\n".join(fence_lines)).strip("\n")
                    if txt:
                        blocks.append((txt, fence_lang))
                        strict_code.append((txt, fence_lang))
                        rich_code.append((txt, fence_lang))
                fence_lines = []
                fence_lang = ""
            continue

        if in_fence:
            fence_lines.append(line.rstrip())
            continue

        if not in_box and BOX_TOP_RE.match(line):
            flush_delta()
            flush_git_diff()
            flush_cur()
            in_box = True
            box_lines = []
            continue

        if in_box:
            if BOX_BOT_RE.match(line):
                in_box = False
                if box_lines:
                    txt = textwrap.dedent("\n".join(box_lines)).strip("\n")
                    if txt:
                        blocks.append((txt, "code"))
                        strict_code.append((txt, "code"))
                        rich_code.append((txt, "code"))
                box_lines = []
            else:
                bm = BOX_MID_RE.match(line)
                box_lines.append(bm.group(1).rstrip() if bm else line.rstrip())
            continue

        # Detect delta side-by-side or unified diff lines
        sbs = DELTA_SBS_RE.match(line)
        uni = None if sbs else DELTA_UNI_RE.match(line)
        if sbs or uni:
            flush_git_diff()
            if not in_delta:
                flush_cur()
                in_delta = True
                delta_lang = pending_delta_lang
                pending_delta_lang = "code"
            delta_raw.append(line.rstrip())
            if sbs:
                _lnum, _left, rnum, right = sbs.groups()
                right_clean = right.rstrip()
                # Join delta soft-wrapped continuation lines (prev ended with ↵/↴ and rnum is blank)
                if not rnum and delta_code and delta_code[-1].endswith(("↵", "↴")):
                    delta_code[-1] = delta_code[-1][:-1] + right_clean.lstrip("…")
                elif rnum or right_clean:
                    delta_code.append(right_clean)
            else:
                body = uni.group(1).rstrip()
                if delta_code and delta_code[-1].endswith(("↵", "↴")):
                    delta_code[-1] = delta_code[-1][:-1] + body.lstrip("…")
                else:
                    delta_code.append(body)
            continue

        # Track delta hunk header file extension (e.g., `• 3d-print/v6/verify_fit.py:315: ... │`)
        if DELTA_RULE_RE.match(line):
            flush_delta()
            continue
        if line.lstrip().startswith("•") and line.rstrip().endswith("│"):
            flush_delta()
            pending_delta_lang = _guess_lang_from_header(line)
            continue

        flush_delta()

        # Detect standard unified git diff hunks (`@@ -a,b +c,d @@`)
        if GIT_DIFF_HUNK_RE.match(line):
            flush_cur()
            if not in_git_diff:
                in_git_diff = True
                git_diff_lines = []
            git_diff_lines.append(line.rstrip())
            continue

        if in_git_diff:
            if line.startswith(("+", "-", " ", "\\")) and not line.startswith(("+++ ", "--- ")):
                git_diff_lines.append(line.rstrip())
                continue
            elif line.startswith(("diff --git ", "index ", "--- ", "+++ ")):
                git_diff_lines.append(line.rstrip())
                continue
            else:
                flush_git_diff()

        if line.strip() == "":
            flush_cur()
        else:
            cur.append(line.rstrip())

    flush_delta()
    flush_git_diff()
    if in_fence and fence_lines:
        txt = textwrap.dedent("\n".join(fence_lines)).strip("\n")
        if txt:
            blocks.append((txt, fence_lang))
            strict_code.append((txt, fence_lang))
            rich_code.append((txt, fence_lang))
    if in_box and box_lines:
        txt = textwrap.dedent("\n".join(box_lines)).strip("\n")
        if txt:
            blocks.append((txt, "code"))
            strict_code.append((txt, "code"))
            rich_code.append((txt, "code"))
    flush_cur()

    return blocks, strict_code, rich_code


def extract_agents(only_actionable: bool = False) -> list[tuple[str, str, str, str, str]]:
    """Return list of (badge, display, 'AGENT', pane_id, status) from tmux."""
    if not os.environ.get("TMUX"):
        return []
    proc = subprocess.run(
        [
            "tmux", "list-panes", "-a", "-F",
            "#{@agent_pane_status}\t#{@agent_pane_ts}\t#{pane_id}\t#{session_name}:#{window_index}.#{pane_index}\t#{window_name}\t#{pane_current_path}",
        ],
        capture_output=True,
        text=True,
    )
    if proc.returncode != 0:
        return []

    now = int(time.time())
    prio = {"waiting": 0, "done": 1, "working": 2}
    allowed = {"waiting", "done"} if only_actionable else {"waiting", "done", "working"}

    def fmt_age(ts_str: str) -> str:
        if not ts_str.isdigit():
            return "  "
        delta = max(0, now - int(ts_str))
        if delta < 60:
            return f"{delta:2d}s"
        if delta < 3600:
            return f"{delta // 60:2d}m"
        return f"{delta // 3600:2d}h"

    rows = []
    for line in proc.stdout.splitlines():
        cols = line.split("\t")
        if len(cols) < 6:
            continue
        st, ts, pid, loc, wname, pcwd = cols[:6]
        if st not in allowed:
            continue
        ts_int = int(ts) if ts.isdigit() else now
        rows.append((prio[st], ts_int, st, ts, pid, loc, wname, pcwd))

    rows.sort(key=lambda r: (r[0], r[1]))
    out = []
    for _, _, st, ts, pid, loc, wname, pcwd in rows:
        proj = os.path.basename(pcwd.rstrip("/")) or pcwd
        age = fmt_age(ts)
        disp = sanitize_field(f"{loc}  \033[2m({age})\033[0m  {wname}  \033[2m[{proj}]\033[0m")
        out.append((AGENT_BADGES[st], disp, "AGENT", pid, st))
    return out


def write_item_file(cache_dir: str, prefix: str, idx: int, content: str, lang: str = "") -> str:
    items_dir = os.path.join(cache_dir, "items")
    os.makedirs(items_dir, exist_ok=True)
    ext = f".{lang}" if (lang and lang != "code" and re.fullmatch(r"[A-Za-z0-9]+", lang)) else ".txt"
    fpath = os.path.join(items_dir, f"{prefix}{idx:04d}{ext}")
    if not os.path.exists(fpath):
        with open(fpath, "w") as f:
            f.write(content)
    return fpath


def extract_from_text(
    text: str,
    cwd: str,
    mode: str = "all",
    cache_dir: str | None = None,
    include_agents: bool = True,
) -> list[tuple[str, str, str, str, str]]:
    """
    Pure extraction helper (unit-testable).
    Returns list of (badge, display, kind, target, meta).
    """
    if mode == "agent":
        return extract_agents(only_actionable=False)

    clean_text = strip_ansi(text)
    rows: list[tuple[str, str, str, str, str]] = []

    if mode == "all" and include_agents:
        rows.extend(extract_agents(only_actionable=True))

    if mode in ("block", "code"):
        blocks, _strict_code, rich_code = parse_blocks_and_code(clean_text)
        source = rich_code if mode == "code" else blocks
        seen, idx = set(), 0
        for blk, lang in reversed(source):
            if blk in seen:
                continue
            seen.add(blk)
            idx += 1
            nlines = len(blk.splitlines())
            fpath = write_item_file(cache_dir, "c" if mode == "code" else "b", idx, blk, lang) if cache_dir else ""
            first = sanitize_field(next((l for l in blk.splitlines() if l.strip()), ""))[:140]
            if lang:
                badge = f"\033[1;32m[{lang[:5]} {nlines:2d}L]\033[0m"
                kind = "CODE"
            else:
                badge = f"\033[1;35m[{nlines:2d}L]\033[0m"
                kind = "BLOCK"
            rows.append((badge, first, kind, fpath, str(nlines)))
        return rows

    if mode == "line":
        seen, idx = set(), 0
        for line in reversed(clean_text.splitlines()):
            clean = line.strip()
            if not clean or clean in seen:
                continue
            seen.add(clean)
            idx += 1
            fpath = write_item_file(cache_dir, "l", idx, clean) if cache_dir else ""
            rows.append((BADGES["LINE"], sanitize_field(clean)[:140], "LINE", fpath, "1"))
        return rows

    # Modes: all, file, url, git
    lines = clean_text.splitlines()
    lines.reverse()  # Bottom-most (most recent) items appear first

    in_git = is_git_repo(cwd) if os.path.isdir(cwd) else False
    root = git_root(cwd) if in_git else ""

    seen = set()
    sha_candidates = []
    sha_seen = set()

    def add_file(raw_expr: str):
        res = resolve_file(raw_expr, cwd, root)
        if res:
            p, lno, disp = res
            key = ("FILE", p, lno)
            if key not in seen:
                seen.add(key)
                rows.append((BADGES["FILE"], sanitize_field(disp), "FILE", sanitize_field(p), lno))

    for ln in lines:
        if mode in ("all", "url"):
            for m in URL_RE.finditer(ln):
                url = clean_url(m.group(0))
                if not url:
                    continue
                if url.startswith("0.0.0.0:"):
                    target_url = "http://localhost:" + url[len("0.0.0.0:"):]
                elif url.startswith(("localhost:", "127.0.0.1:")):
                    target_url = "http://" + url
                else:
                    target_url = url
                key = ("URL", target_url)
                if key not in seen:
                    seen.add(key)
                    rows.append((BADGES["URL"], sanitize_field(url), "URL", sanitize_field(target_url), ""))

        if mode in ("all", "file"):
            for m in PY_TRACE_RE.finditer(ln):
                add_file(f"{m.group(1)}:{m.group(2)}")

            for m in PAREN_LINE_RE.finditer(ln):
                add_file(f"{m.group(1)}:{m.group(2)}")

            for m in QUOTED_PATH_RE.finditer(ln):
                raw = m.group(1)
                if not raw.startswith(("http://", "https://", "//")):
                    add_file(raw)

            for m in PATH_RE.finditer(ln):
                raw = m.group(1)
                if raw.startswith(("http://", "https://", "//")):
                    continue
                add_file(raw)

        if mode in ("all", "git") and in_git:
            for m in SHA_RE.finditer(ln):
                s = m.group(1)
                if s not in sha_seen and not s.isdigit():
                    sha_seen.add(s)
                    sha_candidates.append(s)

    if mode in ("all", "git") and in_git:
        if sha_candidates:
            for short, disp in verify_and_describe_shas(sha_candidates[:80], cwd):
                key = ("GIT", short)
                if key not in seen:
                    seen.add(key)
                    rows.append((BADGES["GIT"], sanitize_field(disp), "GIT", short, ""))
        # In dedicated 'git' mode, also list recent repo commits so the tab is useful even without SHAs in scrollback
        if mode == "git":
            for short, disp in recent_git_commits(cwd, limit=40):
                key = ("GIT", short)
                if key not in seen:
                    seen.add(key)
                    rows.append((BADGES["GIT"], sanitize_field(disp), "GIT", short, ""))

    # In 'all' mode, also include high-signal code blocks (fenced / box-drawn)
    if mode == "all" and cache_dir:
        _, strict_code, _ = parse_blocks_and_code(clean_text)
        cseen, cidx = set(), 0
        for blk, lang in reversed(strict_code):
            if blk in cseen:
                continue
            cseen.add(blk)
            cidx += 1
            nlines = len(blk.splitlines())
            fpath = write_item_file(cache_dir, "c", cidx, blk, lang)
            first = sanitize_field(next((l for l in blk.splitlines() if l.strip()), ""))[:140]
            badge = f"\033[1;32m[{lang[:5]} {nlines:2d}L]\033[0m"
            rows.append((badge, first, "CODE", fpath, str(nlines)))

    return rows


def load_pane_text(pane_id: str, cache_dir: str | None) -> str:
    if cache_dir:
        cached = os.path.join(cache_dir, "pane.txt")
        if os.path.isfile(cached):
            with open(cached, "r", errors="replace") as f:
                return f.read()

    scrollback = os.environ.get("SMART_NAV_SCROLLBACK", "1500")
    if not scrollback.isdigit():
        scrollback = "1500"
    proc = subprocess.run(
        ["tmux", "capture-pane", "-p", "-J", "-S", f"-{scrollback}", "-t", pane_id],
        capture_output=True,
        text=True,
    )
    text = proc.stdout if proc.returncode == 0 else ""
    if cache_dir:
        os.makedirs(cache_dir, exist_ok=True)
        with open(os.path.join(cache_dir, "pane.txt"), "w") as f:
            f.write(text)
    return text


def extract(pane_id: str, cwd: str, mode: str = "all"):
    cache_dir = os.environ.get("SMART_NAV_CACHE_DIR") or None
    text = "" if mode == "agent" else load_pane_text(pane_id, cache_dir)
    for badge, disp, kind, target, meta in extract_from_text(text, cwd, mode, cache_dir=cache_dir):
        print(f"{badge}\t{disp}\t{kind}\t{target}\t{meta}")


def render_header(active_mode: str) -> str:
    tabs = [
        ("all", "^a", "All"),
        ("file", "^f", "Files"),
        ("url", "^u", "URLs"),
        ("git", "^g", "Git"),
        ("code", "^k", "Code"),
        ("block", "^b", "Blocks"),
        ("line", "^l", "Lines"),
        ("agent", "^s", "Agents"),
    ]
    parts = []
    for key, shortcut, label in tabs:
        if key == active_mode:
            parts.append(f"\033[1;30;46m {label} \033[0m")
        else:
            parts.append(f"\033[2m{shortcut}\033[0m {label}")
    tab_bar = "  ".join(parts) + "  \033[2m│\033[0m  \033[1;35m^v\033[0m Vim Copy"

    if active_mode == "agent":
        hints = "\033[2mEnter: jump │ ^x: clear │ ^d: clear done │ ^/: preview │ Alt-j/k: scroll\033[0m"
    elif active_mode in ("code", "block", "line"):
        hints = "\033[2mEnter/^y: copy │ ^i: insert │ Tab: multi │ ^/: preview │ Alt-j/k: scroll\033[0m"
    else:
        hints = "\033[2mEnter: open/copy/jump │ ^y: copy │ ^i: insert │ ^o: new win │ Tab: multi │ ^/: preview\033[0m"
    return f"{tab_bar}\n{hints}"


def preview_file_fallback(target: str, start: int, end: int, highlight_line: int | None):
    print(f"\033[1;36mFile: {target}\033[0m")
    print("\033[2m" + "─" * 60 + "\033[0m")
    try:
        with open(target, "r", errors="replace") as f:
            for idx, line in enumerate(f, 1):
                if idx < start:
                    continue
                if idx > end:
                    break
                text = line.rstrip("\n")
                if highlight_line is not None and idx == highlight_line:
                    print(f"\033[1;43;30m{idx:5d} │ {text}\033[0m")
                else:
                    print(f"\033[2m{idx:5d} │\033[0m {text}")
    except OSError as e:
        print(f"Cannot read file: {e}")


def preview(kind: str, target: str, meta: str, cwd: str):
    if kind == "FILE":
        line = int(meta) if meta.isdigit() else 1
        start = max(1, line - 12)
        end = line + 45
        bat_bin = shutil.which("bat") or shutil.which("batcat")
        if bat_bin:
            cmd = [
                bat_bin,
                "--color=always",
                "--style=numbers,header",
                f"--line-range={start}:{end}",
            ]
            if meta.isdigit():
                cmd.append(f"--highlight-line={line}")
            cmd.append(target)
            os.execvp(bat_bin, cmd)
        else:
            preview_file_fallback(target, start, end, line if meta.isdigit() else None)
    elif kind == "GIT":
        os.execvp("git", ["git", "-C", cwd, "show", "--stat", "--color=always", target])
    elif kind == "URL":
        print(
            f"\033[1;34mURL\033[0m\n\n"
            f"  {target}\n\n"
            f"\033[2m────────────────────────────────────────\033[0m\n"
            f"  \033[1mEnter\033[0m   Open in browser\n"
            f"  \033[1mCtrl-y\033[0m  Copy URL to clipboard\n"
            f"  \033[1mCtrl-i\033[0m  Insert URL into pane\n"
            f"  \033[1mTab\033[0m     Multi-select items"
        )
    elif kind in ("CODE", "BLOCK", "LINE"):
        if not target or not os.path.isfile(target):
            return
        bat_bin = shutil.which("bat") or shutil.which("batcat")
        if bat_bin:
            os.execvp(bat_bin, [bat_bin, "--color=always", "--style=numbers", "--paging=never", target])
        else:
            preview_file_fallback(target, 1, 200, None)
    elif kind == "AGENT":
        proc = subprocess.run(
            ["tmux", "capture-pane", "-ep", "-S", "-40", "-t", target],
            capture_output=True,
            text=True,
        )
        if proc.returncode == 0:
            lines = proc.stdout.splitlines()
            while lines and not strip_ansi(lines[-1]).strip():
                lines.pop()
            print("\n".join(lines[-35:]))


if __name__ == "__main__":
    if len(sys.argv) >= 2 and sys.argv[1] == "preview":
        kind = sys.argv[2] if len(sys.argv) > 2 else ""
        target = sys.argv[3] if len(sys.argv) > 3 else ""
        meta = sys.argv[4] if len(sys.argv) > 4 else ""
        cwd = sys.argv[5] if len(sys.argv) > 5 else os.getcwd()
        preview(kind, target, meta, cwd)
    elif len(sys.argv) >= 2 and sys.argv[1] == "header":
        print(render_header(sys.argv[2] if len(sys.argv) > 2 else "all"))
    else:
        pane_id = sys.argv[1]
        cwd = sys.argv[2]
        mode = sys.argv[3] if len(sys.argv) > 3 else "all"
        extract(pane_id, cwd, mode)
