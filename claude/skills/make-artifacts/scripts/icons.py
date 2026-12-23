"""AWS architecture icons, fetched from AWS and kept outside the repository."""
from __future__ import annotations

import html
import os
import re
import urllib.request
import zipfile
from pathlib import Path

CACHE = Path(os.environ.get("MAKE_ARTIFACTS_CACHE", Path.home() / ".cache/make-artifacts"))
PAGE = "https://aws.amazon.com/architecture/icons/"
_index: dict[str, str] = {}
_zip: zipfile.ZipFile | None = None

# Short names for the ones used most. Anything else goes by its AWS file name.
ALIAS = {
    "s3": "simple-storage-service", "kms": "key-management-service",
    "firehose": "data-firehose", "sqs": "simple-queue-service",
    "sns": "simple-notification-service", "ecs": "elastic-container-service",
    "pc": "client", "people": "users", "person": "user", "cloud": "internet",
    "app": "generic-application", "doc": "document", "search": "magnifying-glass",
}


def _get(url):
    req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0"})
    with urllib.request.urlopen(req, timeout=60) as r:
        return r.read()


def _load():
    global _zip
    if _zip is not None:
        return
    path = CACHE / "aws-icons.zip"
    if not path.exists():
        found = re.search(r'https://[^"\s]+/Icon-package_[^"\s]+\.zip',
                          _get(PAGE).decode("utf-8", "replace"))
        if not found:
            raise SystemExit(f"make-artifacts: アイコンの配布先が見つからない。{PAGE} から zip を取り、{path} に置く")
        CACHE.mkdir(parents=True, exist_ok=True)
        part = path.with_suffix(".part")
        part.write_bytes(_get(found.group(0)))
        part.replace(path)
    _zip = zipfile.ZipFile(path)
    for n in _zip.namelist():
        m = re.search(r"/Arch_(?:AWS-|Amazon-)?([^/]+)_64\.svg$", n) or \
            re.search(r"/Res_48_Light/Res_([^/]+)_48_Light\.svg$", n)
        if m and "__MACOSX" not in n:
            _index.setdefault(m.group(1).lower(), n)


def names():
    _load()
    return sorted(_index)


def svg(name, place, size, uid, label):
    """The icon as an inline drawing, size px square. uid keeps its inner ids apart."""
    _load()
    key = ALIAS.get(name.lower(), name.lower())
    if key not in _index:
        near = [n for n in _index if name.lower() in n][:8]
        raise ValueError(f"アイコン {name} が無い。近い名前: {', '.join(near) or 'なし'}")
    raw = _zip.read(_index[key]).decode("utf-8")
    side = float(re.search(r'viewBox="0 0 ([\d.]+)', raw).group(1))
    body = re.search(r"<svg[^>]*>(.*)</svg>", raw, re.S).group(1)
    body = re.sub(r"<title>.*?</title>|<desc>.*?</desc>|<!--.*?-->", "", body, flags=re.S)
    ids = {i: f"{uid}-{n}" for n, i in enumerate(dict.fromkeys(re.findall(r'\bid="([^"]+)"', body)))}
    used = set(re.findall(r'(?:url\(#|href="#)([^)"]+)', body))
    body = re.sub(r'\s+id="([^"]+)"', lambda m: f' id="{ids[m.group(1)]}"' if m.group(1) in used else "", body)
    body = re.sub(r'(url\(#|href="#)([^)"]+)', lambda m: m.group(1) + ids[m.group(2)], body)
    body = re.sub(r">\s+<", "><", body.strip())
    return (f'<svg aria-label="{html.escape(label)}" style="{place}" width="{size}" height="{size}" '
            f'viewBox="0 0 {size} {size}"><g transform="scale({size / side:g})">{body}</g></svg>')
