# Google Free-Tier Cloud Offload

Offload heavy builds, compute, and storage from your phone (AntiGem / Termux) to Google's official free-tier cloud resources—saving battery, RAM, and local storage.

**Author:** [ImmortalBeggar](https://github.com/ImmortalBeggar)  
**License:** MIT

## Motivation

Mobile-first and Termux developers shouldn't need an expensive laptop or desktop to compile Android apps, run Python/ML experiments, or keep lightweight tools online. This plugin turns Google's official free-tier services into a seamless, AI-friendly offload layer right from your phone.

## Modules

| Module | Service | Free Tier | Best For |
| :--- | :--- | :--- | :--- |
| `shell` | Google Cloud Shell | 2 vCPU, 7 GB RAM, `/tmp` overlay | Android Gradle builds, Compose `@Preview` rendering, heavy CLI tasks |
| `drive` | Google Drive (`rclone`) | 15 GB storage | Offloading APKs, Gradle caches, datasets, and backups |
| `colab` | Google Colab | Free CPU / T4 GPU | Python/ML/research scripts & notebooks |
| `vm` | GCP Compute Engine (`e2-micro`) | Always Free (1 GB RAM, 30 GB disk in `us-west1`/`us-central1`/`us-east1`) | Persistent lightweight Linux VM, webhooks, always-on services |

## Quick Start

Run the interactive setup wizard:

```bash
bash skills/google-cloud-offload/scripts/wizard.sh
```

The wizard checks your local tools (`gcloud`, `rclone`, `tar`, `gzip`, `base64`), verifies authentication, and walks you through enabling only the modules you need.

## Free-Tier Limits, Tips & Troubleshooting

### Google Cloud Shell (`shell`)
- **Quota & Auto-Suspend:** Cloud Shell gives ~50 hours/week free and auto-suspends when idle or on exit to preserve your quota. **Do not run persistent servers** here—use `vm` (`e2-micro`) for always-on tasks.
- **`$HOME` Full (5 GB limit) → Use `/tmp`:** Even if `$HOME` is 100% full, `/tmp` lives on a much larger overlay (~30 GB+ free) and works great for "use-and-forget" builds. `shell.sh` automatically targets `/tmp/rmt/`, `/tmp/android-sdk/`, and `/tmp/gradle-home/`.
- **VM Recycling:** `/tmp` is wiped when the Cloud Shell VM recycles after long idle periods. Re-running `shell.sh setup` is idempotent and restores the Android SDK cleanly.
- **Multi-Account Chaining:** Pass `GSHELL_ACCOUNT=user@example.com` to rotate accounts if one hits its weekly quota.

### Google Drive (`drive`)
- **Rate Limits:** Google Drive's free API throttles rapid creation of many small files. **Always `tar -czf` small files into a single archive** before `drive.sh push` (or use `drive.sh push-tar`) instead of uploading thousands of tiny files.
- **`Error 403: rate_limit_exceeded` during OAuth:** `rclone`'s built-in shared OAuth client sometimes hits Google's global sign-in rate limit. Fix it permanently by creating a free **Desktop App** OAuth Client ID in Google Cloud Console (enable *Google Drive API*, add yourself as a Test User) and running:
  ```bash
  GDRIVE_CLIENT_ID=<id> GDRIVE_CLIENT_SECRET=<secret> bash skills/google-cloud-offload/scripts/wizard.sh --auth-drive
  ```
- **Multiple Accounts:** Set `GDRIVE_REMOTE=gdrive2` to target a different `rclone` remote.

### Google Colab (`colab`)
- **Session Timeouts:** Free Colab runtimes disconnect after ~90 minutes idle or 12 hours max. Save checkpoints and outputs to Google Drive.

### GCP `e2-micro` (`vm`)
- **Always Free Rules:** Only `e2-micro` in `us-west1`, `us-central1`, or `us-east1` with `pd-standard` <= 30 GB qualifies for the Always Free tier.

## Disclaimer

This is an independent, MIT-licensed community project and is not affiliated with, sponsored by, or endorsed by Google LLC. It uses official Google CLIs and standard OAuth flows within each user's own account and free-tier quotas.


