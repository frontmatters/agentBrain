#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# rm-setup.sh: install rmapi (github.com/ddvk/rmapi) on macOS, Linux or Windows (Git Bash),
# picking the release build for this machine and checking it against the digest GitHub
# publishes for that file. Linking the account stays the owner's step: `rmapi` once.
#
# Usage:
#   rm-setup.sh asset [os] [arch]        print the release file for this (or the given) machine
#   rm-setup.sh install [--dir=DIR] [--tag=vX.Y.Z]
#                                        download, verify, install to DIR (default ~/.local/bin)
#
# os and arch are what `uname -s` and `uname -m` print (Darwin, Linux, MINGW64_NT-…; arm64,
# aarch64, x86_64).
#
# Env: RMAPI_RELEASE_JSON  read the release from this file instead of the GitHub API (tests)
# Needs: curl, node (reads the release JSON), unzip or tar, shasum or sha256sum.
# Exit: 0 installed, 1 failed or refused, 2 usage. Bash 3.2 compatible.
set -u
# Tools installed earlier in the same run live in user-scoped dirs; load them so node and
# curl are found where they are.
_ab_tp="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/scripts/lib/_toolpaths.sh"
# shellcheck source=/dev/null
[ -f "$_ab_tp" ] && . "$_ab_tp"

REPO="ddvk/rmapi"

die() { echo "rm-setup: $*" >&2; exit 1; }
usage() { sed -n '6,10p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }

# The release file name for an os/arch pair, as ddvk/rmapi names its assets.
asset_for() {
  local os="$1" arch="$2" a
  case "$arch" in
    arm64|aarch64) a=arm64 ;;
    x86_64|amd64) a=amd64 ;;
    *) return 1 ;;
  esac
  case "$os" in
    Darwin) [ "$a" = arm64 ] && echo rmapi-macos-arm64.zip || echo rmapi-macos-intel.zip ;;
    Linux) echo "rmapi-linux-$a.tar.gz" ;;
    MINGW*|MSYS*|CYGWIN*) [ "$a" = arm64 ] && echo rmapi-win-arm64.zip || echo rmapi-win64.zip ;;
    *) return 1 ;;
  esac
}

sha256() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
  elif command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | cut -d' ' -f1
  else die "no sha256sum or shasum to verify the download"; fi
}

cmd="${1:-}"; shift || true
case "$cmd" in
  asset)
    asset_for "${1:-$(uname -s)}" "${2:-$(uname -m)}" || die "no rmapi build for ${1:-$(uname -s)} ${2:-$(uname -m)}"
    exit 0 ;;
  install) ;;
  *) usage ;;
esac

dir="$HOME/.local/bin"; tag=""
for arg in "$@"; do
  case "$arg" in
    --dir=*) dir="${arg#--dir=}" ;;
    --tag=*) tag="${arg#--tag=}" ;;
    *) usage ;;
  esac
done

command -v node >/dev/null 2>&1 || die "node is needed to read the release information"
asset="$(asset_for "$(uname -s)" "$(uname -m)")" || die "no rmapi build for $(uname -s) $(uname -m)"

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
if [ -n "${RMAPI_RELEASE_JSON:-}" ]; then
  cp "$RMAPI_RELEASE_JSON" "$tmp/release.json"
else
  url="https://api.github.com/repos/$REPO/releases/latest"
  [ -n "$tag" ] && url="https://api.github.com/repos/$REPO/releases/tags/$tag"
  curl -fsSL -H 'Accept: application/vnd.github+json' "$url" -o "$tmp/release.json" || die "could not read the release from GitHub"
fi

# Tag, download URL and digest of our asset, one per line; empty when the asset is missing.
info="$(node -e '
  const r = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"));
  const a = (r.assets || []).find((x) => x.name === process.argv[2]);
  if (a) console.log([r.tag_name, a.browser_download_url, a.digest || ""].join("\n"));
' "$tmp/release.json" "$asset")" || die "could not parse the release information"
[ -n "$info" ] || die "the release has no $asset"
rtag="$(echo "$info" | sed -n 1p)"; dl="$(echo "$info" | sed -n 2p)"; digest="$(echo "$info" | sed -n 3p)"
# Without a published digest there is nothing to check the download against: refuse.
case "$digest" in sha256:*) want="${digest#sha256:}" ;; *) die "GitHub publishes no sha256 digest for $asset in $rtag; not installing an unchecked binary" ;; esac

echo "rm-setup: $asset from $rtag"
curl -fsSL "$dl" -o "$tmp/$asset" || die "download failed: $dl"
got="$(sha256 "$tmp/$asset")"
[ "$got" = "$want" ] || die "digest mismatch for $asset (expected $want, got $got); nothing installed"

mkdir -p "$tmp/x"
case "$asset" in
  *.zip) command -v unzip >/dev/null 2>&1 || die "unzip is needed for $asset"; unzip -q "$tmp/$asset" -d "$tmp/x" ;;
  *.tar.gz) tar -xzf "$tmp/$asset" -C "$tmp/x" ;;
esac
bin="$(find "$tmp/x" -type f \( -name rmapi -o -name rmapi.exe \) | head -1)"
[ -n "$bin" ] || die "no rmapi binary inside $asset"

mkdir -p "$dir"
install -m 0755 "$bin" "$dir/$(basename "$bin")" || die "could not install into $dir"
echo "rm-setup: installed $dir/$(basename "$bin") ($rtag, sha256 verified)"
case ":$PATH:" in *":$dir:"*) ;; *) echo "rm-setup: note: $dir is not on PATH" ;; esac
echo "rm-setup: next, the owner links the account once: run \`rmapi\` and enter the code from my.remarkable.com"
