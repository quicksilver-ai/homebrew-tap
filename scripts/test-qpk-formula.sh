#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Smoke-test Formula/qpk.rb using a fully isolated temporary Homebrew copy/prefix
# (never mutates the host's live Homebrew repo, vendor gems, Cellar, or ~/.local/bin).
#
# Runs: brew audit --strict --online --new, brew install, brew test, brew uninstall,
# and verifies the host Homebrew Cellar, git status, and Library/Homebrew/vendor
# are unchanged before and after.
#
# Usage:
#   scripts/test-qpk-formula.sh [--archive-url <file://...|https://...>] [--sha256 <hex>] [--version <x.y.z>] [--offline-audit] [--keep]
set -euo pipefail

repo_root=$(cd "$(dirname "$0")/.." && pwd)
formula="$repo_root/Formula/qpk.rb"

override_url=""
override_sha=""
override_ver=""
offline_audit=0
keep_work=0
while [ $# -gt 0 ]; do
  case "$1" in
    --archive-url) override_url=${2:?missing --archive-url value}; shift 2 ;;
    --sha256) override_sha=${2:?missing --sha256 value}; shift 2 ;;
    --version) override_ver=${2:?missing --version value}; shift 2 ;;
    --offline-audit) offline_audit=1; shift ;;
    --keep) keep_work=1; shift ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

[ -f "$formula" ] || { echo "FAIL: missing $formula" >&2; exit 1; }
ruby -c "$formula" >/dev/null
echo "PASS: ruby -c Formula/qpk.rb"

if ! command -v brew >/dev/null 2>&1; then
  echo "SKIP: brew not installed on this host (run on a Homebrew-equipped box for full audit+install+test)" >&2
  exit 0
fi

sha256_stdin() {
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 | awk '{print $1}'
  else
    sha256sum | awk '{print $1}'
  fi
}

hash_tree_listing() {
  local dir=$1
  if [ -d "$dir" ]; then
    (cd "$dir" && find . -maxdepth 4 -print | LC_ALL=C sort) | sha256_stdin
  else
    echo "missing"
  fi
}

host_prefix=$(brew --prefix)
host_brew_repo=$(brew --repository)
host_cellar_before=$(hash_tree_listing "$host_prefix/Cellar")
host_vendor_before=$(hash_tree_listing "$host_brew_repo/Library/Homebrew/vendor")
host_git_before=$(git -C "$host_brew_repo" status --porcelain 2>/dev/null || echo "no-git")

work=$(cd "$(mktemp -d)" && pwd -P)
cleanup() {
  if [ "$keep_work" -eq 1 ]; then
    echo "WORK_DIR=$work"
  else
    chmod -R u+rwx "$work" 2>/dev/null || true
    rm -rf "$work"
  fi
}
trap cleanup EXIT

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

# Full isolated copy of the host Homebrew repository (no symlinks into host Library/Homebrew).
iso_prefix="$work/homebrew"
git clone --local --no-hardlinks --quiet "$host_brew_repo" "$iso_prefix"
if [ -d "$host_brew_repo/Library/Homebrew/vendor" ]; then
  if [ -e "$iso_prefix/Library/Homebrew/vendor" ]; then
    mv "$iso_prefix/Library/Homebrew/vendor" "$work/orig-vendor"
  fi
  cp -R "$host_brew_repo/Library/Homebrew/vendor" "$iso_prefix/Library/Homebrew/vendor"
fi
mkdir -p "$iso_prefix/Cellar" "$iso_prefix/Caskroom" "$iso_prefix/etc" \
         "$iso_prefix/include" "$iso_prefix/lib" "$iso_prefix/opt" "$iso_prefix/sbin" \
         "$iso_prefix/share" "$iso_prefix/var/homebrew/linked" "$iso_prefix/var/homebrew/locks" \
         "$iso_prefix/Library/Taps/quicksilver-ai/homebrew-tap/Formula"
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

if [ "$offline_audit" -eq 1 ] || [ -n "$override_url" ]; then
  "$iso_prefix/bin/brew" audit --strict --new quicksilver-ai/tap/qpk
else
  "$iso_prefix/bin/brew" audit --strict --online --new quicksilver-ai/tap/qpk
fi
"$iso_prefix/bin/brew" install --formula quicksilver-ai/tap/qpk
"$iso_prefix/bin/brew" test quicksilver-ai/tap/qpk
"$iso_prefix/bin/qpk" --version
"$iso_prefix/bin/quickdevice" --version
"$iso_prefix/bin/brew" uninstall qpk

host_cellar_after=$(hash_tree_listing "$host_prefix/Cellar")
host_vendor_after=$(hash_tree_listing "$host_brew_repo/Library/Homebrew/vendor")
host_git_after=$(git -C "$host_brew_repo" status --porcelain 2>/dev/null || echo "no-git")
if [ "$host_cellar_before" != "$host_cellar_after" ]; then
  echo "FAIL: host Homebrew Cellar changed ($host_cellar_before -> $host_cellar_after)" >&2
  exit 1
fi
if [ "$host_vendor_before" != "$host_vendor_after" ]; then
  echo "FAIL: host Library/Homebrew/vendor changed ($host_vendor_before -> $host_vendor_after)" >&2
  exit 1
fi
if [ "$host_git_before" != "$host_git_after" ]; then
  echo "FAIL: host Homebrew git status changed" >&2
  exit 1
fi
echo "PASS: isolated Homebrew prefix audit + install + test + uninstall succeeded (host Cellar/vendor/git unchanged)"
