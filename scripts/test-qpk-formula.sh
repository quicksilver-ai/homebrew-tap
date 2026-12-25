#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Smoke-test Formula/qpk.rb using an isolated temporary Homebrew prefix/cache
# (never mutates the host's live Homebrew cellar or ~/.local/bin).
#
# Usage:
#   scripts/test-qpk-formula.sh [--archive-url <file://...|https://...>] [--sha256 <hex>] [--version <x.y.z>]
set -euo pipefail

repo_root=$(cd "$(dirname "$0")/.." && pwd)
formula="$repo_root/Formula/qpk.rb"

override_url=""
override_sha=""
override_ver=""
while [ $# -gt 0 ]; do
  case "$1" in
    --archive-url) override_url=${2:?missing --archive-url value}; shift 2 ;;
    --sha256) override_sha=${2:?missing --sha256 value}; shift 2 ;;
    --version) override_ver=${2:?missing --version value}; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

[ -f "$formula" ] || { echo "FAIL: missing $formula" >&2; exit 1; }
ruby -c "$formula" >/dev/null
echo "PASS: ruby -c Formula/qpk.rb"

if ! command -v brew >/dev/null 2>&1; then
  echo "SKIP: brew not installed on this host (run on a Homebrew-equipped box for full install+test)" >&2
  exit 0
fi

work=$(cd "$(mktemp -d)" && pwd -P)
trap 'chmod -R u+rwx "$work" 2>/dev/null || true; rm -rf "$work"' EXIT

test_formula="$work/qpk.rb"
cp "$formula" "$test_formula"
if [ -n "$override_url" ] || [ -n "$override_sha" ] || [ -n "$override_ver" ]; then
  ruby -e '
    path, url, sha, ver = ARGV
    txt = File.read(path)
    txt.sub!(/^  version "[^"]+"/, "  version \"#{ver}\"") unless ver.empty?
    txt.gsub!(%r{url "https://github\.com/quicksilver-ai/quicksilver/releases/download/[^"]+"}, "url \"#{url}\"") unless url.empty?
    txt.gsub!(/sha256 "[0-9a-f]{64}"/, "sha256 \"#{sha}\"") unless sha.empty?
    File.write(path, txt)
  ' "$test_formula" "$override_url" "$override_sha" "$override_ver"
  ruby -c "$test_formula" >/dev/null
fi

# Clone a minimal isolated Homebrew prefix using the host brew repository (no global mutation).
host_brew_repo=$(brew --repository)
iso_prefix="$work/homebrew"
mkdir -p "$iso_prefix/bin" "$iso_prefix/Cellar" "$iso_prefix/Caskroom" "$iso_prefix/etc" \
         "$iso_prefix/include" "$iso_prefix/lib" "$iso_prefix/opt" "$iso_prefix/sbin" \
         "$iso_prefix/share" "$iso_prefix/var/homebrew/linked" "$iso_prefix/var/homebrew/locks" \
         "$iso_prefix/Library/Taps/quicksilver-ai/homebrew-tap/Formula"
ln -s "$host_brew_repo/bin/brew" "$iso_prefix/bin/brew"
ln -s "$host_brew_repo/Library/Homebrew" "$iso_prefix/Library/Homebrew"
cp "$test_formula" "$iso_prefix/Library/Taps/quicksilver-ai/homebrew-tap/Formula/qpk.rb"

export HOME="$work/home"
export HOMEBREW_PREFIX="$iso_prefix"
export HOMEBREW_REPOSITORY="$iso_prefix"
export HOMEBREW_CELLAR="$iso_prefix/Cellar"
export HOMEBREW_CACHE="$work/brew-cache"
export HOMEBREW_TEMP="$work/brew-tmp"
export HOMEBREW_NO_AUTO_UPDATE=1
export HOMEBREW_NO_ANALYTICS=1
export HOMEBREW_NO_INSTALL_FROM_API=1
mkdir -p "$HOME" "$HOMEBREW_CACHE" "$HOMEBREW_TEMP"

"$iso_prefix/bin/brew" install --formula quicksilver-ai/tap/qpk
"$iso_prefix/bin/brew" test quicksilver-ai/tap/qpk
"$iso_prefix/bin/qpk" --version
"$iso_prefix/bin/quickdevice" --version
"$iso_prefix/bin/brew" uninstall qpk
echo "PASS: isolated Homebrew prefix install + test + uninstall succeeded"
