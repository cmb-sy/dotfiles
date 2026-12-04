import json
import subprocess
import sys
from pathlib import Path

CMD = [sys.executable, str(Path(__file__).with_name("compact.py"))]

VTT = """WEBVTT

a1/1-0
00:00:05.120 --> 00:00:07.000
<v 話者A>おはようございます。</v>

a1/2-0
00:00:07.500 --> 00:00:09.000
<v 話者A>始めます。</v>

b2/1-0
00:01:10.000 --> 00:01:12.000
<v 話者B>資料は私が直します。</v>
"""


def run(tmp_path, text):
    p = tmp_path / "t.txt"
    p.write_text(text, encoding="utf-8")
    return subprocess.run(CMD + [str(p)], capture_output=True, text=True)


def wrap(*vtts):
    return json.dumps({"meeting": {"subject": "x"},
                       "transcripts": [{"createdDateTime": "2026-12-0%dT00:00:00Z" % (i + 1), "content": v}
                                       for i, v in enumerate(vtts)]})


def test_joins_a_speakers_run_and_keeps_the_first_time(tmp_path):
    r = run(tmp_path, wrap(VTT))
    assert r.returncode == 0
    assert r.stdout.splitlines() == ["00:00 話者A: おはようございます。 始めます。",
                                     "00:01 話者B: 資料は私が直します。"]


def test_several_transcripts_are_separated(tmp_path):
    r = run(tmp_path, wrap(VTT, VTT))
    lines = r.stdout.splitlines()
    assert lines[0] == "== 2026-12-01T00:00:00Z ==" and "== 2026-12-02T00:00:00Z ==" in lines


def test_bare_webvtt_is_read(tmp_path):
    assert run(tmp_path, VTT).stdout.splitlines()[1] == "00:01 話者B: 資料は私が直します。"


def test_a_cue_without_speaker_is_kept_without_name(tmp_path):
    r = run(tmp_path, "WEBVTT\n\n00:02:00.000 --> 00:02:01.000\n名前のない発言\n")
    assert r.stdout.strip() == "00:02 名前のない発言"


def test_empty_or_broken_input_exits_2_with_one_line(tmp_path):
    for text in [wrap(), "{bad", json.dumps({"transcripts": [{"content": 3}]}), ""]:
        r = run(tmp_path, text)
        assert r.returncode == 2 and r.stdout == "" and len(r.stderr.strip().splitlines()) == 1


def test_missing_file_exits_2(tmp_path):
    r = subprocess.run(CMD + [str(tmp_path / "none")], capture_output=True, text=True)
    assert r.returncode == 2
