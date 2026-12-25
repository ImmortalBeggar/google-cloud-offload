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

Run the interactive wizard first to check prerequisites and configure modules:

```bash
bash skills/google-cloud-offload/scripts/wizard.sh
```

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

## Free-Tier Limits, Tips & Troubleshooting

- **Cloud Shell (`shell`)**: Auto-suspends on exit/idle (~50 hr/week free). Never run persistent servers here (use `vm` instead). Even if `$HOME` (5 GB) is 100% full, `/tmp` has ~30 GB+ free for use-and-forget builds; `shell.sh` uses `/tmp` automatically. Rotate accounts with `GSHELL_ACCOUNT=<email>`.
- **Google Drive (`drive`)**: Free API throttles many small file uploads. Batch small files with `tar -czf` before `drive.sh push`. Switch remotes with `GDRIVE_REMOTE=<name>`.
- **Google Colab (`colab`)**: Disconnects after ~90 min idle / 12 hr max; save outputs to Drive.
- **GCP `e2-micro` (`vm`)**: Always Free applies only to `us-west1`, `us-central1`, `us-east1` with `pd-standard` <= 30 GB.

