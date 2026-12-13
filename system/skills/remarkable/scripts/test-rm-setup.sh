#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# test-rm-setup.sh: tests for rm-setup.sh: the asset per platform, and an install from a
# local fake release (file:// URLs), so no network or GitHub is needed.
set -u

here="$(cd "$(dirname "$0")" && pwd)"
setup="$here/rm-setup.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

pass=0; fail=0
ok()  { echo "ok - $1"; pass=$((pass+1)); }
bad() { echo "NOT OK - $1"; fail=$((fail+1)); }
expect_asset() {
  local got; got="$(bash "$setup" asset "$1" "$2" 2>/dev/null)"
  [ "$got" = "$3" ] && ok "asset $1 $2 -> $3" || bad "asset $1 $2: expected $3, got '$got'"
}

expect_asset Darwin arm64 rmapi-macos-arm64.zip
expect_asset Darwin x86_64 rmapi-macos-intel.zip
expect_asset Linux x86_64 rmapi-linux-amd64.tar.gz
expect_asset Linux aarch64 rmapi-linux-arm64.tar.gz
expect_asset MINGW64_NT-10.0 x86_64 rmapi-win64.zip
expect_asset MINGW64_NT-10.0 arm64 rmapi-win-arm64.zip
bash "$setup" asset FreeBSD x86_64 >/dev/null 2>&1 && bad "FreeBSD should have no build" || ok "unknown platform refused"

# --- a fake release for this machine ---
asset="$(bash "$setup" asset)"
mkdir -p "$tmp/pkg"
printf '#!/bin/sh\necho fake rmapi\n' > "$tmp/pkg/rmapi"; chmod +x "$tmp/pkg/rmapi"
case "$asset" in
  *.zip) (cd "$tmp/pkg" && zip -q "$tmp/$asset" rmapi) ;;
  *.tar.gz) tar -czf "$tmp/$asset" -C "$tmp/pkg" rmapi ;;
esac
if command -v sha256sum >/dev/null 2>&1; then sum="$(sha256sum "$tmp/$asset" | cut -d' ' -f1)"; else sum="$(shasum -a 256 "$tmp/$asset" | cut -d' ' -f1)"; fi
release() { # $1 digest
  printf '{"tag_name":"v9.9.9","assets":[{"name":"%s","browser_download_url":"file://%s","digest":"%s"}]}' "$asset" "$tmp/$asset" "$1" > "$tmp/release.json"
}

release "sha256:$sum"
RMAPI_RELEASE_JSON="$tmp/release.json" bash "$setup" install --dir="$tmp/bin" >/dev/null 2>&1
[ -x "$tmp/bin/rmapi" ] && [ "$("$tmp/bin/rmapi")" = "fake rmapi" ] && ok "install puts a verified binary in --dir" || bad "install did not place the binary"

rm -rf "${tmp:?}/bin"
release "sha256:0000000000000000000000000000000000000000000000000000000000000000"
out="$(RMAPI_RELEASE_JSON="$tmp/release.json" bash "$setup" install --dir="$tmp/bin" 2>&1)"
[ ! -e "$tmp/bin/rmapi" ] && echo "$out" | grep -q 'digest mismatch' && ok "a wrong digest installs nothing" || bad "wrong digest not refused: $out"

release ""
out="$(RMAPI_RELEASE_JSON="$tmp/release.json" bash "$setup" install --dir="$tmp/bin" 2>&1)"
[ ! -e "$tmp/bin/rmapi" ] && echo "$out" | grep -q 'no sha256 digest' && ok "a missing digest installs nothing" || bad "missing digest not refused: $out"

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
