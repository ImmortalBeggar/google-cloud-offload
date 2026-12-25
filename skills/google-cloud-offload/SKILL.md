---
name: google-cloud-offload
description: >-
  Offload heavy Android Gradle builds, Compose @Preview rendering, storage,
  Python/ML workloads, and persistent lightweight tasks from AntiGem/Termux to
  Google's free-tier services: Cloud Shell (shell), Google Drive (drive),
  Google Colab (colab), and GCP Always Free e2-micro VMs (vm). Includes an
  interactive setup wizard.
---

# google-cloud-offload

Modular free-tier cloud offload for mobile/Termux developers.

## Setup Wizard

1. First run the non-interactive check to see what is missing:

```bash
bash skills/google-cloud-offload/scripts/wizard.sh --check
```

2. When asking the user which modules to enable via an interactive question tool (`ask_question`), use **clean unnumbered labels** (no `1)`/`5)` prefixes) and put **"All of them (Recommended)"** first:
   - `All of them (Recommended) — Cloud Shell, Google Drive, Google Colab, and GCP e2-micro VM`
   - `Cloud Shell — Android Gradle builds & Compose previews`
   - `Google Drive — rclone storage offload`
   - `Google Colab — Python/ML notebooks`
   - `GCP Always Free VM — persistent e2-micro Linux VM`

3. After user confirmation, install missing packages in one sitting and trigger one-time browser OAuth:

```bash
bash skills/google-cloud-offload/scripts/wizard.sh --install-deps
bash skills/google-cloud-offload/scripts/wizard.sh --auth-gcloud
bash skills/google-cloud-offload/scripts/wizard.sh --auth-drive
```

Or run the interactive terminal wizard directly: `bash skills/google-cloud-offload/scripts/wizard.sh`.

## Submodules

### 1. `shell` — Google Cloud Shell (Android Builds & CLI)
```bash
bash skills/google-cloud-offload/scripts/shell.sh probe
bash skills/google-cloud-offload/scripts/shell.sh setup
bash skills/google-cloud-offload/scripts/shell.sh build-debug
bash skills/google-cloud-offload/scripts/shell.sh build-release   # requires ALLOW_REMOTE_KEYSTORE=1
bash skills/google-cloud-offload/scripts/shell.sh preview --list
bash skills/google-cloud-offload/scripts/shell.sh custom testDebugUnitTest lint
bash skills/google-cloud-offload/scripts/shell.sh clean-remote
```

### 2. `drive` — Google Drive (`rclone` Storage Offload)
```bash
bash skills/google-cloud-offload/scripts/drive.sh status
bash skills/google-cloud-offload/scripts/drive.sh push <local_path> [remote_dir]
bash skills/google-cloud-offload/scripts/drive.sh pull <remote_path> [local_dir]
bash skills/google-cloud-offload/scripts/drive.sh ls [remote_dir]
```

### 3. `colab` — Google Colab (Python / ML / Research)
```bash
bash skills/google-cloud-offload/scripts/colab.sh status
bash skills/google-cloud-offload/scripts/colab.sh new-notebook <script.py> [output.ipynb]
```

### 4. `vm` — GCP Always Free `e2-micro` VM
```bash
bash skills/google-cloud-offload/scripts/vm.sh status
bash skills/google-cloud-offload/scripts/vm.sh create [name] [zone]
bash skills/google-cloud-offload/scripts/vm.sh start [name] [zone]
bash skills/google-cloud-offload/scripts/vm.sh stop [name] [zone]
bash skills/google-cloud-offload/scripts/vm.sh ssh [name] [zone]
```

## Free-Tier Limits, Common Pitfalls & Solutions

- **Cloud Shell (`shell`)**: Auto-suspends on exit/idle (~50 hr/week free); waking a suspended VM takes 10–30s (retry once if first `probe` times out). Never run persistent servers here (use `vm` instead). Even if `$HOME` (5 GB) is 100% full, `/tmp` has ~30 GB+ free (`shell.sh` uses `/tmp` automatically). If `/tmp` was wiped (`NO_SDK`), re-run `shell.sh setup`. Rotate accounts with `GSHELL_ACCOUNT=<email>`.
- **Google Drive (`drive`)**: Free API throttles many small file uploads—always batch directories with `drive.sh push-tar`. Switch remotes with `GDRIVE_REMOTE=<name>`. If `rclone` OAuth fails with `Error 403: rate_limit_exceeded`, that is `rclone`'s shared global Client ID hitting Google's sign-in rate limit (not a user limit); pass your own free GCP Desktop OAuth client via `GDRIVE_CLIENT_ID` and `GDRIVE_CLIENT_SECRET` to `wizard.sh --auth-drive`. On Termux, tap the printed `http://127.0.0.1:53682/...` URL if the browser doesn't auto-open.
- **Google Colab (`colab`)**: Disconnects after ~90 min idle / 12 hr max; save checkpoints and outputs to Google Drive.
- **GCP `e2-micro` (`vm`)**: Always Free applies only to `us-west1`, `us-central1`, or `us-east1` with `pd-standard` <= 30 GB (`vm.sh create` blocks other zones unless `FORCE_NON_FREE_ZONE=1`).

