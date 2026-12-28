#!/usr/bin/env python3
"""Sort a repository's files by how to read them, and check a study page against them.

  repo_study.py inventory <repo> [--scope <path>] [--commit <rev>]
  repo_study.py check <html> <repo> --coverage <tsv> [--scope <path>]

Files are read with git at one commit, never from the working tree, so a
symlink in the repository cannot lead out of it.
Exit: 0 ok, 2 unusable input, 3 the check found something wrong.
"""

import argparse
import os
import posixpath
import re
import signal
import subprocess
import sys
from collections import Counter
from html.parser import HTMLParser
from typing import List, NamedTuple, Optional
from urllib.parse import quote, unquote

KB = 1024
SYMLINK, SUBMODULE = "120000", "160000"
VENDORED = {"node_modules", "vendor", "third_party", ".venv"}
DATA = (".json", ".jsonl", ".csv", ".tsv", ".xml", ".svg", ".ipynb", ".sql")
# Lock files whose names do not end in ".lock".
LOCKS = {
    ".terraform.lock.hcl",
    "bun.lockb",
    "conda-lock.yml",
    "go.sum",
    "go.work.sum",
    "gradle.lockfile",
    "lazy-lock.json",
    "npm-shrinkwrap.json",
    "package-lock.json",
    "package.resolved",
    "packages.lock.json",
    "pnpm-lock.yaml",
    "pylock.toml",
}
GITHUB = re.compile(
    r"(?:(?:https?|ssh|git)://)?(?:[^@/\s]+@)?(?:www\.|ssh\.)?github\.com(?::\d+)?[:/]"
    r"([\w.-]+)/([\w.-]+?)(?:\.git)?/?",
    re.ASCII | re.IGNORECASE,
)

SECTIONS = ("summary", "map", "flows", "base", "reasons", "risks", "where", "unknown")
# Text in these does not count as the content of a section.
QUIET = {"h1", "h2", "h3", "h4", "h5", "h6", "script", "style"}
HREF = ("href", "xlink:href")
HREF_LOADERS = {"base", "feimage", "image", "link", "script", "use"}
# The page quotes a repository nobody vouches for, so nothing in it may run.
ACTIVE = {
    "animate",
    "applet",
    "base",
    "embed",
    "form",
    "frame",
    "iframe",
    "object",
    "script",
    "set",
}
CSP = (
    "default-src 'none'; style-src 'unsafe-inline'; img-src data:; "
    "base-uri 'none'; form-action 'none'"
)
# A policy only covers what comes after it, and only from inside <head>.
# Only HTML's own whitespace: any other character there makes a browser close <head>.
OPENING = re.compile(
    r"[ \t\r\n\f]*".join(
        [
            "<!DOCTYPE html>",
            r'<html lang="[A-Za-z0-9-]+">',
            "<head>",
            '<meta charset="utf-8">',
            '<meta http-equiv="Content-Security-Policy" content="'
            + re.escape(CSP)
            + '">',
        ]
    )
)
LINE_RANGE = re.compile(r"(.+):([0-9]{1,9}(?:-[0-9]{1,9})?)", re.DOTALL)
CSS_COMMENT = re.compile(r"/\*.*?\*/", re.DOTALL)
CSS_LOAD = re.compile(
    r"@import\b[^;\n]*|\burl\((?!\s*['\"]?\s*(?:data:|#))[^)]*\)?", re.IGNORECASE
)
CSS_LINK = re.compile(r"\burl\(\s*['\"]?#([^'\")\s]+)", re.IGNORECASE)
# SVG attributes whose value is CSS.
SVG_CSS = {
    "clip-path",
    "fill",
    "filter",
    "marker-end",
    "marker-mid",
    "marker-start",
    "mask",
    "stroke",
}
SECRETS = {
    "AWS のキー ID": re.compile(r"(?:AKIA|ASIA)[0-9A-Z]{16}"),
    "GitHub のトークン": re.compile(r"(?:gh[pousr]|github_pat)_[A-Za-z0-9_]{20,}"),
    "秘密鍵": re.compile(r"-----BEGIN [A-Z0-9 ]*PRIVATE KEY"),
    # Not "task-..."; \b would also miss a key that follows Japanese text.
    "sk- で始まるキー": re.compile(r"(?<![A-Za-z0-9])sk-[A-Za-z0-9_-]{20,}"),
    "Slack のトークン": re.compile(r"(?:xox[a-z]|xapp)-[A-Za-z0-9-]{10,}"),
    "Slack の投稿用 URL": re.compile(r"hooks\.slack\.com/services/T\w+/B\w+/\w+"),
    "AWS の秘密のキー": re.compile(
        r"aws_secret_access_key\W{1,5}[A-Za-z0-9/+]{40}", re.IGNORECASE
    ),
    "Google の API キー": re.compile(r"AIza[A-Za-z0-9_-]{35}"),
    "Stripe のキー": re.compile(r"[sr]k_live_[A-Za-z0-9]{16,}"),
    "GitLab のトークン": re.compile(r"glpat-[A-Za-z0-9_-]{20,}"),
    "npm のトークン": re.compile(r"npm_[A-Za-z0-9]{36}"),
    "JWT": re.compile(r"eyJ[A-Za-z0-9_-]{8,}\.eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]+"),
}


class Unusable(Exception):
    """The input cannot be worked with; the message says why."""


class GitError(Unusable):
    pass


class File(NamedTuple):
    path: str  # printable form, the one used in listings, coverage and data-ref
    link: str  # the same path, quoted for a URL
    mode: str
    oid: str
    size: int


class Ref(NamedTuple):
    line: int
    tag: str
    href: Optional[str]
    text: str  # the data-ref
    shown: List[str]  # pieces of the text the reader sees


def printable(text):
    return re.sub(r"[\x00-\x1f\x7f-\x9f]", lambda m: f"\\x{ord(m[0]):02x}", text)


def read_text(path):
    try:
        with open(path, encoding="utf-8", errors="backslashreplace") as file:
            return file.read()
    except OSError as err:
        raise Unusable(f"開けない: {path}（{err.strerror}）")


# --- the repository ---


def git(repo, *args):
    done = subprocess.run(["git", "-C", repo, *args], capture_output=True)
    if done.returncode:
        raise GitError(done.stderr.decode("utf-8", "replace").strip())
    return done.stdout


def require_top(repo):
    # git reads an empty -C as the current folder.
    if not os.path.isdir(repo):
        raise Unusable(f"フォルダが無い: {repo}")
    try:
        inner = git(repo, "rev-parse", "--show-prefix").decode().strip()
    except GitError as err:
        raise Unusable(f"git リポジトリとして開けない: {repo}（{err}）")
    if inner:
        raise Unusable(
            f"リポジトリの一番上ではない: {repo}（一番上を渡し、--scope {inner} を付ける）"
        )


def find_commit(repo, rev):
    """The full hash, or None when the repository has no such commit."""
    try:
        out = git(repo, "rev-parse", "--verify", "--quiet", rev + "^{commit}")
    except GitError:
        return None
    return out.decode().strip()


def github_url(repo):
    """https URL of the GitHub remote, origin first; empty when there is none."""
    names = git(repo, "remote").decode().split()
    for name in sorted(names, key=lambda n: n != "origin"):
        try:
            remote = git(repo, "remote", "get-url", name).decode().strip()
        except GitError:
            continue
        if hit := GITHUB.fullmatch(remote):
            return f"https://github.com/{hit[1]}/{hit[2]}"
    return ""


def list_files(repo, commit):
    files = []
    out = git(repo, "ls-tree", "-r", "-l", "-z", commit)
    for row in out.split(b"\0")[:-1]:
        about, raw = row.split(b"\t", 1)
        mode, _, oid, size = about.decode().split()
        path = printable(raw.decode("utf-8", "backslashreplace"))
        # The size of a submodule is "-".
        size = int(size) if size.isdigit() else 0
        files.append(File(path, quote(raw), mode, oid, size))
    return files


def read_blobs(repo, files):
    """Yield each file with its content, all from one git process."""
    command = ["git", "-C", repo, "cat-file", "--batch"]
    with subprocess.Popen(
        command, stdin=subprocess.PIPE, stdout=subprocess.PIPE
    ) as proc:
        for file in files:
            proc.stdin.write(file.oid.encode() + b"\n")
            proc.stdin.flush()
            header = proc.stdout.readline().split()
            found = header[1:2] == [b"blob"]
            data = proc.stdout.read(int(header[2])) if found else b""
            # git adds a newline to each blob, unless it gave up in the middle.
            if not found or not proc.stdout.read(1):
                raise Unusable(f"git から中身を読めない: {file.path}")
            yield file, data


def is_binary(data):
    return b"\0" in data[:8000]


def count_lines(data):
    if is_binary(data):
        return 0
    return data.count(b"\n") + (data[-1:] not in (b"", b"\n"))


# --- inventory ---


def skip_by_name(file):
    """Why the file is not worth opening, or None."""
    *folders, name = file.path.split("/")
    name = name.lower()
    if file.mode == SUBMODULE:
        return "サブモジュール"
    if file.mode == SYMLINK:
        return "シンボリックリンク"
    if VENDORED & set(folders):
        return "外部のコード"
    if name in LOCKS or name.endswith(".lock"):
        return "ロックファイル"
    if name.endswith((".min.js", ".min.css")):
        return "圧縮済みのコード"
    if name.endswith(".map"):
        return "ソースマップ"
    return None


def classify(file, data):
    if is_binary(data):
        return "skip", "バイナリ"
    if file.size > 20 * KB and file.path.lower().endswith(DATA):
        return "skim", "20 KB を超えるデータ"
    if file.size > 200 * KB:
        return "skim", "200 KB を超えるテキスト"
    return "read", ""


def survey(repo, files, scope):
    """(file, class, reason) for every file under scope, sorted by path."""
    top = posixpath.normpath(scope)
    rows, rest = [], []
    for file in files:
        if top == "." or file.path == top or file.path.startswith(top + "/"):
            reason = skip_by_name(file)
            if reason:
                rows.append((file, "skip", reason))
            else:
                rest.append(file)
    rows += [(file, *classify(file, data)) for file, data in read_blobs(repo, rest)]
    if not rows:
        raise Unusable(f"ファイルが 1 つも無い: {repo} の {scope}")
    return sorted(rows, key=lambda row: row[0].path)


def inventory(args):
    require_top(args.repo)
    commit = find_commit(args.repo, args.commit)
    if not commit:
        raise Unusable(f"commit が無い: {args.repo} の {args.commit}")
    rows = survey(args.repo, list_files(args.repo, commit), args.scope)
    count = Counter(kind for _, kind, _ in rows)
    print(f"# commit {commit}")
    print(f"# url {github_url(args.repo)}")
    print("# " + " ".join(f"{kind} {count[kind]}" for kind in ("read", "skim", "skip")))
    for file, kind, reason in rows:
        print(kind, file.size, file.path, reason, sep="\t")
    return 0


# --- check ---


def fetches(tag, name):
    """Does the browser load this attribute's URL by itself? A link only leads there."""
    if name in HREF:
        return tag in HREF_LOADERS
    return name in ("src", "srcset", "poster") or (tag, name) == ("object", "data")


def is_inline(name, value):
    # A data URL holds a comma of its own, but never one before a space.
    urls = re.split(r",\s+", value) if name == "srcset" else [value]
    return all(url.lower().startswith("data:") for url in urls)


class Page(HTMLParser):
    """What the checks need to know about the study page."""

    def __init__(self, html):
        super().__init__()
        self.meta = {}
        self.ids = []  # (id, line)
        self.links = []  # (id it points at, line)
        self.loads = []  # (what the browser would fetch, line)
        self.active = []  # (what could run or lead astray, line)
        self.csp = []
        self.refs = []
        self.ref = None  # the ref open at this point
        self.plain = []  # (href of a link that is not a ref, line)
        self.filled = {}  # section id: does it hold more than its heading?
        self.sections = []  # ids of the sections open at this point
        self.quiet = None  # the QUIET element open at this point
        self.feed(html)
        self.close()

    def error(self, message):
        # Python 3.9 ends here on markup that later versions read as a comment.
        raise Unusable(f"HTML の {self.getpos()[0]} 行目を読めない: {message}")

    def handle_starttag(self, tag, attrs):
        line = self.getpos()[0]
        names = [name for name, _ in attrs]
        # Browsers keep the first of two attributes with one name.
        attrs = {name: value or "" for name, value in reversed(attrs)}
        for name in {name for name in names if names.count(name) > 1}:
            self.active.append((f"<{tag}> の 2 つ目の {name}", line))
        if attrs.get("id"):
            self.ids.append((attrs["id"], line))
        if tag == "meta":
            self.meta[attrs.get("name")] = attrs.get("content", "")
        if tag == "section":
            self.sections.append(attrs.get("id"))
            self.filled.setdefault(attrs.get("id"), False)
        if tag in QUIET:
            self.quiet = tag
        is_ref = "data-ref" in attrs or "ref" in attrs.get("class", "").split()
        if is_ref:
            self.ref = Ref(line, tag, attrs.get("href"), attrs.get("data-ref", ""), [])
            self.refs.append(self.ref)
        elif tag == "a":
            self.plain.append((attrs.get("href", ""), line))
        for name, value in attrs.items():
            value = value.strip()
            if name in HREF and value.startswith("#"):
                self.links.append((value[1:], line))
            elif fetches(tag, name) and (tag == "script" or not is_inline(name, value)):
                self.loads.append((f'<{tag} {name}="{value}">', line))
            elif name == "style" or name in SVG_CSS:
                self.add_css(value, line)
        self.add_active(tag, attrs, line, is_ref)

    def add_active(self, tag, attrs, line, is_ref):
        if tag in ACTIVE and not (self.loads and self.loads[-1][1] == line):
            self.active.append((f"<{tag}>", line))
        if tag == "meta" and "http-equiv" in attrs:
            self.csp.append((attrs["http-equiv"].lower(), attrs.get("content")))
        for name, value in attrs.items():
            if name.startswith("on") or name == "srcdoc":
                self.active.append((f"<{tag} {name}>", line))
            # Browsers drop these characters before they read the scheme.
            url = re.sub(r"[\x00-\x20]", "", value).lower()
            leads = name in HREF and tag in ("a", "area")
            leads = leads and not (is_ref and name == "href")  # check_refs has those
            if leads and not url.startswith(("https://", "#")):
                self.active.append((f'<a {name}="{value}">', line))

    def handle_endtag(self, tag):
        if tag == self.quiet:
            self.quiet = None
        if self.ref and tag == self.ref.tag:
            self.ref = None
        if tag == "section" and self.sections:
            self.sections.pop()

    def handle_data(self, data):
        if self.ref:
            self.ref.shown.append(data)
        if self.quiet == "style":
            self.add_css(data, self.getpos()[0])
        elif not self.quiet and data.strip():
            self.filled.update(dict.fromkeys(self.sections, True))

    def add_css(self, css, line):
        css = CSS_COMMENT.sub(lambda m: "\n" * m[0].count("\n"), css)
        for hit in CSS_LOAD.finditer(css):
            self.loads.append((hit[0], line + css.count("\n", 0, hit.start())))
        for hit in CSS_LINK.finditer(css):
            self.links.append((hit[1], line + css.count("\n", 0, hit.start())))


def check_text(html):
    if not OPENING.match(html):
        yield "HTML の始まりから Content-Security-Policy までが、ひな形と違う"
    for no, line in enumerate(html.split("\n"), 1):
        for hit in re.finditer(r"\{\{[^{}]{0,40}(?:\}\})?", line):
            yield (
                f"{no} 行目: 埋めていない所がある: {hit[0]}"
                "（本文に要るなら &#123;&#123; と書く）"
            )
        for kind, shape in SECRETS.items():
            if shape.search(line):
                yield f"{no} 行目: 鍵の形の文字がある: {kind}"


def check_page(page):
    for name in SECTIONS:
        if name not in page.filled:
            yield f'章が無い: <section id="{name}">'
        elif not page.filled[name]:
            yield f"章の中身が無い: {name}"
    first = {}
    for name, line in page.ids:
        if name in first:
            yield f"{line} 行目: id が重なる: {name}（{first[name]} 行目にもある）"
        first.setdefault(name, line)
    for name, line in page.links:
        if name not in ("", "top") and name not in first and unquote(name) not in first:
            yield f"{line} 行目: リンク先の id が無い: #{name}"
    for name, content in page.csp:
        if (name, content) != ("content-security-policy", CSP):
            yield f"ひな形に無い http-equiv の meta がある: {name}"
    for what, line in page.active:
        yield f"{line} 行目: 動くもの・https と # 以外へのリンクは置けない: {what}"
    for what, line in page.loads:
        yield f"{line} 行目: 外から読み込む: {what}"


def split_ref(text, files):
    """("path", "12-30"); the lines are empty when the whole file is meant."""
    hit = LINE_RANGE.fullmatch(text)
    # A name may itself end in ":12".
    return hit.groups() if hit and text not in files else (text, "")


def check_refs(repo, base, files, refs):
    """base is the URL that every path follows; empty without a GitHub remote."""
    # GitHub answers 404 for the path of a submodule.
    files = {file.path: file for file in files if file.mode != SUBMODULE}
    spots = [(ref, *split_ref(ref.text, files)) for ref in refs]
    cited = {path for _, path, lines in spots if lines and path in files}
    lengths = {
        file.path: count_lines(data)
        for file, data in read_blobs(repo, [files[path] for path in cited])
    }
    for ref, path, lines in spots:
        at = f"{ref.line} 行目"
        if not ref.text:
            yield f"{at}: 根拠に data-ref が無い"
            continue
        if path not in files:
            yield f"{at}: 根拠のファイルが commit に無い: {ref.text}"
            continue
        want = base + files[path].link
        if lines:
            want += "#L" + lines.replace("-", "-L")
            first, _, last = lines.partition("-")
            first, last = int(first), int(last or first)
            if last < first:
                yield f"{at}: 根拠の行の順が逆: {ref.text}"
            elif first < 1 or last > lengths[path]:
                yield (
                    f"{at}: 根拠の行がファイルの外: {ref.text}"
                    f"（{lengths[path]} 行のファイル）"
                )
        if base and (ref.tag, ref.href) != ("a", want):
            yield f"{at}: 根拠のリンクが違う: {ref.text}（正しくは <a> で {want}）"
        elif not base and ref.tag != "span":
            yield f"{at}: GitHub の remote が無いので、根拠は <span> にする: {ref.text}"
        shown = "".join(ref.shown).strip()
        if shown != ref.text.strip():
            yield f"{at}: 根拠の見える文字が data-ref と違う: {shown}（{ref.text}）"


def check_coverage(text, rows):
    kinds = {file.path: kind for file, kind, _ in rows}
    seen = set()
    for no, row in enumerate(text.split("\n"), 1):
        if not row.strip() or row.startswith("#"):
            continue
        status, path, note = (row.split("\t", 2) + ["", ""])[:3]
        at = f"coverage {no} 行目"
        shallow = status == "unread" or (status == "skim" and kinds.get(path) == "read")
        if status not in ("read", "skim", "unread"):
            yield f"{at}: 知らない状態: {status}"
        elif path not in kinds:
            yield f"{at}: 棚卸しに無いパス: {path}"
        elif path in seen:
            yield f"{at}: 2 回目のパス: {path}"
        elif shallow and not note.strip():
            yield f"{at}: 理由が無い: {status} {path}"
        seen.add(path)
    for path in kinds:
        if path not in seen:
            yield f"coverage に無い: {path}"


def report_line(message):
    """One printable line that never repeats a key found in the page."""
    for kind, shape in SECRETS.items():
        message = shape.sub(f"[{kind}]", message)
    return f"NG {printable(message)}"


def check(args):
    html, coverage = read_text(args.html), read_text(args.coverage)
    require_top(args.repo)
    page = Page(html)
    found = [*check_text(html), *check_page(page)]
    if not page.refs:
        found.append("根拠が 1 件も無い")
    url = github_url(args.repo)
    if page.meta.get("repo-url") != url:
        found.append(
            f"repo-url が違う: {page.meta.get('repo-url', 'meta が無い')}"
            f"（正しくは {url or '空'}）"
        )
    commit = page.meta.get("repo-commit", "")
    full = re.fullmatch(r"[0-9a-f]{40}", commit)
    if full and find_commit(args.repo, commit) == commit:
        files = list_files(args.repo, commit)
        base = f"{url}/blob/{commit}/" if url else ""
        found += check_refs(args.repo, base, files, page.refs)
        for href, line in page.plain:
            if url and href.startswith(f"{url}/blob/"):
                found.append(f'{line} 行目: 根拠のリンクに class="ref" が無い: {href}')
        found += check_coverage(coverage, survey(args.repo, files, args.scope))
    else:
        found.append(
            f"repo-commit がこのリポジトリの commit（40 桁）ではない: {commit or '空か、無い'}"
            "（根拠と coverage は調べていない）"
        )
    for message in found:
        print(report_line(message))
    print(f"NG {len(found)} 件")
    return 3 if found else 0


def main():
    parser = argparse.ArgumentParser(
        description="リポジトリの棚卸しと、解説の HTML の検査"
    )
    commands = parser.add_subparsers(required=True, dest="command")

    command = commands.add_parser(
        "inventory", help="全ファイルを read / skim / skip に分けて出す"
    )
    command.set_defaults(run=inventory)
    command.add_argument("repo", help="リポジトリの一番上のフォルダ")
    command.add_argument("--scope", default=".", help="この下だけを対象にする")
    command.add_argument("--commit", default="HEAD", help="読む commit")

    command = commands.add_parser("check", help="解説の HTML と読んだ記録を検査する")
    command.set_defaults(run=check)
    command.add_argument("html", help="解説の HTML")
    command.add_argument("repo", help="リポジトリの一番上のフォルダ")
    command.add_argument(
        "--coverage", required=True, help="読んだファイルの記録（TSV）"
    )
    command.add_argument("--scope", default=".", help="棚卸しに付けたのと同じ範囲")

    args = parser.parse_args()
    signal.signal(signal.SIGPIPE, signal.SIG_DFL)  # "| head" ends the program quietly
    try:
        return args.run(args)
    except Unusable as err:
        print(f"repo_study: {err}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
