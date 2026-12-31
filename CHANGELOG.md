# Changelog

## v1.3.0 (google-cloud-offload)
- **Local Cloud Shell Quota Estimator (`shell.sh quota [--json]`, `quota-reset [account]`):** Logs `gsh` session start/stop durations to `${XDG_CONFIG_HOME:-$HOME/.config}/google-cloud-offload/usage.jsonl`, warns at `>= 40h` over a 7-day rolling window against Google's ~50h/week free cap, and detects recent 24h quota blocks.
- **Multi-Account Auto-Rotation (`GSHELL_ACCOUNTS=a,b`):** Supports comma-separated fallback accounts, skips accounts marked `QUOTA_HIT_24H` upfront before wasting a 2G handshake, namespaces per-account `.sync-manifest` files, and automatically rotates & retries on exit `12` (`QUOTA_EXCEEDED`).

## v1.2.0 (google-cloud-offload) & v1.0.0 (low-net-survival, termux-research-toolkit)
- Split into 3 standalone, self-contained AntiGem plugins in `antigem-plugins.json`:
  - `google-cloud-offload` (`v1.2.0`) — Cloud Shell builds (`shell.sh` with 2G `sha256` delta sync, `save-cache`/`restore-cache`, `OFFLOAD_ERR` exit codes `10`–`13`, `stop`, `accounts`, `fetch-latest`), Google Drive (`drive.sh` with `push-tar`/`pull-tar`, `--json`, expired-token hints), Colab (`colab.sh --gpu`), GCP Always Free `e2-micro` VM (`vm.sh` with zone guard & `bg`/`job-status`), and `wizard.sh` (`--check --json`, `--install-deps`, `--profile`, `--pre-warm`, `--set-sa-key`).
  - `low-net-survival` (`v1.1.0`) — Zero-token `decide.sh` (evaluates task type + network + RAM/disk/battery), tiny `<= 64 KB` pure-`awk` `net-check.sh` (`OFFLINE`/`LOW_2G`/`GOOD`, `--json`), `delegate.sh` (detached remote Gemini CLI runs with `ALLOW_YOLO=1` safety guard), `bundle.sh` (`<5 KB` 2G git patch pack/apply), `tailscale-vm.sh` (Tailscale + `mosh`), and 2G OAuth avoidance docs.
  - `termux-research-toolkit` (`v1.0.0`) — `toolkit.sh` (`check-deps`, `install-deps`, resumable `aria2c`/`curl` `fetch` + `--text` HTML cleaner, `search`, `gfetch`-style `find-pull`, and `vm` SSH tunnels).
- Added `.github/workflows/ci.yml` (`shellcheck` + `tests/test_all.py` regression suite).
