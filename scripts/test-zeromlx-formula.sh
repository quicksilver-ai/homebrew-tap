#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Smoke-test Formula/zeromlx.rb using a fully isolated temporary Homebrew copy/prefix
# placed OUTSIDE temp folders (so macOS Homebrew sandbox permits installation)
# without mutating the host's live Homebrew repo, vendor gems, Cellar, or ~/.local/bin.
#
# Runs:
#   1. Untrusted-tap check (records what a user sees before `brew trust`)
#   2. `brew trust --formula quicksilver-ai/tap/zeromlx` inside isolated HOME
#   3. `brew audit --strict` (plus `--online` unless --offline-audit/--archive-url)
#   4. `brew install --formula quicksilver-ai/tap/zeromlx`
#   5. `brew test quicksilver-ai/tap/zeromlx`
#   6. Live `0mlx serve` smoke (Quicksilver backend + /health + /admin + static asset;
#      optional real chat completion when --model-dir is supplied)
#   7. `brew uninstall zeromlx`
#   8. Host invariance check (Cellar, Library/Homebrew/vendor, git status unchanged)
#
# Always prints a final line: `RESULT PASS` or `RESULT FAIL <step>`.
#
# Usage:
#   scripts/test-zeromlx-formula.sh [--archive-url <file://...|https://...>] [--sha256 <hex>] [--version <x.y.z>] [--model-dir <dir>] [--offline-audit] [--keep]
# Env:
#   QPK_TAP_TEST_BASE: base directory outside TMPDIR (default: ${HOME}/.cache/qpk-tap-test)
set -euo pipefail

repo_root=$(cd "$(dirname "$0")/.." && pwd)
formula="$repo_root/Formula/zeromlx.rb"
mlx_tag=$(sed -n 's/.*\(mlx-v[0-9][0-9.]*-qs\.[0-9][0-9]*\).*/\1/p' "$formula" | head -n 1)
if [ -z "$mlx_tag" ]; then
  echo "FAIL: Formula/zeromlx.rb names no mlx-v<version>-qs.<n> wheel" >&2
  exit 1
fi
mlx_version=$(printf '%s\n' "$mlx_tag" | sed 's/^mlx-v\(.*\)-qs\.\(.*\)$/\1+quicksilver.\2/')

override_url=""
override_sha=""
override_ver=""
model_dir=""
offline_audit=0
keep_work=0
while [ $# -gt 0 ]; do
  case "$1" in
    --archive-url) override_url=${2:?missing --archive-url value}; shift 2 ;;
    --sha256) override_sha=${2:?missing --sha256 value}; shift 2 ;;
    --version) override_ver=${2:?missing --version value}; shift 2 ;;
    --model-dir) model_dir=${2:?missing --model-dir value}; shift 2 ;;
    --offline-audit) offline_audit=1; shift ;;
    --keep) keep_work=1; shift ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

current_step="init"
passed=0
work=""
serve_pid=""
cleanup() {
  local rc=$?
  if [ -n "$serve_pid" ]; then
    kill "$serve_pid" 2>/dev/null || true
    wait "$serve_pid" 2>/dev/null || true
  fi
  if [ -n "$work" ]; then
    if [ "$keep_work" -eq 1 ]; then
      echo "WORK_DIR=$work"
    else
      chmod -R u+rwx "$work" 2>/dev/null || true
      rm -rf "$work"
    fi
  fi
  if [ "$passed" -eq 1 ] && [ "$rc" -eq 0 ]; then
    echo "RESULT PASS"
  else
    echo "RESULT FAIL $current_step"
  fi
}
trap cleanup EXIT

current_step="ruby-syntax"
[ -f "$formula" ] || { echo "FAIL: missing $formula" >&2; exit 1; }
ruby -c "$formula" >/dev/null
echo "PASS: ruby -c Formula/zeromlx.rb"

if ! command -v brew >/dev/null 2>&1; then
  echo "SKIP: brew not installed on this host (run on a Homebrew-equipped box for full audit+install+test)" >&2
  passed=1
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

current_step="snapshot-host"
host_prefix=$(brew --prefix)
host_brew_repo=$(brew --repository)
host_cellar_before=$(hash_tree_listing "$host_prefix/Cellar")
host_vendor_before=$(hash_tree_listing "$host_brew_repo/Library/Homebrew/vendor")
host_git_before=$(git -C "$host_brew_repo" status --porcelain 2>/dev/null || echo "no-git")

# Place isolated prefix outside TMPDIR (/tmp, /var/folders/.../T) so Homebrew's
# build sandbox does not refuse writes to its own bin/brew.
base_dir=${QPK_TAP_TEST_BASE:-"$HOME/.cache/qpk-tap-test"}
mkdir -p "$base_dir"
base_abs=$(cd "$base_dir" && pwd -P)
run_id="zeromlx-run-$(date +%Y%m%d-%H%M%S)-$$"
work="$base_abs/$run_id"
mkdir -p "$work"

current_step="prepare-formula"
test_formula="$work/zeromlx.rb"
cp "$formula" "$test_formula"
if [ -n "$override_url" ] || [ -n "$override_sha" ] || [ -n "$override_ver" ]; then
  ruby -e '
    path, url, sha, ver = ARGV
    txt = File.read(path)
    txt.sub!(/^  version "[^"]+"/, "  version \"#{ver}\"") unless ver.empty?
    txt.sub!(/^  url "[^"]+"/, "  url \"#{url}\"") unless url.empty?
    txt.sub!(/^  sha256 "[^"]+"/, "  sha256 \"#{sha}\"") unless sha.empty?
    File.write(path, txt)
  ' "$test_formula" "$override_url" "$override_sha" "$override_ver"
  ruby -c "$test_formula" >/dev/null
fi
expected_ver=$(ruby -ne 'puts $1 if /^  version "([^"]+)"/' "$test_formula")

current_step="clone-brew"
# Full isolated copy of the host Homebrew repository (no symlinks into host Library/Homebrew).
# Do not copy host Library/Homebrew/vendor: we advance this isolated clone to the newest
# Homebrew/brew release tag so fresh API formulas (e.g. python@3.11) match the brew version,
# and let brew install its own matching vendor runtime inside $iso_prefix.
iso_prefix="$work/homebrew"
git clone --local --no-hardlinks --quiet "$host_brew_repo" "$iso_prefix"

current_step="update-iso-brew"
latest_brew_tag=$(
  git ls-remote --tags --refs https://github.com/Homebrew/brew.git 'refs/tags/[0-9]*.[0-9]*.[0-9]*' | \
    ruby -e 'tags = STDIN.readlines.map { |l| l.split("/").last.strip }.select { |t| t =~ /\A\d+\.\d+\.\d+\z/ }; puts tags.max_by { |t| Gem::Version.new(t) }'
)
[ -n "$latest_brew_tag" ] || { echo "FAIL: could not determine latest Homebrew/brew release tag" >&2; exit 1; }
git -C "$iso_prefix" fetch --quiet https://github.com/Homebrew/brew.git "refs/tags/${latest_brew_tag}:refs/tags/${latest_brew_tag}"
git -C "$iso_prefix" checkout --quiet --force "refs/tags/${latest_brew_tag}"

mkdir -p "$iso_prefix/Cellar" "$iso_prefix/Caskroom" "$iso_prefix/etc" \
         "$iso_prefix/include" "$iso_prefix/lib" "$iso_prefix/opt" "$iso_prefix/sbin" \
         "$iso_prefix/share" "$iso_prefix/var/homebrew/linked" "$iso_prefix/var/homebrew/locks" \
         "$iso_prefix/Library/Taps/quicksilver-ai/homebrew-tap/Formula"
cp "$test_formula" "$iso_prefix/Library/Taps/quicksilver-ai/homebrew-tap/Formula/zeromlx.rb"

export HOME="$work/home"
unset XDG_CONFIG_HOME
export HOMEBREW_PREFIX="$iso_prefix"
export HOMEBREW_REPOSITORY="$iso_prefix"
export HOMEBREW_CELLAR="$iso_prefix/Cellar"
export HOMEBREW_CACHE="$work/brew-cache"
export HOMEBREW_NO_AUTO_UPDATE=1
export HOMEBREW_NO_ANALYTICS=1
export HOMEBREW_NO_ENV_HINTS=1
mkdir -p "$HOME" "$HOMEBREW_CACHE"

echo "Isolated Homebrew updated to tag $latest_brew_tag:"
"$iso_prefix/bin/brew" --version

current_step="untrusted-check"
if "$iso_prefix/bin/brew" trust --help >/dev/null 2>&1; then
  untrusted_log="$work/untrusted-audit.log"
  if "$iso_prefix/bin/brew" audit --strict quicksilver-ai/tap/zeromlx >"$untrusted_log" 2>&1; then
    echo "NOTE: brew audit succeeded without explicit trust on this Homebrew build"
  else
    echo "PASS: untrusted tap refusal observed before brew trust:"
    cat "$untrusted_log"
    if ! grep -qi "untrusted tap" "$untrusted_log"; then
      echo "FAIL: expected untrusted-tap refusal message before brew trust" >&2
      exit 1
    fi
  fi

  current_step="trust"
  "$iso_prefix/bin/brew" trust --formula quicksilver-ai/tap/zeromlx
  echo "PASS: brew trust --formula quicksilver-ai/tap/zeromlx (isolated HOME)"
else
  echo "NOTE: brew trust subcommand not present on this Homebrew version"
fi

failures=()

current_step="audit"
if [ "$offline_audit" -eq 1 ] || [ -n "$override_url" ]; then
  if ! "$iso_prefix/bin/brew" audit --strict quicksilver-ai/tap/zeromlx; then
    echo "FAIL: brew audit --strict failed (continuing to install/test/serve/uninstall to surface all issues in one run)" >&2
    failures+=("audit")
  fi
else
  if ! "$iso_prefix/bin/brew" audit --strict --online quicksilver-ai/tap/zeromlx; then
    echo "FAIL: brew audit --strict --online failed (continuing to install/test/serve/uninstall to surface all issues in one run)" >&2
    failures+=("audit")
  fi
fi

current_step="install"
"$iso_prefix/bin/brew" install --formula quicksilver-ai/tap/zeromlx

current_step="test"
"$iso_prefix/bin/brew" test quicksilver-ai/tap/zeromlx

current_step="version-check"
ver_out=$("$iso_prefix/bin/0mlx" --version 2>&1)
echo "0mlx --version: $ver_out"
if [ -n "$expected_ver" ] && ! printf '%s\n' "$ver_out" | grep -Fq "$expected_ver"; then
  echo "FAIL: expected 0mlx --version to contain $expected_ver" >&2
  exit 1
fi

current_step="serve-smoke"
serve_models="$work/empty-models"
mkdir -p "$serve_models"
if [ -n "$model_dir" ]; then
  serve_models="$model_dir"
fi
serve_port=$((18900 + ($$ % 900)))
serve_log="$work/serve.log"
"$iso_prefix/bin/0mlx" serve --host 127.0.0.1 --port "$serve_port" --model-dir "$serve_models" >"$serve_log" 2>&1 &
serve_pid=$!

ready=0
for _ in $(seq 1 60); do
  if ! kill -0 "$serve_pid" 2>/dev/null; then
    echo "FAIL: 0mlx serve exited early" >&2
    cat "$serve_log" >&2
    exit 1
  fi
  if curl -fsS "http://127.0.0.1:${serve_port}/health" >/dev/null 2>&1; then
    ready=1
    break
  fi
  sleep 0.5
done
if [ "$ready" -ne 1 ]; then
  echo "FAIL: 0mlx serve did not become healthy on port $serve_port" >&2
  cat "$serve_log" >&2
  exit 1
fi

grep -Fq "Backend: Quicksilver (mlx $mlx_version)" "$serve_log" || {
  echo "FAIL: serve log lacks 'Backend: Quicksilver (mlx $mlx_version)' ($mlx_tag in Formula/zeromlx.rb)" >&2
  cat "$serve_log" >&2
  exit 1
}
if grep -Fq "not included in this API-only install" "$serve_log"; then
  echo "FAIL: Homebrew install unexpectedly reported API-only mode" >&2
  cat "$serve_log" >&2
  exit 1
fi

admin_code=$(curl -sSL -o "$work/admin.html" -w '%{http_code}' "http://127.0.0.1:${serve_port}/admin")
[ "$admin_code" = "200" ] || {
  echo "FAIL: GET /admin returned HTTP $admin_code (expected 200)" >&2
  exit 1
}
css_code=$(curl -sS -o /dev/null -w '%{http_code}' "http://127.0.0.1:${serve_port}/admin/static/css/dashboard.css")
[ "$css_code" = "200" ] || {
  echo "FAIL: GET /admin/static/css/dashboard.css returned HTTP $css_code (expected 200)" >&2
  exit 1
}
static_code=$(curl -sS -o /dev/null -w '%{http_code}' "http://127.0.0.1:${serve_port}/admin/static/js/dashboard.js")
[ "$static_code" = "200" ] || {
  echo "FAIL: GET /admin/static/js/dashboard.js returned HTTP $static_code (expected 200)" >&2
  exit 1
}
echo "PASS: 0mlx serve Quicksilver backend + /health (200) + /admin (200) + CSS/JS static assets (200)"

if [ -n "$model_dir" ]; then
  current_step="chat-smoke"
  first_model=$(curl -fsS "http://127.0.0.1:${serve_port}/v1/models" | \
    "$iso_prefix/opt/zeromlx/libexec/bin/python" -I -c 'import json, sys; d = json.load(sys.stdin); print(d["data"][0]["id"] if d.get("data") else "")')
  [ -n "$first_model" ] || { echo "FAIL: no model discovered under $model_dir" >&2; exit 1; }
  chat_resp=$(curl -fsS -X POST "http://127.0.0.1:${serve_port}/v1/chat/completions" \
    -H "Content-Type: application/json" \
    -d "{\"model\":\"$first_model\",\"messages\":[{\"role\":\"user\",\"content\":\"What is 17 * 23? Answer with just the number.\"}],\"temperature\":0,\"max_tokens\":512}")
  printf '%s\n' "$chat_resp" >"$work/chat.json"
  "$iso_prefix/opt/zeromlx/libexec/bin/python" -I -c '
import json, sys
d = json.load(open(sys.argv[1]))
msg = d["choices"][0]["message"]
text = (msg.get("content") or "") + "\n" + (msg.get("reasoning") or "")
assert "391" in text, f"391 not found in response: {msg!r}"
print("PASS: chat completion returned 391 on", d.get("model"))
' "$work/chat.json"
fi

kill "$serve_pid" 2>/dev/null || true
wait "$serve_pid" 2>/dev/null || true
serve_pid=""

current_step="uninstall"
"$iso_prefix/bin/brew" uninstall zeromlx

current_step="host-invariance"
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

if [ "${#failures[@]}" -gt 0 ]; then
  current_step="${failures[*]}"
  echo "FAIL: recorded failure(s): ${failures[*]}" >&2
  exit 1
fi

echo "PASS: isolated Homebrew prefix trust + audit + install + test + serve(/admin) + uninstall succeeded (host Cellar/vendor/git unchanged)"
passed=1
