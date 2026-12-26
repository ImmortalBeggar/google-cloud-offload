---
name: low-net-survival
description: >-
  Low-network (2G / train travel) survival kit for mobile/Termux developers:
  zero-token offload decider (decide.sh), tiny <=64 KB speed detection
  (net-check.sh), detached remote Gemini CLI delegation (delegate.sh),
  ultra-compact 2G git patch packing (bundle.sh), offline-first AntiGem
  fallback rules, zero-browser OAuth strategies, and Tailscale + Mosh VM setup.
---

# low-net-survival

Save battery, tokens, and cellular data when coding on 2G or spotty mobile links.

## Scripts

- **Intelligent Offload Decision Gate (`<10 ms` offline, `<= 64 KB` online, 0 LLM tokens)**:
  `bash skills/low-net-survival/scripts/decide.sh [--json] [--skip-net] <small-edit|lint|unit-test|apk-build|clean-build|ml-gpu|large-download|persistent-server> [project_dir]`
- **Speed check (`<= 64 KB`, zero Python)**:
  `bash skills/low-net-survival/scripts/net-check.sh [--json]`
- **Detached Remote Agent Delegation (Antigravity `agy` CLI primary, `gemini` fallback)**:
  `bash skills/low-net-survival/scripts/delegate.sh doctor [--target=vm|shell] [vm_name] [zone]`
  `bash skills/low-net-survival/scripts/delegate.sh run [--target=vm|shell] [--yolo] <job_name> "<prompt>" [vm_name] [zone]`
  `bash skills/low-net-survival/scripts/delegate.sh status|report [--target=vm|shell] <job_name> [vm_name] [zone]`
  *(Google transitioned Cloud Shell from `gemini` to `agy`. `delegate.sh` uses `agy -p ... --mode=plan --sandbox` by default, caps Cloud Shell at `--print-timeout=12m`, and requires `ALLOW_YOLO=1` for `--yolo` `--dangerously-skip-permissions` in disposable `/tmp` sandboxes only. Run `agy login` interactively on the remote host once first!)*
- **2G Git Patch Packer (`<5 KB` diff sync)**:
  `bash skills/low-net-survival/scripts/bundle.sh pack [repo_dir] [out.patch.gz]`
  `bash skills/low-net-survival/scripts/bundle.sh apply <patch.gz> [repo_dir]`
- **Tailscale + Mosh on `e2-micro` VM**:
  `bash skills/low-net-survival/scripts/tailscale-vm.sh [vm_name] [zone]`

## Offline-First & Train-Travel Tricks

1. **Decide before offloading:** Run `decide.sh` first. Lightweight edits/lint/unit-tests are faster and cheaper locally in AntiGem/Termux.
2. **Offload is optional—prefer offline on failure:** If a Cloud call fails with network timeout, quota limit, disk full, or auth/ToS update, **stop retrying**. Continue in offline AntiGem and only retry Cloud if the user insists.
3. **Long runs in AntiGem:** Recommend `/goal` for multi-step unattended local tasks, or `delegate.sh run --target=vm` so your `e2-micro` VM keeps working while the train enters a tunnel, then pull the `<2 KB` `report` when signal returns.
4. **Avoid heavy OAuth webpages on 2G:** Pre-warm tokens on Wi-Fi/4G (`wizard.sh --pre-warm`), **Publish** personal Drive OAuth apps (removes 7-day expiry), or use **GCP Service Account JSON keys** (`gcloud auth activate-service-account --key-file=sa.json`) for zero-browser `vm`/Drive auth.
5. **Tailscale + Mosh (2G truth):** Tailscale does not add raw Mbps, but preserves WireGuard identity across train cell-tower IP handoffs and stabilizes DNS. `mosh` gives zero-lag UDP typing. **Never run Tailscale or heartbeat/keep-alive daemons inside Google Cloud Shell** (drains 50 hr/week quota & risks ToS suspension).
