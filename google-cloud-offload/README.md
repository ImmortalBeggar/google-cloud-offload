<p align="center">
  <img src="icon.jpg" alt="Google Free-Tier Cloud Offload" width="200" />
</p>

<h1 align="center">Google Free-Tier Cloud Offload</h1>

<p align="center">
  <img src="https://img.shields.io/badge/version-1.3.0-blue.svg" alt="Version 1.3.0" />
  <img src="https://img.shields.io/badge/License-MIT-green.svg" alt="MIT License" />
  <img src="https://img.shields.io/badge/AntiGem-Plugin%20v3-purple.svg" alt="AntiGem Plugin" />
  <img src="https://img.shields.io/badge/Author-ImmortalBeggar-orange.svg" alt="Author" />
</p>

Compiling Android APKs on a phone drains battery, eats gigabytes of Gradle cache, and hits memory walls. **Google Free-Tier Cloud Offload** turns Google's official free-tier cloud resources into a fast, low-data build and storage co-pilot right inside AntiGem / Termux—while keeping every token and credential strictly on your own device.

**Author:** [ImmortalBeggar](https://github.com/ImmortalBeggar) · **License:** MIT

---

## Why Use It?

- **Save Phone Battery & Storage:** Push only source code (~few hundred KB, and only changed files via `sha256` delta sync on subsequent builds!) to Cloud Shell's 2 vCPU / 7 GB RAM VM and pull back just the finished APK.
- **Zero Lock-In, Zero Credentials Bundled:** Uses official `gcloud` and `rclone` OAuth flows on your own device.
- **Built for Real Mobile Networks:** Handles dropped 2G connections, classifies errors (`10`–`13`) so agents stop wasting tokens on hopeless retries, and recommends falling back to local AntiGem when offline is smarter.

---

## Previews & Architecture

<p align="center">
  <img src="assets/architecture-overview.png" alt="Google Free-Tier Cloud Offload Architecture" width="100%" />
</p>

<p align="center">
  <img src="assets/cli-screenshots.png" alt="Live CLI Previews and Screenshots" width="100%" />
</p>

---

## Modules at a Glance

| Module | Service | Free Tier | Card Needed? | Best For |
| :--- | :--- | :--- | :--- | :--- |
| `shell` | Google Cloud Shell | 2 vCPU, 7 GB RAM, `/tmp` overlay | **No** | Android Gradle builds, Compose `@Preview` PNGs, heavy CLI runs |
| `drive` | Google Drive (`rclone`) | 15 GB storage | **No** | Offloading APKs, Gradle caches (`save-cache`), datasets |
| `colab` | Google Colab | Free CPU / T4 GPU | **No** | Packaging `.py` scripts as GPU-ready `.ipynb` notebooks |
| `vm` | GCP Compute Engine (`e2-micro`) | Always Free (1 GB RAM, 30 GB disk in `us-west1`/`us-central1`/`us-east1`) | **Yes** *(once)* | Always-on webhooks, bots, and detached background jobs (`bg`) |

> *Companion plugins in the same repository:* [`low-net-survival`](../low-net-survival/) (2G speed check, zero-token offload decider, Tailscale + Mosh) and [`termux-research-toolkit`](../termux-research-toolkit/) (`aria2c` fetch, `rg` search, VM tunnels).

---

## Quick Start

### 1. Run the Setup Wizard
```bash
bash skills/google-cloud-offload/scripts/wizard.sh
```
Or run non-interactively (great for AI agents):
```bash
bash skills/google-cloud-offload/scripts/wizard.sh --check --json
bash skills/google-cloud-offload/scripts/wizard.sh --install-deps
bash skills/google-cloud-offload/scripts/wizard.sh --auth-gcloud
bash skills/google-cloud-offload/scripts/wizard.sh --auth-drive
bash skills/google-cloud-offload/scripts/wizard.sh --pre-warm
```

### 2. Everyday Examples
```bash
# Check Cloud Shell SDK & RAM, check local 7-day quota estimate, and build a debug APK
bash skills/google-cloud-offload/scripts/shell.sh quota
bash skills/google-cloud-offload/scripts/shell.sh probe
bash skills/google-cloud-offload/scripts/shell.sh setup
bash skills/google-cloud-offload/scripts/shell.sh build-debug

# Optional: auto-rotate across multiple Google accounts if one hits the 50h/week cap
GSHELL_ACCOUNTS="dev1@example.com,dev2@example.com" bash skills/google-cloud-offload/scripts/shell.sh build-debug

# Save or restore Gradle caches via Google Drive after Cloud Shell recycles /tmp
bash skills/google-cloud-offload/scripts/shell.sh save-cache
bash skills/google-cloud-offload/scripts/shell.sh restore-cache

# Bundle a folder as .tar.gz and upload to Drive (avoids small-file API limits)
bash skills/google-cloud-offload/scripts/drive.sh push-tar ./datasets

# Package a Python script as a GPU Colab notebook and push to Drive
bash skills/google-cloud-offload/scripts/colab.sh push --gpu train.py

# Run a long detached job on an Always Free e2-micro VM (safe if phone goes offline)
bash skills/google-cloud-offload/scripts/vm.sh bg train "python3 train.py"
bash skills/google-cloud-offload/scripts/vm.sh job-status train
```

---

## 2G / Train Travel & Recovery Features

- **Delta Sync (`shell.sh build-debug`):** Automatically hashes files locally and uploads only changed/deleted files once the remote tree exists (pass `FORCE_FULL_SYNC=1` to force a full sync).
- **Smart Error Codes (`OFFLOAD_ERR=...`):** Fails fast with clear exit codes so agents don't burn tokens retrying:
  - `10` (`NETWORK`) — 2G drop or `GSH_TIMEOUT=90` expired → run `shell.sh stop`, then `shell.sh fetch-latest` once signal returns (or build offline in AntiGem).
  - `11` (`AUTH_OR_POLICY`) — OAuth expired or Terms update needed → run `wizard.sh --auth-gcloud`.
  - `12` (`QUOTA_EXCEEDED`) — Weekly Cloud Shell quota reached → `GSHELL_ACCOUNTS=a@example.com,b@example.com` auto-rotates to your next account, or build locally.
  - `13` (`DISK_FULL`) — Remote `/tmp` full → run `shell.sh clean-remote`.
- **Local Quota Estimator (`shell.sh quota [--json]`):** Tracks local session durations over a 7-day rolling window in `~/.config/google-cloud-offload/usage.jsonl` and warns at `>= 40h` before you hit Google's ~50h/week cap (`shell.sh quota-reset [account]` clears history).
- **Orphaned Tunnel Cleanup (`shell.sh stop`):** Kills hung local `gcloud cloud-shell ssh` processes after a dropped connection so your phone saves battery and Cloud Shell auto-suspends to preserve weekly quota.

---

## Free-Tier Rules, Pitfalls & Solutions

### Google Cloud Shell (`shell`)
- **NEVER Run Heartbeat / Keep-Alive / Persistent Servers on Cloud Shell:** Doing so silently drains your ~50 hr/week quota, violates interactive-use terms, and causes Gradle OOMs (`exit 137`). Use `vm` (`e2-micro`) for persistent tasks.
- **5 GB `$HOME` Full → Automatic `/tmp` Routing:** `shell.sh` places SDKs and Gradle caches in `/tmp` (~30 GB+ overlay) so a full `$HOME` never breaks `sdkmanager` or builds.
- **First Wake-Up Takes 10–30s:** A suspended Cloud Shell VM needs 10–30s to boot; if `probe` times out once, wait 15s and retry (don't loop).
- **Gradle OOM (`exit 137`):** Re-run with `shell.sh custom assembleDebug --no-daemon`.

### Google Drive (`drive`) — Solving OAuth Errors

<p align="center">
  <img src="assets/oauth-setup-guide.png" alt="Own Google Drive OAuth Client Setup Guide" width="100%" />
</p>
- **Small-File Throttling:** Always bundle directories with `drive.sh push-tar <dir>` instead of uploading thousands of tiny files.
- **Fixing `Error 403: rate_limit_exceeded` & `access_denied`:**
  `rclone`'s built-in shared OAuth client is used globally and periodically hits Google's sign-in rate limit (and is being retired in 2026). Create your own free **Desktop app** OAuth Client ID once:
  1. In Google Cloud Console, select your project and enable **Google Drive API** under **APIs & Services → Library**.
  2. Under **Google Auth Platform → Audience → Test users**, add your email(s) and **Save** (prevents `Error 403: access_denied`).
  3. Under **Clients** (or **Credentials**), create a **Desktop app** OAuth client and run:
     ```bash
     GDRIVE_CLIENT_ID=<id> GDRIVE_CLIENT_SECRET=<secret> bash skills/google-cloud-offload/scripts/wizard.sh --auth-drive
     ```
- **Testing (7-Day) vs. Published App (Your Choice):**
  - **Testing mode:** Simpler setup, but Google expires refresh tokens every ~7 days (`rclone config reconnect gdrive:` re-authorizes in one tap).
  - **Published ("In production"):** Fill basic **Branding** fields and click **Publish app** on **Audience** (no Google verification needed for personal use under 100 users; tap **Advanced → Continue** once on first login). Removes the 7-day expiry permanently—ideal for 2G travel!

### Google Colab (`colab`)
- **Session Timeouts:** Free runtimes disconnect after ~90 min idle or 12 hours max. Mount Drive (`drive.mount('/content/drive')`) to persist checkpoints.

### GCP `e2-micro` (`vm`)
- **Billing Verification Required Once:** Unlike `shell`, `drive`, and `colab` (which need **no credit card**), Compute Engine requires a Billing Account linked to your GCP project before `vm.sh create` will work.
- **Always Free Guard:** Only `e2-micro` in `us-west1`, `us-central1`, or `us-east1` with `pd-standard` <= 30 GB (and <= 1 GB/month egress) is Always Free. `vm.sh create` blocks other zones unless `FORCE_NON_FREE_ZONE=1` is set.

---

## Privacy & Disclaimer

- **Your Credentials Stay Strictly Local:** No API keys, OAuth client secrets, or tokens are shipped in this plugin. Every user authenticates locally on their own device (`~/.config/gcloud`, `~/.config/rclone/rclone.conf`).
- **Independent Community Project:** Not affiliated with, sponsored by, or endorsed by Google LLC.
