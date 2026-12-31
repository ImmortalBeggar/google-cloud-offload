<p align="center">
  <img src="icon.jpg" alt="Low-Network (2G) & Offline Survival" width="160" />
</p>

# Low-Network (2G) & Offline Survival

![Version](https://img.shields.io/badge/version-1.1.0-blue.svg)
![License](https://img.shields.io/badge/License-MIT-green.svg)
![AntiGem](https://img.shields.io/badge/AntiGem-Plugin%20v3-purple.svg)

**Author:** [ImmortalBeggar](https://github.com/ImmortalBeggar) · **License:** MIT

Built for coding on trains and spotty 2G networks without wasting tokens, battery, or cellular data:

<p align="center">
  <img src="assets/survival-flow.png" alt="Low-Network 2G Decision Flow" width="100%" />
</p>

- **[decide.sh](skills/low-net-survival/scripts/decide.sh):** Zero-token offload gate (`LOCAL_OFFLINE` vs `CLOUD_SHELL` vs `CLOUD_VM` vs `COLAB`) using task type, network mode, phone RAM/disk/battery, and project size (`--json` supported).
- **[net-check.sh](skills/low-net-survival/scripts/net-check.sh):** Tiny `<= 64 KB` pure-`awk` probe returning `NET_MODE=OFFLINE | LOW_2G | GOOD` (`--json` supported).
- **[delegate.sh](skills/low-net-survival/scripts/delegate.sh):** Launch detached Antigravity CLI (`agy`, with legacy `gemini` fallback) tasks on your Always Free `e2-micro` VM (or `<=12 min` runs on Cloud Shell) so work finishes while your phone is offline in a tunnel, then fetch a `<2 KB` report. Includes `doctor` (checks `agy usage`), safe `--mode=plan --sandbox` default, and requires `ALLOW_YOLO=1` for `--yolo` (disposable `/tmp` sandboxes only!).
- **[bundle.sh](skills/low-net-survival/scripts/bundle.sh):** Pack/apply compressed git diffs (`.patch.gz`, typically `<5 KB`) over 2G instead of pushing/cloning whole repos.
- **[tailscale-vm.sh](skills/low-net-survival/scripts/tailscale-vm.sh):** Installs Tailscale + `mosh` on an Always Free `e2-micro` VM so SSH and DNS survive train cell-tower IP handoffs.
