#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Nothing ticks with nobody looking. See Scripts/idle-check.sh and CLAUDE.md.

Reads Swift with its comments, string literals (interpolations included) and regex literals
taken out, so braces and `//` inside them don't throw the count off, then follows every
`{ }` block. Reports:

  - a repeating Timer, a TimelineView, a repeatForever animation or a display link with no
    `// idle:` note;
  - a loop (`while`, `repeat`, `for`) that sleeps, in its body or its condition, with no note
    on it or on a loop around it;
  - a function that schedules itself again (asyncAfter, a Timer or a sleep, and a call to its
    own name inside) with no note;
  - `withAnimation` in a loop that awaits, a repeating timer's closure or a function that
    schedules itself: refused, note or not (the #220 freeze).

Only the first branch of each `#if` is read.

A note is an `// idle:` comment on the line where the construct starts, or in the comment
lines directly above it (attribute lines like `@MainActor` may sit between, and may hold it).

Exit 0 clean, 1 with findings, 2 when a file can't be read or followed.
"""
import os
import re
import sys

REPEATS = re.compile(r"TimelineView\s*\(|repeatForever|\brepeats:(?!\s*false\b)|Timer\.publish|makeTimerSource|CADisplayLink\s*\(|displayLink\s*\(")
# Timers whose closure runs again and again, with nobody looking unless the note says otherwise.
TIMER = re.compile(r"\brepeats:(?!\s*false\b)|makeTimerSource|CADisplayLink\s*\(")
# `for` followed by a name and a colon is an argument label (`init(for device: X)`).
LOOP = re.compile(r"(?<![\w.])(while|repeat|for)\b(?!\s*:)(?!\s+\w+\s*:)")
ATTRIBUTES_ONLY = re.compile(r"^\s*(@\w+(\([^)]*\))?\s*)+$")
FUNC = re.compile(r"\bfunc\s+(\w+)")
SLEEP = re.compile(r"(?<!\w)u?sleep\s*\(")
AWAIT = re.compile(r"\bawait\b")
ANIM = re.compile(r"\bwithAnimation\b")
SCHEDULES = re.compile(r"asyncAfter|afterDelay:|\bTimer\s*\(|scheduledTimer|(?<!\w)u?sleep\s*\(")
CALL = re.compile(r"(?<![\w.])(?:[A-Z]\w*\.|self\??\.)?(\w+)\s*\(")


class Unfollowable(Exception):
    pass


def split_swift(text):
    """Per line: code with strings, regexes and comments blanked, and the comment text."""
    code, comments = [[]], [[]]
    n = len(text)

    def newline():
        code.append([]); comments.append([])

    def skip_string(i):
        """`i` at the opening quote (after any `#`s). Returns the index after the close."""
        hashes = 0
        while i < n and text[i] == "#": hashes += 1; i += 1
        quote = '"""' if text.startswith('"""', i) else '"'
        end = quote + "#" * hashes
        i += len(quote)
        while i < n and not text.startswith(end, i):
            if text[i] == "\\" and text.startswith("#" * hashes, i + 1):
                k = i + 1 + hashes
                if k < n and text[k] == "(":
                    i = skip_interpolation(k + 1); continue
                if k < n and text[k] == "\n": newline()
                i = k + 1; continue
            if text[i] == "\n": newline()
            i += 1
        if i >= n: raise Unfollowable("unclosed string")
        return i + len(end)

    def skip_interpolation(i):
        depth = 1
        while i < n:
            c = text[i]
            if c == '"' or (c == "#" and re.match(r'#+"', text[i:])): i = skip_string(i); continue
            if c == "\n": newline()
            elif c == "(": depth += 1
            elif c == ")":
                depth -= 1
                if depth == 0: return i + 1
            i += 1
        raise Unfollowable("unclosed interpolation")

    def regex_end(i):
        """A regex literal at `i`, `#/.../#` or `/.../` where an expression starts: its end."""
        m = re.match(r"(#+)/", text[i:])
        if m:
            end = "/" + m.group(1)
            j = text.find(end, i + len(m.group(0)))
            if j < 0: raise Unfollowable("unclosed regex")
            for _ in range(text.count("\n", i, j)): newline()
            return j + len(end)
        if text[i] != "/" or i + 1 >= n or text[i + 1] in " /*\n": return None
        before = "".join(code[-1]).rstrip()
        if before and before[-1] not in "=(,:[{&|" and not before.endswith("return"): return None
        j = i + 1
        while j < n and text[j] != "\n":
            if text[j] == "\\": j += 2; continue
            if text[j] == "/": return j + 1
            j += 1
        return None

    i, block = 0, 0  # block: nested /* */ depth
    while i < n:
        c = text[i]
        if block:
            if text.startswith("/*", i): block += 1; i += 2; continue
            if text.startswith("*/", i): block -= 1; i += 2; continue
            if c == "\n": newline()
            else: comments[-1].append(c)
            i += 1; continue
        if text.startswith("//", i):
            j = text.find("\n", i)
            j = n if j < 0 else j
            comments[-1].extend(text[i:j]); i = j; continue
        if text.startswith("/*", i): block = 1; i += 2; continue
        if c == '"' or (c == "#" and re.match(r'#+"', text[i:i + 8])):
            i = skip_string(i); code[-1].append('""'); continue
        if c in "#/":
            j = regex_end(i)
            if j is not None: i = j; code[-1].append("re"); continue
        if c == "\n": newline()
        else: code[-1].append(c)
        i += 1
    return ["".join(c) for c in code], ["".join(c) for c in comments]


class Frame:
    def __init__(self, kind, line, noted, name=None, keyword=None):
        self.kind, self.line, self.noted, self.name, self.keyword = kind, line, noted, name, keyword
        self.sleeps = self.awaits = self.schedules = self.calls_self = False
        self.anims = []

    def take(self, seg, ln, innermost=True, sleep_seg=None):
        # A sleep is the innermost loop's: a loop around it hears of it only if that one has
        # no note (`close`). A sleep in a loop's own header or `} while` tail is that loop's.
        if self.kind == "loop":
            if innermost and SLEEP.search(seg if sleep_seg is None else sleep_seg): self.sleeps = True
        elif SLEEP.search(seg): self.sleeps = True
        if AWAIT.search(seg): self.awaits = True
        if SCHEDULES.search(seg): self.schedules = True
        if self.name and (self.name in CALL.findall(seg)
                          or re.search(r"#selector\(\s*(?:\w+\.)?" + re.escape(self.name) + r"\b", seg)):
            self.calls_self = True
        if ANIM.search(seg): self.anims.append(ln)


def header_open(p):
    h = "".join(p.header)
    return h.count("(") > h.count(")")


class Pending:
    """A loop or func keyword seen, its block not open yet; collects the header."""
    def __init__(self, kind, line, name=None, keyword=None):
        self.kind, self.line, self.name, self.keyword = kind, line, name, keyword
        self.header = []


def check(path, report):
    try:
        text = open(path, encoding="utf-8").read()
        code, comments = split_swift(text)
    except (UnicodeDecodeError, Unfollowable) as e:
        report(path, 0, f"can't follow this file: {e}", fatal=True); return
    # Only the first branch of an `#if` is read: the others would open their braces again.
    branches = []
    for k, line in enumerate(code):
        word = line.strip().split(" ")[0]
        if word == "#if": branches.append(False)
        elif word in ("#elseif", "#else") and branches: branches[-1] = True
        elif word == "#endif" and branches: branches.pop(); code[k] = ""; continue
        if any(branches): code[k] = ""

    def note(j):
        return re.search(r"//\s*idle:", comments[j]) is not None

    def noted(i):
        if note(i): return True
        j = i - 1
        while j >= 0:
            if ATTRIBUTES_ONLY.match(code[j]):
                if note(j): return True
                j -= 1; continue
            if code[j].strip() or not comments[j].strip(): return False
            if note(j): return True
            j -= 1
        return False

    def statement_start(i):
        """The line that opened the call `i` is inside: `Timer(` for a `repeats: true` below it."""
        depth = code[i][:REPEATS.search(code[i]).start()].count(")") - code[i][:REPEATS.search(code[i]).start()].count("(")
        j = i
        while depth >= 0 and j > 0 and i - j < 20:
            j -= 1
            depth += code[j].count(")") - code[j].count("(")
        return j if depth < 0 else i

    stack, pending = [], None
    for i, line in enumerate(code):
        ln = i + 1
        if REPEATS.search(line) and not (noted(i) or noted(statement_start(i))):
            report(path, ln, "repeats: add an `// idle:` note saying what it costs with nobody looking")
        last_brace, repeat_tail = None, False
        for m in re.finditer(r"([^{}]*)([{}]?)", line):
            seg, brace = m.group(1), m.group(2)
            if not seg and not brace: continue
            lm = None
            for lm in LOOP.finditer(seg): pass
            # `} while cond` ends a repeat block: no block follows it.
            if lm and lm.group(1) == "while" and last_brace == "}" and seg[:lm.start()].strip() == "":
                lm = None
            # `init(for device:)`: an argument label, not a loop. So is one inside a
            # declaration's parameter list still open on an earlier line.
            if lm and (re.search(r"[(,]\s*$", seg[:lm.start()])
                       or (pending and pending.kind == "func" and header_open(pending))):
                lm = None
            # What a loop around this one may count as its own sleep: not this loop's header,
            # nor the condition after a repeat block it already counted.
            if repeat_tail or (pending and pending.kind == "loop"): sleep_seg = ""
            elif lm: sleep_seg = seg[:lm.start()]
            else: sleep_seg = seg
            inner = next((g for g in reversed(stack) if g.kind == "loop"), None)
            for f in stack:
                if f.kind != "other": f.take(seg, ln, innermost=f is inner, sleep_seg=sleep_seg)
            if pending: pending.header.append(seg)
            if lm: pending = Pending("loop", i, keyword=lm.group(1)); pending.header.append(seg[lm.end():])
            fm = FUNC.search(seg)
            if fm: pending = Pending("func", i, name=fm.group(1)); pending.header.append(seg[fm.end():])
            if brace == "{":
                # A closure in a loop's condition, like `first(where: { ... })`, or in a default
                # argument, isn't the body.
                in_condition = pending and (re.search(r"[(,:=]\s*$", seg) or header_open(pending))
                if pending and not in_condition:
                    f = Frame(pending.kind, pending.line + 1, noted(pending.line), pending.name, pending.keyword)
                    f.take("".join(pending.header), pending.line + 1)
                    stack.append(f)
                    pending = None
                elif not pending and TIMER.search(line):
                    stack.append(Frame("timer", ln, False))  # a repeating timer's closure
                else:
                    stack.append(Frame("other", ln, False))
            elif brace == "}":
                if not stack:
                    report(path, ln, "can't follow this file: unbalanced `}`", fatal=True); return
                f = stack.pop()
                if f.kind == "loop" and f.keyword == "repeat":
                    f.take(line[m.end():], ln)  # `} while <cond>` is part of the loop
                    repeat_tail = True
                close(f, stack, path, report)
                # The end of a protocol: a `func` with no body. (A closure closing inside a
                # header leaves its loop or func waiting, as it should.)
                if pending and pending.kind == "func" and f.kind == "other" and not header_open(pending):
                    pending = None
            if brace: last_brace = brace
    if stack:
        report(path, len(code), "can't follow this file: unclosed block", fatal=True)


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
        if f.schedules and f.calls_self:
            if not f.noted:
                report(path, f.line, f"`{f.name}` schedules itself again: add an `// idle:` note saying what it costs with nobody looking")
            for ln in f.anims:
                report(path, ln, "withAnimation in a function that schedules itself: animations pile up while the view isn't drawn; use a TimelineView")
    elif f.kind == "timer":
        for ln in f.anims:
            report(path, ln, "withAnimation in a repeating timer: animations pile up while the view isn't drawn; use a TimelineView")


def main():
    root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
    paths = sys.argv[1:] or [os.path.join(root, "Sources")]
    found, fatal_seen = [], [False]

    def report(p, ln, msg, fatal=False):
        if fatal: fatal_seen[0] = True
        rel = os.path.relpath(p)
        entry = f"{p if rel.startswith('..') else rel}:{ln}: {msg}"
        if entry not in found: found.append(entry)

    for p in paths:
        if not os.path.exists(p):
            print(f"{p}: no such file or folder"); return 2
        files = [p] if os.path.isfile(p) else sorted(
            os.path.join(d, f) for d, _, fs in os.walk(p) for f in fs if f.endswith(".swift"))
        for f in files: check(f, report)
    if found: print("\n".join(found))
    return 2 if fatal_seen[0] else 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())
