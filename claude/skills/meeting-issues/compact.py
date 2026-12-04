#!/usr/bin/env python3
"""Shorten a Teams meeting transcript to one line per turn.

  python3 compact.py <path>

<path> holds what read_resource returned for a meeting-transcript URI
({"meeting": {...}, "transcripts": [{"createdDateTime", "content": "WEBVTT ..."}]})
or the WEBVTT text itself. Prints "HH:MM 話者: 発言", joining a speaker's
consecutive cues into one line; several transcripts (a recurring meeting) are
separated by "== <start> ==". Exit 2 with one line on stderr when nothing can
be read.
"""
import json
import re
import sys

CUE_TIME = re.compile(r"^(\d{2}):(\d{2}):(\d{2})\.\d{3}\s+-->")
VOICE = re.compile(r"<v\s+([^>]*)>(.*?)(?:</v>|$)", re.S)


def turns(vtt):
    # [(HH:MM, speaker, text)], a speaker's run of cues joined into one.
    # A cue is a block: an optional id line, the timing line, then its text.
    # Only the lines after the timing line are speech.
    out, stamp, in_text = [], None, False
    for line in vtt.splitlines():
        line = line.strip()
        t = CUE_TIME.match(line)
        if t:
            stamp, in_text = "%s:%s" % (t.group(1), t.group(2)), True
            continue
        if not line:
            in_text = False
            continue
        if not in_text:
            continue
        m = VOICE.match(line)
        who, said = (m.group(1).strip(), m.group(2).strip()) if m else ("", line)
        said = re.sub(r"</?v[^>]*>", "", said).strip()
        if not said:
            continue
        if out and out[-1][1] == who:
            out[-1] = (out[-1][0], who, out[-1][2] + " " + said)
        else:
            out.append((stamp, who, said))
    return out


def transcripts(text):
    # [(start or "", vtt)] from the JSON read_resource gives, or bare WEBVTT.
    try:
        data = json.loads(text)
    except ValueError:
        return [("", text)] if "-->" in text else []
    items = data.get("transcripts") if isinstance(data, dict) else None
    return [(str(t.get("createdDateTime") or ""), t.get("content") or "")
            for t in items or [] if isinstance(t, dict) and isinstance(t.get("content"), str)]


def main(argv):
    if len(argv) != 1:
        print("usage: compact.py <path>", file=sys.stderr)
        return 2
    try:
        with open(argv[0], encoding="utf-8") as f:
            text = f.read()
    except OSError as e:
        print("compact.py: %s" % e, file=sys.stderr)
        return 2
    found = transcripts(text)
    lines = []
    for start, vtt in found:
        rows = turns(vtt)
        if not rows:
            continue
        if len(found) > 1:
            lines.append("== %s ==" % start)
        lines += ["%s %s: %s" % r if r[1] else "%s %s" % (r[0], r[2]) for r in rows]
    if not lines:
        print("compact.py: 文字起こしが空か、読めない形", file=sys.stderr)
        return 2
    print("\n".join(lines))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
