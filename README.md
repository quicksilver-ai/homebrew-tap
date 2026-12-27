<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/quicksilver-ai/style-guide/main/marks/quicksilver-on-dark.png">
    <img src="https://raw.githubusercontent.com/quicksilver-ai/style-guide/main/marks/quicksilver-on-light.png" width="240" alt="Quicksilver">
  </picture>
</p>

# `quicksilver-ai/homebrew-tap`

Official Homebrew tap for Quicksilver command-line tools (`qpk` and `quickdevice`).

## Install `qpk` and `quickdevice`

Both methods install `qpk` and `quickdevice` together on macOS (`darwin-arm64`) and Linux (`linux-x86_64`, `linux-arm64`):

```sh
# Option A: Homebrew
brew install quicksilver-ai/tap/qpk

# Option B: Signed installer script (without Homebrew)
curl -fsSL https://raw.githubusercontent.com/quicksilver-ai/quicksilver/main/scripts/install-qpk.sh | sh
```

## Verify the install

```sh
qpk --version
quickdevice probe
```

## Install `qsrv`

This tap ships `qpk` 0.6.0. To get Quicksilver's OpenAI-compatible model server (`qsrv`) today, build it from source as the [quickserve README](https://github.com/quicksilver-ai/quicksilver/blob/main/packages/quickserve/README.md#build-from-source) describes.

From `qpk` 0.7.0 on, `qpk` installs it:

```sh
qpk install qsrv
```

## Upgrade

```sh
brew update && brew upgrade qpk
```

## What's included

| Binary | Role |
| --- | --- |
| `qpk` | Quicksilver package manager for GPU backends, model engines, kernels, and weight packs |
| `quickdevice` | Hardware probe and device-recipe selector used by `qpk` and `qsrv` |

See [QUICKPACK-SUPPORT.md](https://github.com/quicksilver-ai/quicksilver/blob/main/docs/QUICKPACK-SUPPORT.md#publisher-key-verification) for release checksums and manual publisher key verification.
