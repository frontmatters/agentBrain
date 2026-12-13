# SPDX-License-Identifier: Apache-2.0
"""rename-note: move a vault note, re-derive its id, rewrite every wiki-link to it.

A rename either completes and proves itself, or leaves the vault as it was:

  measure   count the links that resolve to the old name, all links, the dead ones
  move      git mv (or mv), new id from scripts/uuid5-gen.sh
  rewrite   every link form, in every note of the vault and its sealed spaces
  prove     links to the new name == links to the old name before; the same
            total; no link still resolving to the old name; no new dead link;
            the id matches the new path
  restore   any failure above (Ctrl-C included) puts every byte, the file and
            its git index entry back

Links resolve the way check-vault-content.sh resolves them (by basename, per
line, code excluded), and names compare normalised: case, any Unicode dash, NFC,
a .md suffix and a table escape do not make two names different. That is where
two people (or a person and an agent) mean the same note and the checker disagrees.
"""
import argparse
import os
import re
import signal
import subprocess
import sys
import unicodedata
from pathlib import Path

# Same pruning as check-vault-content.sh, plus places whose content is not ours to edit.
PRUNE = {".git", ".venv", "venv", "env", "site-packages", "node_modules", "__pycache__",
         ".build", "vendor", "R&D"}
SKIP_EDIT = {".trash", "quarantine"}
# Not offered for normalising: imported, generated, archived or evidence files, and
# code that ships its own file names (addons, skills).
SKIP_NORMALIZE = SKIP_EDIT | {"memories", "sessions", "events", "youtube-digest", "logs",
                              "graphify-out", "imports", "exports", "archive", "legacy",
                              "extracted", "reviews", "backups", "bewijs", "addons", "skills"}
# Names that are a convention, not an accident: README/SKILL/CHANGELOG, _meta files,
# and ISO timestamps, whose T and Z are part of the format.
CONVENTION_RE = re.compile(r"^(?:[A-Z0-9_.-]*[A-Z][A-Z0-9_.-]*|_.*|.*\d{4}-\d{2}-\d{2}T\d{2}.*)$")
# One line at most, like the checker: an unclosed [[ must not swallow the next real link.
LINK_RE = re.compile(r"(!?)\[\[([^\]\n]+)\]\]")
CODE_RE = re.compile(r"(```.*?```|`[^`]*`)", re.S)
FM_ID_RE = re.compile(r"^id:[ \t]*\S*[ \t]*$", re.M)
DASHES = dict.fromkeys(map(ord, "\u2010\u2011\u2012\u2013\u2014\u2015\u2212\ufe58\ufe63\uff0d"), "-")
EXTS = (".md", ".markdown")


class Refused(Exception):
    pass


def norm(name: str) -> str:
    """The identity of a note name: what makes two spellings the same note."""
    return unicodedata.normalize("NFC", name).translate(DASHES).strip().casefold()


def slug(name: str) -> str:
    """A normalised file name: lowercase kebab-case ASCII. A dot stays (x.wargame, v1.2)."""
    s = unicodedata.normalize("NFKD", norm(name))
    s = s.encode("ascii", "ignore").decode()
    s = re.sub(r"[^a-z0-9.]+", "-", s).strip("-.")
    return re.sub(r"-{2,}", "-", s)


# Text in and out without newline translation: a CRLF note stays CRLF.
def read(p: Path) -> str:
    with open(p, encoding="utf-8", errors="surrogateescape", newline="") as f:
        return f.read()


def write(p: Path, text: str):
    with open(p, "w", encoding="utf-8", errors="surrogateescape", newline="") as f:
        f.write(text)


def walk(root: Path, skip=()):
    root_real = os.path.realpath(root)
    for dirpath, dirnames, filenames in os.walk(root, followlinks=True):
        kept = []
        for d in dirnames:
            full = os.path.join(dirpath, d)
            if d in PRUNE or d in skip:
                continue
            if os.path.islink(full):
                tgt = os.path.realpath(full)
                if tgt == root_real or tgt.startswith(root_real + os.sep):
                    continue
            kept.append(d)
        dirnames[:] = kept
        for fn in filenames:
            if fn.endswith(".md"):
                yield Path(dirpath) / fn


def parse(inner: str):
    """[[target#anchor|label]] -> (path, ext, anchor, rest). rest keeps its separator."""
    m = re.match(r"^([^|]*?)(\\?\|.*)?$", inner, re.S)
    target, rest = m.group(1), m.group(2) or ""
    path, _, anchor = target.partition("#")
    anchor = "#" + anchor if _ else ""
    ext = ""
    for e in EXTS:
        if path.endswith(e):
            path, ext = path[: -len(e)], e
            break
    return path, ext, anchor, rest


def stem_of(path: str) -> str:
    return path.rstrip("\\").rsplit("/", 1)[-1].strip()


def outside_code(text: str, fn):
    parts = CODE_RE.split(text)
    return "".join(p if i % 2 else fn(p) for i, p in enumerate(parts))


def links_in(text: str):
    found = []
    outside_code(text, lambda seg: found.extend(m.group(2) for m in LINK_RE.finditer(seg)) or seg)
    return found


def frontmatter_end(text: str) -> int:
    """Offset of the closing --- of the frontmatter, or -1 when there is none."""
    if not text.startswith("---"):
        return -1
    return text.find("\n---", 3)


def set_id(text: str, nid: str):
    """Replace the id inside the frontmatter only. Returns (text, had_id)."""
    end = frontmatter_end(text)
    if end == -1:
        return text, False
    fm, rest = text[:end], text[end:]
    if not FM_ID_RE.search(fm):
        return text, False
    return FM_ID_RE.sub(f"id: {nid}", fm, count=1) + rest, True


def frontmatter_id(text: str):
    end = frontmatter_end(text)
    m = FM_ID_RE.search(text[:end]) if end != -1 else None
    return m.group(0).split(":", 1)[1].strip() if m else None


class Vault:
    def __init__(self, root: Path, vault: Path):
        self.root, self.vault = root, vault
        self.notes = list(walk(vault))
        public = list(walk(root, skip=("vault", "local")))
        # Every name a link can resolve to, the way check-vault-content.sh builds its index.
        self.names = {}
        for p in self.notes + public:
            self.names.setdefault(norm(p.stem), set()).add(p)
            if p.stem == "index":
                self.names.setdefault(norm(p.parent.name), set()).add(p)

    def rel(self, p: Path) -> str:
        return p.relative_to(self.vault).as_posix()

    def editable(self):
        for p in self.notes:
            parts = set(self.rel(p).split("/")[:-1])
            if not parts & SKIP_EDIT:
                yield p

    def measure(self, old_stem: str, new_stem: str, moved: Path):
        """Counts for the proof. The moved note is keyed as <moved> before and after,
        so a dead link it already carried is not a new one at its new path."""
        exact = {p.stem for ps in self.names.values() for p in ps} | \
                {p.parent.name for ps in self.names.values() for p in ps if p.stem == "index"}
        to_old = to_new = total = 0
        dead = set()
        for p in self.editable():
            key = "<moved>" if p == moved else self.rel(p)
            for inner in links_in(read(p)):
                path, _ext, _a, _r = parse(inner)
                s = stem_of(path)
                if not s or s[:1] in "'\"":
                    continue
                total += 1
                if norm(s) == norm(old_stem):
                    to_old += 1
                if s == new_stem:
                    to_new += 1
                if s not in exact:
                    dead.add((key, s))
        return {"to_old": to_old, "to_new": to_new, "total": total, "dead": dead}


def resolve_note(v: Vault, arg: str) -> Path:
    a = re.sub(r"^vault/", "", arg.strip())
    p = Path(a)
    if not p.is_absolute():
        p = v.vault / a
    if p.suffix != ".md":
        p = p.with_name(p.name + ".md")
    return p


def canonical_dir(vault: Path, head: str) -> Path:
    """The folder a vault-relative head names, in the case it has on disk. On a
    case-insensitive disk Learnings/ is learnings/, and the id and links must say
    learnings/ like the checker, which walks the real names."""
    d = vault
    for seg in head.split("/"):
        if not seg:
            continue
        if d.is_dir():
            match = [e for e in os.listdir(d) if e.casefold() == seg.casefold() and (d / e).is_dir()]
            seg = match[0] if len(match) == 1 else seg
        d = d / seg
    return d


def git(cwd: Path, *args, check=True):
    return subprocess.run(["git", "-C", str(cwd), *args], check=check, capture_output=True, text=True)


def toplevel(p: Path):
    d = p if p.is_dir() else p.parent
    while not d.exists():
        d = d.parent
    r = git(d, "rev-parse", "--show-toplevel", check=False)
    return Path(r.stdout.strip()).resolve() if r.returncode == 0 else None


def index_entry(top, p: Path):
    """The staged entry for p ('mode sha'), or None when git does not track it."""
    if not top:
        return None
    out = git(top, "ls-files", "-s", "--", str(p), check=False).stdout.split()
    return f"{out[0]},{out[1]}" if len(out) >= 2 else None


def in_head(top, p: Path) -> bool:
    rel = os.path.relpath(p, top)
    return git(top, "cat-file", "-e", f"HEAD:{rel}", check=False).returncode == 0


def dirty(top, p: Path) -> str:
    return git(top, "status", "--porcelain", "--", str(p), check=False).stdout.strip() if top else ""


def new_id(root: Path, v: Vault, p: Path) -> str:
    rel = "vault/" + v.rel(p)[: -len(".md")]
    return subprocess.run(["bash", str(root / "scripts" / "uuid5-gen.sh"), rel],
                          check=True, capture_output=True, text=True).stdout.strip()


def rewrite(text: str, old_stem: str, new_stem: str, new_rel_noext: str) -> str:
    def one(m):
        bang, inner = m.group(1), m.group(2)
        path, ext, anchor, rest = parse(inner)
        s = stem_of(path)
        if not s or norm(s) != norm(old_stem):
            return m.group(0)
        target = new_rel_noext if "/" in path.strip() else new_stem
        return f"{bang}[[{target}{ext}{anchor}{rest}]]"
    return outside_code(text, lambda seg: LINK_RE.sub(one, seg))


def target_path(v: Vault, old: Path, new_arg: str, keep: bool) -> Path:
    want = new_arg.strip()
    if Path(want).is_absolute():
        raise Refused(f"'{new_arg}' is an absolute path; give it relative to the vault")
    want = re.sub(r"^vault/", "", want)
    for e in EXTS:
        if want.endswith(e):
            want = want[: -len(e)]
    if any(seg in ("..", ".") for seg in want.split("/")):
        raise Refused(f"'{new_arg}' contains . or ..; give the plain vault-relative path")
    head, _, name = want.rpartition("/")
    name = name if keep else slug(name)
    if not name:
        raise Refused(f"'{new_arg}' leaves no usable name")
    new = (canonical_dir(v.vault, head) / f"{name}.md") if head else old.with_name(f"{name}.md")
    real_vault = os.path.realpath(v.vault)
    if not os.path.realpath(new.parent).startswith(real_vault + os.sep) and \
            os.path.realpath(new.parent) != real_vault:
        raise Refused(f"'{new_arg}' is outside the vault")
    return new


def rename(root: Path, vault: Path, old_arg: str, new_arg: str, dry: bool, commit: bool, keep: bool,
           also=()) -> int:
    v = Vault(root, vault)
    old = resolve_note(v, old_arg)
    if not old.is_file() or vault not in old.resolve().parents:
        raise Refused(f"no note at {old_arg} in the vault")
    if old.stem == "index":
        raise Refused("an index.md is named by its folder; move the folder instead")
    new = target_path(v, old, new_arg, keep)
    name = new.stem
    # samefile, not path equality: on a case-insensitive disk (macOS) Old.md and
    # old.md are one file, and a case-only rename is the commonest normalisation.
    if new.exists() and not os.path.samefile(new, old):
        raise Refused(f"{v.rel(new)} already exists")
    same_note = norm(name) == norm(old.stem)
    others = v.names.get(norm(name), set()) - {old}
    if others and not same_note:
        raise Refused(f"the name '{name}' is already taken by {', '.join(sorted(str(o) for o in others))}; "
                      "a link to it would become ambiguous")
    twins = v.names.get(norm(old.stem), set()) - {old}
    if twins:
        raise Refused(f"'{old.stem}' is also the name of {', '.join(sorted(str(t) for t in twins))}; "
                      "a link to it cannot say which note it means, so it is not rewritten automatically")
    top_old, top_new = toplevel(old), toplevel(new)
    if top_old != top_new:
        raise Refused("old and new location are in different repositories (a sealed space is its own); "
                      "moving a note across that boundary is not a rename")

    before = v.measure(old.stem, name, old)
    new_rel_noext = v.rel(new)[: -len(".md")]
    changes = {}  # written in this (sorted) order, so a failure part-way is reproducible
    for p in sorted(v.editable()):
        if p == old:
            continue  # the moved note itself is rewritten as it is written to its new place
        t = read(p)
        n = rewrite(t, old.stem, name, new_rel_noext)
        if n != t:
            changes[p] = (t, n)
    if commit:
        # --commit commits whole files: one with edits of its own would carry them
        # under the rename's message. The moved note may be untracked (it is added).
        busy = [f"{v.rel(p)} ({dirty(toplevel(p), p)[:2].strip()})" for p in changes if dirty(toplevel(p), p)]
        if index_entry(top_old, old) and dirty(top_old, old):
            busy.append(f"{v.rel(old)} ({dirty(top_old, old)[:2].strip()})")
        if busy:
            raise Refused("--commit would also commit edits that are not the rename's: " + ", ".join(busy)
                          + "; commit or set them aside first, or rename without --commit")
    say = lambda s: print(s, file=sys.stderr)
    say(f"rename-note: {v.rel(old)} -> {v.rel(new)}")
    say(f"  links: {before['to_old']} in {len(changes)} file(s)")
    for p in sorted(changes):
        say(f"    {v.rel(p)}")
    refs = plain_refs(v, old, also)
    if refs:
        say("  mentions of the old path outside wiki-links (not rewritten, check them):")
        for r in refs:
            say(f"    {r}")
    if dry:
        say("  (dry run: nothing changed)")
        return 0

    created = []
    written = []
    old_bytes = old.read_bytes()
    entry = index_entry(top_old, old)  # restored as it was, staged edits included
    moved = False
    old_sigterm = signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    try:
        d = new.parent
        while not d.exists():
            created.append(d)
            d = d.parent
        new.parent.mkdir(parents=True, exist_ok=True)
        if entry:
            git(top_old, "mv", "--", str(old), str(new))
        else:
            os.rename(old, new)
        moved = True
        nid = new_id(root, v, new)
        text, had_id = set_id(rewrite(read(new), old.stem, name, new_rel_noext), nid)
        write(new, text)
        for p, (_t, n) in changes.items():
            written.append(p)  # before the write: a write that fails half-way is restored too
            write(p, n)
        after = Vault(root, vault).measure(old.stem if not same_note else "\0", name, new)
        problems = []
        # A case-only rename counts the same links as both old and new before.
        expected = before["to_old"] if same_note else before["to_old"] + before["to_new"]
        if after["to_new"] != expected:
            problems.append(f"links to the new name: {after['to_new']}, expected {expected}")
        if not same_note and after["to_old"]:
            problems.append(f"{after['to_old']} link(s) still resolve to the old name")
        if after["total"] != before["total"]:
            problems.append(f"total links changed: {before['total']} -> {after['total']}")
        new_dead = after["dead"] - before["dead"]
        if new_dead:
            problems.append("new dead links: " + ", ".join(f"{f} [[{s}]]" for f, s in sorted(new_dead)))
        if had_id and frontmatter_id(read(new)) != nid:
            problems.append("the id was not re-derived")
        if problems:
            raise Refused("the rename did not prove itself: " + "; ".join(problems))
    except BaseException:
        restore(top_old, old, new, old_bytes, entry, moved, written, changes, created, say)
        raise
    finally:
        signal.signal(signal.SIGTERM, old_sigterm)
    say(f"  moved, id re-derived, {before['to_old']} link(s) rewritten; links proved")
    if commit:
        return commit_all(v, old, new, written)
    return 0


def restore(top, old, new, old_bytes, entry, moved, written, changes, created, say):
    """Undo every step that ran. Each step on its own: one that fails does not
    stop the others, and what could not be restored is named."""
    failed = []

    def step(what, fn):
        try:
            fn()
        except Exception as e:  # noqa: BLE001 - every step must get its chance
            failed.append(f"{what}: {e}")

    for p in written:
        step(f"restore {p}", lambda p=p: p.write_bytes(changes[p][0].encode("utf-8", "surrogateescape")))
    if moved:
        step("move the note back", lambda: os.rename(new, old))
        step("write the note's bytes", lambda: old.write_bytes(old_bytes))
        if entry:
            step("index: drop the new path", lambda: git(top, "rm", "-q", "--cached", "--ignore-unmatch", "--", str(new)))
            step("index: put the old entry back",
                 lambda: git(top, "update-index", "--add", "--cacheinfo", f"{entry},{os.path.relpath(old, top)}"))
    for d in created:
        step(f"remove {d}", d.rmdir)
    if failed:
        say("  restore INCOMPLETE, fix by hand: " + "; ".join(failed))
    else:
        say("  restored: the vault is as it was")


def plain_refs(v: Vault, old: Path, also=()):
    rel = v.rel(old)
    needles = {rel, rel[: -len(".md")] + ".md"}
    out = []
    for f in also:  # agent instruction files and memory indexes, outside the vault
        try:
            lines = Path(f).read_text(encoding="utf-8", errors="replace").splitlines()
        except OSError:
            continue
        out += [f"{f}:{i}" for i, line in enumerate(lines, 1) if rel[: -len(".md")] in line]
    for p in v.editable():
        t = read(p)
        if rel[: -len(".md")] not in t:
            continue
        for i, line in enumerate(t.splitlines(), 1):
            bare = LINK_RE.sub("", line)
            if any(n in bare for n in needles) or ("vault/" + rel[: -len(".md")]) in bare:
                out.append(f"{v.rel(p)}:{i}")
    return out


def commit_all(v: Vault, old: Path, new: Path, written) -> int:
    """One commit per repository, the note's own first. A refused commit (a hook)
    leaves the rename in place, proved; it says what is still uncommitted."""
    home = toplevel(new)
    by_repo = {home: [new]}
    for p in written:
        by_repo.setdefault(toplevel(p), []).append(p)
    msg = f"Rename note {v.rel(old)} -> {v.rel(new)}"
    for top, files in by_repo.items():
        if top is None:
            continue
        paths = [str(p) for p in files]
        try:
            git(top, "add", "--", *paths)
            if top == home and in_head(top, old):
                paths.append(str(old))  # the deletion half of the rename
            git(top, "-c", "commit.gpgsign=false", "commit", "-q", "-m",
                msg if top == home else f"Follow note rename to {v.rel(new)[: -len('.md')]}", "--", *paths)
        except subprocess.CalledProcessError as e:
            print(f"  renamed and proved, but NOT committed in {top.name}: {(e.stderr or e.stdout).strip()}",
                  file=sys.stderr)
            return 1
        print(f"  committed in {top.name}", file=sys.stderr)
    return 0


def normalize(root: Path, vault: Path, scope: str, apply: bool, commit: bool, also=()) -> int:
    v = Vault(root, vault)
    base = (vault / re.sub(r"^vault/", "", scope)).resolve() if scope else vault
    todo = []
    for p in v.notes:
        if base != vault and base not in p.resolve().parents:
            continue
        if set(v.rel(p).split("/")[:-1]) & SKIP_NORMALIZE or p.stem == "index":
            continue
        if CONVENTION_RE.match(p.stem):
            continue
        s = slug(p.stem)
        if s and s != p.stem:
            todo.append((p, s))
    for p, s in sorted(todo):
        print(f"{v.rel(p)} -> {v.rel(p.with_name(s + '.md'))}")
    if not apply:
        return 0
    failed = 0
    for p, s in sorted(todo):
        try:
            if rename(root, vault, v.rel(p), v.rel(p.with_name(s + ".md")), False, commit, False, also):
                failed += 1
        except (Refused, OSError, subprocess.CalledProcessError) as e:
            failed += 1
            print(f"  skipped {v.rel(p)}: {e}", file=sys.stderr)
    return 1 if failed else 0


def main():
    ap = argparse.ArgumentParser(prog="rename-note", add_help=False)
    ap.add_argument("--root", required=True)
    ap.add_argument("--vault", required=True)
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--commit", action="store_true")
    ap.add_argument("--keep-name", action="store_true")
    ap.add_argument("--normalize", action="store_true")
    ap.add_argument("--apply", action="store_true")
    ap.add_argument("--also", action="append", default=[])
    ap.add_argument("args", nargs="*")
    a = ap.parse_args()
    root, vault = Path(a.root), Path(a.vault)
    try:
        if a.normalize:
            return normalize(root, vault, a.args[0] if a.args else "", a.apply, a.commit, a.also)
        if len(a.args) != 2:
            print("rename-note: need <old> <new> (try --help)", file=sys.stderr)
            return 2
        return rename(root, vault, a.args[0], a.args[1], a.dry_run, a.commit, a.keep_name, a.also)
    except Refused as e:
        print(f"rename-note: refused: {e}", file=sys.stderr)
        return 1
    except (OSError, subprocess.CalledProcessError) as e:
        print(f"rename-note: failed: {e}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
