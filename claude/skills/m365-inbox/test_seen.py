import json
import os
import subprocess
import sys

import pytest

SCRIPT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "seen.py")
DAY = 86400


@pytest.fixture
def seen_path(tmp_path):
    return tmp_path / "nested" / "dir" / "seen.json"


def run(seen_path, *args, stdin="[]"):
    env = dict(os.environ, M365_INBOX_SEEN=str(seen_path))
    return subprocess.run(
        [sys.executable, SCRIPT, *args],
        input=stdin, capture_output=True, text=True, env=env, check=False,
    )


def test_filter_without_file_returns_all_in_order(seen_path):
    r = run(seen_path, "filter", stdin='["3", "1", "2"]')
    assert r.returncode == 0
    assert json.loads(r.stdout) == ["3", "1", "2"]


def test_add_creates_parent_dir_and_filter_excludes(seen_path):
    r = run(seen_path, "add", "--now", "1000", stdin='["1", "2"]')
    assert r.returncode == 0
    assert r.stdout.strip() == "2"
    assert seen_path.exists()
    r = run(seen_path, "filter", stdin='["1", "3", "2", "4"]')
    assert json.loads(r.stdout) == ["3", "4"]


def test_add_is_idempotent(seen_path):
    run(seen_path, "add", "--now", "1000", stdin='["1"]')
    r = run(seen_path, "add", "--now", "1000", stdin='["1", "1"]')
    assert r.stdout.strip() == "1"
    data = json.loads(seen_path.read_text())
    assert list(data["ids"]) == ["1"]


def test_numeric_ids_match_strings(seen_path):
    run(seen_path, "add", "--now", "1000", stdin="[123]")
    r = run(seen_path, "filter", stdin='["123", 456]')
    assert json.loads(r.stdout) == ["456"]
    assert "123" in json.loads(seen_path.read_text())["ids"]


def test_prune_keeps_exactly_30_days_drops_older(seen_path):
    now = 100 * DAY
    seen_path.parent.mkdir(parents=True)
    seen_path.write_text(json.dumps({"ids": {
        "keep": now - 30 * DAY,
        "drop": now - 30 * DAY - 1,
    }}))
    r = run(seen_path, "add", "--now", str(now), stdin="[]")
    assert r.stdout.strip() == "1"
    assert list(json.loads(seen_path.read_text())["ids"]) == ["keep"]


@pytest.mark.parametrize("content", ["{not json", "[1, 2]", '{"ids": [1]}', ""])
def test_broken_or_wrong_shape_is_empty_with_warning(seen_path, content):
    seen_path.parent.mkdir(parents=True)
    seen_path.write_text(content)
    r = run(seen_path, "filter", stdin='["1"]')
    assert r.returncode == 0
    assert json.loads(r.stdout) == ["1"]
    assert len(r.stderr.strip().splitlines()) == 1


def test_missing_file_is_empty_without_crash(seen_path):
    r = run(seen_path, "filter", stdin='["1"]')
    assert r.returncode == 0
    assert json.loads(r.stdout) == ["1"]


def test_invalid_stdin_fails(seen_path):
    r = run(seen_path, "filter", stdin='{"a": 1}')
    assert r.returncode != 0
