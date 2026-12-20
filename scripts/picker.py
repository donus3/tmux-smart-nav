#!/usr/bin/env python3
"""
Extract verified file paths (with optional :line:col), URLs, and Git SHAs
from a tmux pane capture, ordered most-recent-first (bottom of pane first).
"""

import os
import re
import subprocess
import sys

ANSI_RE = re.compile(r"\x1b\[[0-9;]*[a-zA-Z]|\x1b\][^\x07]*\x07")
URL_RE = re.compile(
    r"(?:https?://|file:///)[^\s<>\"'`\)\]]+|(?:localhost|127\.0\.0\.1):\d{2,5}(?:/[^\s<>\"'`\)\]]*)?"
)
# Matches file paths with optional :line or :line:col, or Python 'File "x.py", line 12'
PY_TRACE_RE = re.compile(r'File "([^"]+)", line (\d+)')
# Matches multi-segment paths OR single filenames with an extension (e.g. .tmux.conf, main.go:42)
PATH_RE = re.compile(
    r"(?<![A-Za-z0-9_])((?:~|\.\.?|/)?[A-Za-z0-9_.\-@]+(?:/[A-Za-z0-9_.\-@+]+)+(?::\d+(?::\d+)?)?|"
    r"(?:\.?[A-Za-z0-9_\-]+\.[A-Za-z0-9]{1,10})(?::\d+(?::\d+)?)?)"
)
SHA_RE = re.compile(r"(?<![0-9a-fA-F])([0-9a-f]{7,40})(?![0-9a-fA-F])")

TRAILING_PUNCT = ".,;:!?)]}'\">"

COLORS = {
    "FILE": "\033[1;36mFILE\033[0m",
    "URL": "\033[1;34mURL \033[0m",
    "GIT": "\033[1;33mGIT \033[0m",
}


def strip_ansi(text: str) -> str:
    return ANSI_RE.sub("", text)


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


def resolve_file(raw: str, cwd: str, root: str):
    """Return (abs_path, line_num, display) if raw points to an existing file."""
    cleaned = raw.rstrip(TRAILING_PUNCT)
    # Strip git diff prefixes a/ or b/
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
        search_paths = (
            [expanded]
            if os.path.isabs(expanded)
            else [
                os.path.normpath(os.path.join(cwd, expanded)),
                *(
                    [os.path.normpath(os.path.join(root, expanded))]
                    if root and root != cwd
                    else []
                ),
            ]
        )
        for p in search_paths:
            if os.path.isfile(p):
                rel = os.path.relpath(p, cwd) if p.startswith(cwd + os.sep) else p
                disp = f"{rel}:{line}" if line else rel
                return (p, line, disp)
    return None


def verify_shas(shas: list[str], cwd: str) -> dict[str, str]:
    """Batch-verify candidate SHAs via git cat-file --batch-check."""
    if not shas:
        return {}
    proc = subprocess.run(
        ["git", "-C", cwd, "cat-file", "--batch-check=%(objectname) %(objecttype)"],
        input="\n".join(shas) + "\n",
        capture_output=True,
        text=True,
    )
    valid = {}
    if proc.returncode != 0:
        return valid
    for cand, out_line in zip(shas, proc.stdout.splitlines()):
        parts = out_line.split()
        if len(parts) == 2 and parts[1] == "commit":
            valid[cand] = parts[0][:8]
    return valid


def extract(pane_id: str, cwd: str, mode: str = "all"):
    proc = subprocess.run(
        ["tmux", "capture-pane", "-p", "-J", "-S", "-1500", "-t", pane_id],
        capture_output=True,
        text=True,
    )
    if proc.returncode != 0:
        return

    lines = strip_ansi(proc.stdout).splitlines()
    lines.reverse()  # Bottom-most (most recent) items appear first

    in_git = is_git_repo(cwd)
    root = git_root(cwd) if in_git else ""

    seen = set()
    items = []  # (kind, display, target, line_num)
    sha_candidates = []
    sha_seen = set()

    for ln in lines:
        if mode in ("all", "url"):
            for m in URL_RE.finditer(ln):
                url = m.group(0).rstrip(TRAILING_PUNCT)
                if url.startswith(("localhost:", "127.0.0.1:")):
                    target_url = "http://" + url
                else:
                    target_url = url
                key = ("URL", target_url)
                if key not in seen:
                    seen.add(key)
                    items.append(("URL", url, target_url, ""))

        if mode in ("all", "file"):
            for m in PY_TRACE_RE.finditer(ln):
                res = resolve_file(f"{m.group(1)}:{m.group(2)}", cwd, root)
                if res:
                    p, lno, disp = res
                    key = ("FILE", p, lno)
                    if key not in seen:
                        seen.add(key)
                        items.append(("FILE", disp, p, lno))

            for m in PATH_RE.finditer(ln):
                raw = m.group(1)
                if raw.startswith(("http://", "https://", "//")):
                    continue
                res = resolve_file(raw, cwd, root)
                if res:
                    p, lno, disp = res
                    key = ("FILE", p, lno)
                    if key not in seen:
                        seen.add(key)
                        items.append(("FILE", disp, p, lno))

        if mode in ("all", "git") and in_git:
            for m in SHA_RE.finditer(ln):
                s = m.group(1)
                if s not in sha_seen and not s.isdigit():
                    sha_seen.add(s)
                    sha_candidates.append(s)

    if mode in ("all", "git") and in_git and sha_candidates:
        valid = verify_shas(sha_candidates[:80], cwd)
        for cand in sha_candidates[:80]:
            if cand in valid:
                short = valid[cand]
                key = ("GIT", short)
                if key not in seen:
                    seen.add(key)
                    # Fetch one-line subject
                    subj = subprocess.run(
                        ["git", "-C", cwd, "show", "-s", "--format=%s", short],
                        capture_output=True,
                        text=True,
                    ).stdout.strip()
                    disp = f"{short}  {subj[:60]}" if subj else short
                    items.append(("GIT", disp, short, ""))

    for kind, disp, target, lno in items:
        badge = COLORS[kind]
        # Tab-delimited: col1=badge, col2=display, col3=kind, col4=target, col5=line
        print(f"{badge}\t{disp}\t{kind}\t{target}\t{lno}")


def preview(kind: str, target: str, lno: str, cwd: str):
    if kind == "FILE":
        line = int(lno) if lno.isdigit() else 1
        start = max(1, line - 12)
        end = line + 40
        cmd = [
            "bat",
            "--color=always",
            "--style=numbers,header",
            f"--line-range={start}:{end}",
        ]
        if lno.isdigit():
            cmd.append(f"--highlight-line={line}")
        cmd.append(target)
        os.execvp("bat", cmd)
    elif kind == "GIT":
        os.execvp("git", ["git", "-C", cwd, "show", "--stat", "--color=always", target])
    elif kind == "URL":
        print(f"\033[1;34mURL\033[0m\n\n{target}\n\n[Enter] Open in browser\n[Ctrl-y] Copy URL\n[Ctrl-i] Insert into pane")


if __name__ == "__main__":
    if len(sys.argv) >= 2 and sys.argv[1] == "preview":
        preview(sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5])
    else:
        pane_id = sys.argv[1]
        cwd = sys.argv[2]
        mode = sys.argv[3] if len(sys.argv) > 3 else "all"
        extract(pane_id, cwd, mode)
