#!/usr/bin/env bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd -P)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
factory="$tmp/example.factory"; repo="$factory/example-dev"; mkdir -p "$repo/docs/internal"
git -C "$repo" init -q -b main
git -C "$repo" config user.name dev; git -C "$repo" config user.email dev@private.invalid
printf '# Changelog\n\n## 0.2.0\n\n- second\n\n## 0.1.0\n\n- first\n' > "$repo/CHANGELOG.md"
printf 'export const crawler = "ExampleBot";\n' > "$repo/robots.ts"
printf 'internal plan for secretword\n' > "$repo/docs/internal/plan.md"
git -C "$repo" add -A; git -C "$repo" commit -qm 'wip: private message'; git -C "$repo" tag v0.1.0
printf 'export const two = 2; // decodeSecretwordless\n' > "$repo/two.ts"
git -C "$repo" add -A; git -C "$repo" commit -qm 'more private work'; git -C "$repo" tag v0.2.0
git init -q --bare "$tmp/public.git"
write_config() { # write_config <allow-json>
  cat > "$factory/factory.json" <<JSON
{"lanes": {"dev": "example-dev", "next": "example-dev", "live": "example-dev"},
 "publish": {"source": "dev", "github": {"url": "file://$tmp/public.git", "branch": "main"},
  "identity": {"name": "brand", "email": "1+brand@users.noreply.github.com"},
  "exclude": ["docs/internal/"], "terms": ["secretword", "examplebot"], "allow": $1}}
JSON
}
run() { TMPDIR="$tmp" python3 "$HERE/factory-publish-github.py" --factory "$factory" "$@"; }

# A term outside an allow entry blocks the publish and names the file.
write_config '[]'
if run --since v0.1.0 > "$tmp/out" 2>&1; then echo 'FAIL: term hit passed' >&2; exit 1; fi
grep -q 'robots.ts:1 \[examplebot\]' "$tmp/out" || { echo 'FAIL: hit not reported' >&2; cat "$tmp/out"; exit 1; }
grep -q 'secretword' "$tmp/out" && { echo 'FAIL: excluded path was scanned' >&2; exit 1; }

# With the allow entry the dry run passes: one commit per tag, public identity, no excluded path.
write_config '[{"path": "robots.ts", "term": "examplebot", "why": "crawler list"}]'
run --since v0.1.0 > "$tmp/out" 2>&1 || { echo 'FAIL: clean dry run refused' >&2; cat "$tmp/out"; exit 1; }
stage="$(sed -n 's/^staged repository: //p' "$tmp/out")"
[ "$(git -C "$stage" rev-list --count HEAD)" = 2 ] || { echo 'FAIL: not one commit per tag' >&2; exit 1; }
[ "$(git -C "$stage" log --format='%ae %ce' | sort -u)" = '1+brand@users.noreply.github.com 1+brand@users.noreply.github.com' ] || { echo 'FAIL: identity' >&2; exit 1; }
git -C "$stage" log --format=%B | grep -q private && { echo 'FAIL: private message leaked' >&2; exit 1; }
git -C "$stage" log -1 --format=%B v0.2.0 | grep -q -- '- second' || { echo 'FAIL: changelog body missing' >&2; exit 1; }
git -C "$stage" ls-tree -r --name-only HEAD | grep -q docs/internal && { echo 'FAIL: excluded path shipped' >&2; exit 1; }
grep -q 'nothing pushed' "$tmp/out" || { echo 'FAIL: dry run is not the default' >&2; exit 1; }
[ -z "$(git -C "$tmp/public.git" for-each-ref)" ] || { echo 'FAIL: dry run pushed' >&2; exit 1; }

# A later release goes on top of what is public, so the public branch stays fast-forward.
git -C "$stage" push -q "$tmp/public.git" v0.1.0:refs/heads/main v0.1.0
run > "$tmp/out" 2>&1 || { echo 'FAIL: incremental dry run refused' >&2; cat "$tmp/out"; exit 1; }
stage="$(sed -n 's/^staged repository: //p' "$tmp/out")"
git -C "$stage" merge-base --is-ancestor v0.1.0 HEAD || { echo 'FAIL: not on top of the public branch' >&2; exit 1; }
[ "$(git -C "$stage" rev-list --count HEAD)" = 2 ] || { echo 'FAIL: republished an old tag' >&2; exit 1; }
# Untagged work is checked with --ref, so seeing the gate pass never needs a tag.
printf '## [Unreleased]\n\n- third\n\n' | cat - "$repo/CHANGELOG.md" > "$tmp/c" && mv "$tmp/c" "$repo/CHANGELOG.md"
git -C "$repo" commit -qam 'untagged work'
run --ref main > "$tmp/out" 2>&1 || { echo 'FAIL: --ref dry run refused' >&2; cat "$tmp/out"; exit 1; }
stage="$(sed -n 's/^staged repository: //p' "$tmp/out")"
git -C "$stage" log -1 --format=%B | grep -q -- '- third' || { echo 'FAIL: --ref did not use Unreleased' >&2; exit 1; }
[ -z "$(git -C "$repo" tag --points-at HEAD)" ] || { echo 'FAIL: --ref tagged' >&2; exit 1; }
if run --ref main --push > "$tmp/out" 2>&1; then echo 'FAIL: --ref accepted --push' >&2; exit 1; fi
echo 'factory publish-github: PASS'
