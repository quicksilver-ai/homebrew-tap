<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/quicksilver-ai/style-guide/main/marks/quicksilver-on-dark.png">
    <img src="https://raw.githubusercontent.com/quicksilver-ai/style-guide/main/marks/quicksilver-on-light.png" width="240" alt="Quicksilver">
  </picture>
</p>

# `quicksilver-ai/homebrew-tap`

Official Homebrew tap for Quicksilver tools (`qpk`, `quickdevice`, and `0mlx`).

## Formulas

| Formula / Alias | Binaries | Description |
| --- | --- | --- |
| `qpk` | `qpk`, `quickdevice` | Quicksilver package manager and hardware probe CLI |
| `0mlx` (alias for `zeromlx`) | `0mlx` | [0MLX](https://github.com/quicksilver-ai/omlx) LLM inference server for Apple Silicon (Quicksilver fork of oMLX) |

## Install `0mlx` (`zeromlx`)

Current Homebrew refuses formulas from third-party taps until you explicitly trust the formula (on older Homebrew versions that do not have `brew trust`, skip the first line and run `brew install` directly):

```sh
brew trust --formula quicksilver-ai/tap/zeromlx
brew install quicksilver-ai/tap/zeromlx

# Run as a managed background service (auto-restarts on crash)
0mlx start

# Or run in the foreground
0mlx serve --model-dir ~/models
```

The Homebrew install runs on Quicksilver (`libquicksilver.dylib`) and includes the offline `/admin` web UI. Quickpack (`qpk`) installs the API-only closure without `/admin`.

Optional flags: `--with-grammar` (structured output via `xgrammar`; pulls `xgrammar`, `apache-tvm-ffi`, and `torch` ~2 GB from PyPI constrained to the core lock).

> Homebrew formula names cannot start with a digit in Ruby, so install by the formula name `quicksilver-ai/tap/zeromlx` (`Formula/zeromlx.rb`), which installs the `0mlx` binary.

## Install `qpk` and `quickdevice`

Both methods install `qpk` and `quickdevice` together on macOS (`darwin-arm64`) and Linux (`linux-x86_64`, `linux-arm64`).

Current Homebrew refuses formulas from third-party taps until you explicitly trust the formula (on older Homebrew versions that do not have `brew trust`, skip that line and run `brew install` directly):

```sh
# Option A: Homebrew
brew trust --formula quicksilver-ai/tap/qpk
brew install quicksilver-ai/tap/qpk

# Option B: Signed installer script (without Homebrew)
curl -fsSL https://raw.githubusercontent.com/quicksilver-ai/quicksilver/main/scripts/install-qpk.sh | sh
```

Verify the install:

```sh
qpk --version
quickdevice probe
```

## Install `qsrv`

`qsrv` is Quicksilver's OpenAI-compatible model server. `qpk` 0.7.0 or newer installs it ready-built and signed:

```sh
qpk install qsrv
```

Run this outside a project. It links `qsrv` into `~/.local/bin`. The [quickserve README](https://github.com/quicksilver-ai/quicksilver/blob/main/packages/quickserve/README.md) shows how to add a model engine and a model.

## Upgrade

```sh
brew update && brew upgrade qpk zeromlx
```
