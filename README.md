<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/quicksilver-ai/style-guide/main/marks/quicksilver-on-dark.png">
    <img src="https://raw.githubusercontent.com/quicksilver-ai/style-guide/main/marks/quicksilver-on-light.png" width="240" alt="Quicksilver">
  </picture>
</p>

# homebrew-tap

Homebrew tap for Quicksilver tools (`qpk` and `quickdevice`).

## Install `qpk`

```sh
# Homebrew (macOS arm64 and Linux)
brew install quicksilver-ai/tap/qpk

# Or via the signed installer script (without Homebrew)
curl -fsSL https://raw.githubusercontent.com/quicksilver-ai/quicksilver/main/scripts/install-qpk.sh | sh
```

Both install `qpk` and `quickdevice` together. Once `qpk` is installed, install `qsrv` with `qpk install qsrv`.
