<p align="center">
  <img src="icon.jpg" alt="Termux Researcher Toolkit" width="160" />
</p>

# Termux Researcher Toolkit

![Version](https://img.shields.io/badge/version-1.0.0-blue.svg)
![License](https://img.shields.io/badge/License-MIT-green.svg)
![AntiGem](https://img.shields.io/badge/AntiGem-Plugin%20v3-purple.svg)

**Author:** [ImmortalBeggar](https://github.com/ImmortalBeggar) · **License:** MIT

Starter utilities for mobile/Termux researchers—with graceful fallbacks and on-demand optional dependency checks (`aria2`, `ripgrep`, `jq`, `mosh`):

- `check-deps` / `install-deps` — Checks optional tools and only installs after user confirmation.
- `fetch [--text] <url> [out]` — Resumable `aria2c -c` / `curl -C -` downloads, or clean HTML-to-text extraction (`--text`).
- `search <pattern> [dir]` — Fast `rg` / `grep` search.
- `find-pull <pattern> [dir]` — `gfetch`-style Cloud Shell search & pull across `~` and `/tmp`.
- `tunnel <reverse|local> <lp> <rp> [vm] [zone]` — Encrypted SSH tunnels over an Always Free `e2-micro` VM.
