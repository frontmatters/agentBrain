#!/usr/bin/env python3
"""Publish a factory's releases to GitHub as a compact, sanitized history.

The private host (Gitea) keeps every commit. The public repository gets one
commit per release tag, built from `git archive <tag>` of the source lane, with
the paths in `publish.exclude` removed, authored by `publish.identity` at the
tag's date, and placed on top of the public branch so it stays fast-forward.
Nothing leaves this machine unless every gate passes:

  terms     no `publish.terms` word in any file or commit message, except a
            `publish.allow` entry for that exact path and term (with a reason)
  leakscan  the optional `publish.leakscan` scanner (owner and client markers)
            reports nothing on the staged repository; exit 77 is a refusal
  identity  every staged commit carries the public identity only

Usage (from the factory root, or --factory DIR):
  factory-publish-github.py                      dry run of the newest tag
  factory-publish-github.py --since v0.1.0       dry run, one commit per tag from v0.1.0
  factory-publish-github.py --version v0.9.0 --push
  factory-publish-github.py --ref sitescope-next     dry run of an untagged commit
The dry run is the default and keeps the staged repository for inspection.
--ref checks work that has no version yet (dry run only): a release tag comes
from a milestone the owner names, never from wanting to see this gate pass.
--push needs the public repository to exist (it is never created here) and
pushes the branch and its tags without force.

factory.json:
  "publish": {
    "source": "dev",
    "github": {"url": "https://github.com/<owner>/<repo>.git", "branch": "main"},
    "identity": {"name": "<account>", "email": "<id>+<account>@users.noreply.github.com"},
    "exclude": ["docs/internal/", "NOTES.md"],
    "terms": ["<word that must not go public>"],
    "allow": [{"path": "src/x.ts", "term": "<word>", "why": "<reason>"}],
    "leakscan": "<path to a scanner taking: dir|git <target>>"
  }
"""
import argparse, json, os, re, shutil, subprocess, sys, tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
TAG = re.compile(r"^v(\d+)\.(\d+)\.(\d+)$")


def die(msg, code=1):
    print(f"ERROR: {msg}", file=sys.stderr)
    sys.exit(code)


def git(*args, cwd=None, env=None, check=True, text=True, input=None):
    r = subprocess.run(["git", *args], cwd=cwd, env=env, capture_output=True, text=text, input=input)
    if check and r.returncode != 0:
        die(f"git {' '.join(args[:2])}: {(r.stderr if text else r.stderr.decode()).strip()}")
    return r.stdout


# The macOS keychain answers github.com with whichever account pushed last; gh
# supplies the token of the account checked below (same fix as agentBrain).
GH = ["-c", "credential.helper=", "-c", "credential.helper=!gh auth git-credential"]


def config(factory):
    raw = json.load(open(factory / "factory.json"))
    pub = raw.get("publish") or die("factory.json has no publish block")
    for key in ("github", "identity"):
        pub.get(key) or die(f"publish.{key} is missing")
    profile = json.loads(subprocess.run([sys.executable, str(HERE / "factory-profile.py"), str(factory)],
                                        capture_output=True, text=True, check=True).stdout)
    lane = profile["lanes"].get(pub.get("source", "dev")) or die("publish.source names no lane")
    return pub, lane


def release_tags(repo):
    tags = [t for t in git("tag", cwd=repo).split() if TAG.match(t)]
    return sorted(tags, key=lambda t: tuple(int(x) for x in TAG.match(t).groups()))


def changelog_section(tree, version):
    """The CHANGELOG body for one version, or '' when there is none."""
    f = tree / "CHANGELOG.md"
    if not f.exists():
        return ""
    out, inside = [], False
    for line in f.read_text(errors="replace").splitlines():
        if line.startswith("## "):
            if inside:
                break
            inside = re.search(rf"(?<![\d.]){re.escape(version)}(?![\d.])", line) is not None
            continue
        if inside:
            out.append(line)
    return "\n".join(out).strip()


def term_hits(tree, message, terms, allow):
    # A term matches where a word starts, so "codex" finds Codex and codex-cli but not decodeXml.
    pats = [(t, re.compile(rf"(?<![A-Za-z0-9]){re.escape(t)}", re.I)) for t in terms]
    ok = {(a["path"], a["term"].lower()) for a in allow}
    hits = []
    for f in sorted(p for p in tree.rglob("*") if p.is_file() and ".git" not in p.relative_to(tree).parts):
        rel = f.relative_to(tree).as_posix()
        text = f.read_text(errors="replace")
        for t, p in pats:
            if (rel, t.lower()) in ok:
                continue
            lines = [n for n, l in enumerate(text.splitlines(), 1) if p.search(l)]
            if lines or p.search(rel):
                hits.append(f"{rel}:{','.join(map(str, lines[:5])) or 'path'} [{t}]")
    for t, p in pats:
        if p.search(message):
            hits.append(f"commit message [{t}]")
    return hits


def remove(tree, patterns):
    gone = []
    for pat in patterns:
        for p in sorted(tree.glob(pat.rstrip("/")), reverse=True):
            shutil.rmtree(p) if p.is_dir() else p.unlink()
            gone.append(p.relative_to(tree).as_posix())
    return gone


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--factory", default=os.getcwd())
    ap.add_argument("--version", help="newest tag to publish (default: the newest release tag)")
    ap.add_argument("--since", help="first tag to publish (default: --version only)")
    ap.add_argument("--ref", help="dry run of one untagged commit or branch in the source repository")
    ap.add_argument("--push", action="store_true", help="push after all gates pass (default: dry run)")
    a = ap.parse_args()

    factory = Path(a.factory).expanduser().resolve()
    pub, repo = config(factory)
    url, branch = pub["github"]["url"], pub["github"].get("branch", "main")
    name, email = pub["identity"]["name"], pub["identity"]["email"]
    "noreply" in email or die("publish.identity.email must be a noreply address")

    if a.ref:
        (a.push or a.version or a.since) and die("--ref is a dry run of one commit; it takes no --push, --version or --since")
        git("rev-parse", "--verify", "-q", a.ref + "^{commit}", cwd=repo)
        todo = [a.ref]
    else:
        tags = release_tags(repo) or die(f"no vX.Y.Z tags in {repo}")
        target = a.version or tags[-1]
        target in tags or die(f"{target} is not a release tag")
        first = a.since or target
        first in tags or die(f"{first} is not a release tag")
        todo = tags[tags.index(first):tags.index(target) + 1] or die("--since is newer than --version")

    stage = Path(tempfile.mkdtemp(prefix="publish-github-"))
    git("init", "-q", "-b", branch, cwd=stage)
    git("remote", "add", "origin", url, cwd=stage)
    published = []
    if git(*GH, "ls-remote", "--heads", "origin", branch, cwd=stage, check=False).strip():
        git(*GH, "fetch", "-q", "--tags", "origin", branch, cwd=stage)
        git("reset", "-q", "--hard", "FETCH_HEAD", cwd=stage)
        published = [t for t in git("tag", cwd=stage).split() if TAG.match(t)]
        print(f"public {branch}: {git('rev-parse', '--short', 'HEAD', cwd=stage).strip()}, {len(published)} release tag(s)")
    else:
        print(f"public {branch}: absent or empty; the first commit has no parent")
    todo = [t for t in todo if t not in published]
    todo or die(f"{todo and todo[-1] or 'that'} and everything before it is already public", 0)

    problems = []
    for tag in todo:
        for p in stage.iterdir():
            if p.name != ".git":
                shutil.rmtree(p) if p.is_dir() else p.unlink()
        archive = git("archive", tag, cwd=repo, text=False)
        subprocess.run(["tar", "-x", "-C", str(stage)], input=archive, check=True)
        gone = remove(stage, pub.get("exclude", []))
        body = changelog_section(stage, "Unreleased" if a.ref else tag[1:])
        message = (f"preview: {tag} (untagged, never pushed)" if a.ref else f"release: {tag}") + (f"\n\n{body}" if body else "")
        hits = term_hits(stage, message, pub.get("terms", []), pub.get("allow", []))
        problems += [f"{tag} {h}" for h in hits]
        date = git("log", "-1", "--format=%aI", tag, cwd=repo).strip()
        env = {**os.environ, "GIT_AUTHOR_NAME": name, "GIT_AUTHOR_EMAIL": email, "GIT_AUTHOR_DATE": date,
               "GIT_COMMITTER_NAME": name, "GIT_COMMITTER_EMAIL": email, "GIT_COMMITTER_DATE": date}
        git("add", "-A", cwd=stage)
        git("commit", "-q", "--allow-empty", "--no-verify", "-F", "-", cwd=stage, env=env, input=message)
        if not a.ref:
            git("tag", tag, cwd=stage)
        files = len(git("ls-files", cwd=stage).splitlines())
        print(f"{tag}  {date[:10]}  {files} files  excluded: {len(gone)}  term hits: {len(hits)}")

    authors = {l for l in git("log", "--format=%an <%ae>%n%cn <%ce>", cwd=stage).splitlines() if l}
    others = authors - {f"{name} <{email}>"}
    if others:
        problems.append(f"identity: {len(others)} other author/committer identit(ies) in the public line")

    scanner = pub.get("leakscan")
    if scanner:
        scanner = os.path.expanduser(scanner)
        if not os.path.isfile(scanner):
            die(f"publish.leakscan is not a file: {scanner}")
        # An argv list without a shell, and the path is the owner's own factory.json: the taint
        # Semgrep sees is $HOME through expanduser(), which names nothing to inject.
        # nosemgrep: python.lang.security.audit.dangerous-subprocess-use-tainted-env-args.dangerous-subprocess-use-tainted-env-args
        r = subprocess.run([sys.executable, scanner, "git", str(stage)], capture_output=True, text=True)
        print(f"leakscan: exit {r.returncode}")
        if r.returncode == 77:
            problems.append("leakscan measured nothing (exit 77), which is not a pass")
        elif r.returncode != 0:
            problems += ["leakscan " + l for l in r.stdout.splitlines() if l.strip()][:30]

    print(f"\nstaged repository: {stage}")
    if problems:
        print(f"\n{len(problems)} problem(s); nothing is pushed:")
        print("\n".join(f"  {p}" for p in problems))
        sys.exit(1)
    if not a.push:
        print("dry run: all gates pass; nothing pushed (add --push to publish)")
        return

    owner_repo = re.sub(r"^https://github\.com/|\.git$", "", url)
    subprocess.run(["gh", "auth", "switch", "--user", name], capture_output=True)
    login = subprocess.run(["gh", "api", "user", "-q", ".login"], capture_output=True, text=True).stdout.strip()
    login == name or die(f"active GitHub account is '{login or 'none'}', need '{name}'")
    subprocess.run(["gh", "repo", "view", owner_repo], capture_output=True).returncode == 0 or \
        die(f"{owner_repo} does not exist on GitHub; create it (and choose its visibility) first")
    git(*GH, "push", "--atomic", "origin", f"refs/heads/{branch}", *(f"refs/tags/{t}" for t in todo), cwd=stage)
    print(f"pushed {len(todo)} release commit(s) to {owner_repo} {branch}")
    shutil.rmtree(stage)


if __name__ == "__main__":
    main()
