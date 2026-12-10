#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Nothing ticks with nobody looking. See Scripts/idle-check.sh and CLAUDE.md.

Reads Swift with its comments and string literals taken out, so braces and `//` inside a
string don't throw the count off, then follows every `{ }` block. Reports:

  - a repeating Timer, a TimelineView, a repeatForever animation or a display link with no
    `// idle:` note;
  - a loop (`while`, `repeat`, `for`) that sleeps (`.sleep(`) with no note, on it or on a loop
    around it;
  - a function that schedules itself again (asyncAfter, a Timer or a sleep, and a call to its
    own name inside) with no note;
  - `withAnimation` in a loop that awaits: refused, note or not (the #220 freeze).

A note is an `// idle:` comment on the construct's own line, or in the comment lines directly
above it (attribute lines like `@MainActor` may sit between).
"""
import os
import re
import sys

REPEATS = re.compile(r"TimelineView\s*\(|repeatForever|\brepeats:(?!\s*false\b)|Timer\.publish|makeTimerSource|CADisplayLink|displayLink\s*\(")
LOOP = re.compile(r"(?<![\w.])(while|repeat|for)\b(?!\s*:)")
FUNC = re.compile(r"\bfunc\s+(\w+)")
SLEEP = re.compile(r"\.sleep\s*\(")
AWAIT = re.compile(r"\bawait\b")
ANIM = re.compile(r"\bwithAnimation\b")
SCHEDULES = re.compile(r"asyncAfter|\bTimer\s*\(|scheduledTimer|\.sleep\s*\(")
CALL = re.compile(r"(?<![\w.])(?:self\??\.)?(\w+)\s*\(")


def split_swift(text):
    """Per line: (code with strings and comments blanked, comment text)."""
    code, comments = [[]], [[]]
    i, n = 0, len(text)
    block = 0  # nested /* */ depth

    def put(ch, into):
        if ch == "\n":
            code.append([]); comments.append([])
        else:
            into[-1].append(ch)

    while i < n:
        c = text[i]
        if block:
            if text.startswith("/*", i): block += 1; i += 2; continue
            if text.startswith("*/", i): block -= 1; i += 2; continue
            put(c, comments); i += 1; continue
        if text.startswith("//", i):
            j = text.find("\n", i)
            j = n if j < 0 else j
            comments[-1].extend(text[i:j]); i = j; continue
        if text.startswith("/*", i):
            block = 1; i += 2; continue
        m = re.match(r'(#*)("""|")', text[i:i + 8])
        if m:
            hashes, quote = m.group(1), m.group(2)
            end = quote + hashes
            j = i + len(m.group(0))
            code[-1].append('"')
            while j < n and not text.startswith(end, j):
                if text[j] == "\\" and not hashes: j += 2; continue
                if text[j] == "\n": put("\n", code)
                j += 1
            code[-1].append('"')
            i = j + len(end); continue
        put(c, code); i += 1
    return ["".join(c) for c in code], ["".join(c) for c in comments]


class Frame:
    def __init__(self, kind, line, noted, name=None):
        self.kind, self.line, self.noted, self.name = kind, line, noted, name
        self.sleeps = self.awaits = self.schedules = self.calls_self = False
        self.anims = []


def check(path, report):
    code, comments = split_swift(open(path, encoding="utf-8").read())

    def noted(i):
        if "idle:" in comments[i]: return True
        j = i - 1
        while j >= 0:
            if code[j].strip().startswith("@") and "idle:" not in comments[j]: j -= 1; continue
            if code[j].strip() or not comments[j].strip(): return False
            if "idle:" in comments[j]: return True
            j -= 1
        return False

    stack, pending = [], None
    for i, line in enumerate(code):
        ln = i + 1
        if REPEATS.search(line) and not noted(i):
            report(path, ln, "repeats: add an `// idle:` note saying what it costs with nobody looking")
        last_brace = None
        for seg, brace in re.findall(r"([^{}]*)([{}]?)", line):
            for f in stack:
                if f.kind == "other": continue
                if SLEEP.search(seg): f.sleeps = True
                if AWAIT.search(seg): f.awaits = True
                if SCHEDULES.search(seg): f.schedules = True
                if f.name and any(m == f.name for m in CALL.findall(seg)): f.calls_self = True
                if ANIM.search(seg): f.anims.append(ln)
            m = None
            for m in LOOP.finditer(seg): pass
            # `} while cond` ends a repeat block: no block follows it.
            if m and not (m.group(1) == "while" and last_brace == "}" and seg[:m.start()].strip() == ""):
                pending = ("loop", i, None)
            fm = FUNC.search(seg)
            if fm: pending = ("func", i, fm.group(1))
            if brace == "{":
                if pending:
                    kind, at, name = pending
                    stack.append(Frame(kind, at + 1, noted(at), name))
                    pending = None
                else:
                    stack.append(Frame("other", ln, False))
            elif brace == "}":
                pending = None  # a body-less `func` in a protocol
                if not stack:
                    report(path, ln, "unbalanced `}`: the check can't follow this file"); return
                close(stack.pop(), stack, path, report)
            if brace: last_brace = brace
    if stack:
        report(path, len(code), "unclosed block: the check can't follow this file")


def close(f, stack, path, report):
    if f.kind == "loop":
        if f.awaits or f.sleeps:
            for ln in f.anims:
                report(path, ln, "withAnimation in a loop that awaits: animations pile up while the view isn't drawn; use a TimelineView")
        if f.sleeps and not f.noted:
            outer = next((g for g in reversed(stack) if g.kind == "loop"), None)
            if outer: outer.sleeps = True  # the loop around it answers for it
            else: report(path, f.line, "loop that sleeps: add an `// idle:` note saying how it stops with nobody looking")
    elif f.kind == "func":
        if f.schedules and f.calls_self and not f.noted:
            report(path, f.line, f"`{f.name}` schedules itself again: add an `// idle:` note saying what it costs with nobody looking")


def main():
    root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
    paths = sys.argv[1:] or [os.path.join(root, "Sources")]
    bad = []
    def report(p, ln, msg):
        entry = f"{os.path.relpath(p)}:{ln}: {msg}"
        if entry not in bad: bad.append(entry)
    for p in paths:
        files = [p] if os.path.isfile(p) else sorted(
            os.path.join(d, f) for d, _, fs in os.walk(p) for f in fs if f.endswith(".swift"))
        if not files and not os.path.exists(p):
            print(f"{p}: no such file or folder"); return 2
        for f in files: check(f, report)
    print("\n".join(bad)) if bad else None
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
