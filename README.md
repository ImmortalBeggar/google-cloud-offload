<p align="center">
  <img src="google-cloud-offload/icon.jpg" alt="Google Free-Tier Cloud Offload" width="220" />
</p>

<h1 align="center">Google Free-Tier Cloud Offload</h1>

<p align="center">
  <img src="https://img.shields.io/badge/License-MIT-green.svg" alt="MIT License" />
  <img src="https://img.shields.io/badge/AntiGem-Plugin%20v3-blue.svg" alt="AntiGem Plugin" />
  <img src="https://img.shields.io/badge/Author-ImmortalBeggar-orange.svg" alt="Author" />
</p>

Offload heavy builds, compute, and storage from your phone (AntiGem / Termux) to Google's official free-tier cloud resources—saving battery, RAM, and local storage.

**Author:** [ImmortalBeggar](https://github.com/ImmortalBeggar)  
**License:** MIT

## Plugins in This Repository

| Plugin | Version | Badges | Focus |
| :--- | :--- | :--- | :--- |
| [`google-cloud-offload`](google-cloud-offload/) | `1.3.0` | ![v1.3.0](https://img.shields.io/badge/google--cloud--offload-v1.3.0-blue.svg) | Cloud Shell builds (2G delta sync, quota estimator, multi-account rotation, cache save/restore), Google Drive (`rclone`), Colab notebooks, Always Free `e2-micro` VM, setup wizard & `--pre-warm` |
| [`low-net-survival`](low-net-survival/) | `1.1.0` | ![v1.1.0](https://img.shields.io/badge/low--net--survival-v1.1.0-orange.svg) | Zero-token `decide.sh`, `<= 64 KB` `net-check.sh`, detached Gemini CLI `delegate.sh`, `bundle.sh` 2G patches, Tailscale + Mosh VM setup |
| [`termux-research-toolkit`](termux-research-toolkit/) | `1.0.0` | ![v1.0.0](https://img.shields.io/badge/termux--research--toolkit-v1.0.0-purple.svg) | Resumable `aria2c`/`curl` fetch, `--text` HTML extractor, `rg`/`grep` search, `gfetch`-style `find-pull`, VM SSH tunnels (with optional dependency prompt) |

## Previews & Live CLI Screenshots

<p align="center">
  <img src="google-cloud-offload/assets/architecture-overview.png" alt="Architecture Overview" width="100%" />
</p>

<p align="center">
  <img src="google-cloud-offload/assets/cli-screenshots.png" alt="Live CLI Previews and Screenshots" width="100%" />
</p>

<p align="center">
  <img src="low-net-survival/assets/survival-flow.png" alt="Low-Network 2G Decision Flow" width="100%" />
</p>

## Workload Profiles & Slow-Network (2G) Mode

- **Workload Profiles (`wizard.sh --profile <android|ml-llm|scraping|general>`):** Recommends and pre-installs matching cloud toolsets (Android SDK, Python ML venv, scraping tools like `httpx`/`beautifulsoup4`, or CLI utilities) so your cloud environment is ready on first use and evolves with what you build.
- **Slow / Spotty Network (2G / Train Travel) & Graceful Offline Fallback:**
  - **Low-Network Speed Detection (`low-net-survival/skills/low-net-survival/scripts/net-check.sh` & `decide.sh`):** Uses `<= 64 KB` to classify your link (`OFFLINE`, `LOW_2G`, or `GOOD`) and picks local vs cloud with zero LLM tokens before burning data.
  - **Rainy-Day Auth Insurance (`wizard.sh --pre-warm` & `--set-sa-key`):** Run `--pre-warm` on fast Wi-Fi/4G to refresh and verify all `gcloud` and Drive tokens before traveling, or register a GCP Service Account JSON key for zero-browser `vm` auth.
  - **Tailscale + Mosh on `vm` (`low-net-survival/skills/low-net-survival/scripts/tailscale-vm.sh`):** Installs Tailscale + `mosh` on your Always Free `e2-micro` VM (pairs with the Tailscale Android app). *2G truth:* Tailscale does not increase raw cellular bandwidth, but it eliminates DNS timeouts and cell-tower IP-handoff SSH drops (and `mosh` gives zero-lag UDP terminal typing). *(Do not run Tailscale inside Cloud Shell.)*
  - **Avoid Heavy OAuth Webpages on 2G:** Google's `accounts.google.com` OAuth page is multi-MB JS—pre-authenticate `gcloud` and `rclone` on Wi-Fi/4G, and **Publish** your personal Drive OAuth app so refresh tokens don't expire every 7 days on a train. For `vm` and shared Drive folders, Service Account JSON keys (`gcloud auth activate-service-account --key-file=sa.json`) authenticate offline with zero browser pages.
  - **Smart Error Detection (`OFFLOAD_ERR=...`) & Auto-Rotation:** `shell.sh` classifies Cloud failures (`NETWORK`, `AUTH_OR_POLICY`, `QUOTA_EXCEEDED`, `DISK_FULL`) with exit codes `10`–`13` so agents stop immediately instead of wasting tokens/data retrying, tracks local 7-day hours via `shell.sh quota [--json]`, and auto-rotates across `GSHELL_ACCOUNTS=dev1@example.com,dev2@example.com` on quota hits.
  - **`shell.sh stop`:** Kills orphaned local `gcloud cloud-shell ssh` tunnels after a dropped connection so your phone saves battery and Cloud Shell auto-suspends to preserve weekly quota.
  - **`shell.sh fetch-latest` & `shell.sh find-pull <name>`:** If your SSH connection drops during a Cloud Shell build or you need a file from `~` / `/tmp`, reconnect and pull the finished log/APK or search & pull in one command.
  - **`vm.sh bg <job> <cmd>` + `vm.sh job-status <job>`:** Runs long tasks detached (`nohup`) on your Always Free `e2-micro` VM so they finish even if your phone goes offline, then fetches a compact status + log-tail report.
  - **`termux-research-toolkit` (`toolkit.sh fetch <url>`):** Uses `aria2c -c` / `curl -C -` for resumable downloads over unstable mobile connections, plus `search`, `find-pull`, and VM SSH tunnels.

## Motivation

Mobile-first and Termux developers shouldn't need an expensive laptop or desktop to compile Android apps, run Python/ML experiments, or keep lightweight tools online. This plugin turns Google's official free-tier services into a seamless, AI-friendly offload layer right from your phone.

## Modules

| Module | Service | Free Tier | Card Required? | Best For |
| :--- | :--- | :--- | :--- | :--- |
| `shell` | Google Cloud Shell | 2 vCPU, 7 GB RAM, `/tmp` overlay | **No** | Android Gradle builds, Compose `@Preview` rendering, heavy CLI tasks |
| `drive` | Google Drive (`rclone`) | 15 GB storage | **No** | Offloading APKs, Gradle caches, datasets, and backups |
| `colab` | Google Colab | Free CPU / T4 GPU | **No** | Python/ML/research scripts & notebooks |
| `vm` | GCP Compute Engine (`e2-micro`) | Always Free (1 GB RAM, 30 GB disk in `us-west1`/`us-central1`/`us-east1`) | **Yes** (GCP billing verification) | Persistent lightweight Linux VM, webhooks, always-on services, SSH tunnels |
| `research` | Local/VM Researcher Utilities | Built-in (`aria2c`/`curl`, `rg`/`grep`, SSH `-R`/`-L`) | **No** (except VM tunnels) | Resumable downloads, clean HTML-to-text fetch, fast search, VM reverse tunnels |

## Quick Start

Run the interactive setup wizard:

```bash
bash skills/google-cloud-offload/scripts/wizard.sh
```

The wizard checks your local tools (`gcloud`, `rclone`, `tar`, `gzip`, `base64`), verifies authentication, and walks you through enabling only the modules you need.

## Free-Tier Limits, Common Pitfalls & Solutions

### Google Cloud Shell (`shell`)
- **NEVER Run Heartbeat / Keep-Alive / Persistent Servers on Cloud Shell:**
  - Silently drains your ~50 hr/week free quota and can lock you out of Cloud Shell for the rest of the week.
  - Violates Cloud Shell's interactive-use terms and risks service suspension on your Google account.
  - Leaves background processes eating the 7 GB RAM limit, causing Gradle builds to OOM (`exit 137`).
  - **Use `vm` (`e2-micro` Always Free)** instead for bots, webhooks, or always-on services.
- **Quota & Auto-Suspend:** Cloud Shell auto-suspends when idle or on exit to preserve your weekly quota.
- **First SSH Takes 10–30s / Times Out:** A suspended Cloud Shell VM needs 10–30 seconds to wake up. If the first `probe` times out, wait ~15s and retry once (don't loop).
- **Gradle OOM (`exit 137`):** Run `shell.sh custom assembleDebug --no-daemon` to free daemon RAM.
- **`$HOME` Full (5 GB limit) → Use `/tmp`:** Even if `$HOME` is 100% full (which breaks `sdkmanager` and `java` prefs), `/tmp` lives on a much larger overlay (~30 GB+ free) and works great for "use-and-forget" builds. `shell.sh` automatically targets `/tmp/rmt/`, `/tmp/android-sdk/`, and `/tmp/gradle-home/`.
- **VM Recycling (`NO_SDK`):** `/tmp` is wiped when the Cloud Shell VM recycles after long idle periods. Re-running `shell.sh setup` is idempotent and restores the Android SDK cleanly.
- **Multi-Account Chaining & Quota Tracking:** Pass `GSHELL_ACCOUNTS="dev1@example.com,dev2@example.com"` to skip quota-limited accounts (`<24h`) and auto-rotate on exit `12`, and run `shell.sh quota [--json]` to check local 7-day rolling usage.

### Google Drive (`drive`)

<p align="center">
  <img src="google-cloud-offload/assets/oauth-setup-guide.png" alt="Own Google Drive OAuth Client Setup Guide" width="100%" />
</p>
- **API Rate Limits on Small Files:** Google Drive's free API throttles rapid creation of many small files. Use `drive.sh push-tar <dir>` to bundle them into a single `.tar.gz` before uploading.
- **`Error 403: rate_limit_exceeded` during OAuth:** This is **not** your personal account limit—`rclone`'s built-in shared OAuth Client ID is used globally and periodically hits Google's sign-in rate limit (and is being retired in 2026). Fix it permanently by creating a free **Desktop app** OAuth Client ID in Google Cloud Console:
  1. Select your project, enable **Google Drive API** under **APIs & Services → Library**.
  2. Under **Google Auth Platform → Audience → Test users**, add your Gmail(s) and **Save** (prevents `Error 403: access_denied` while the app is in Testing mode).
  3. Under **Clients** (or **Credentials**), create a **Desktop app** OAuth client and run:
  ```bash
  GDRIVE_CLIENT_ID=<id> GDRIVE_CLIENT_SECRET=<secret> bash skills/google-cloud-offload/scripts/wizard.sh --auth-drive
  ```
- **Browser Doesn't Auto-Open on Termux:** Tap or paste the `http://127.0.0.1:53682/auth?...` URL printed by `wizard.sh --auth-drive` directly into your phone browser.
- **Multiple Accounts:** Set `GDRIVE_REMOTE=gdrive2` to target a different `rclone` remote.

### Google Colab (`colab`)
- **Session Timeouts:** Free Colab runtimes disconnect after ~90 minutes idle or 12 hours max. Mount Drive (`drive.mount('/content/drive')`) and save checkpoints/outputs there so nothing is lost.

### GCP `e2-micro` (`vm`)
- **Billing / Card Verification Required Once:** Unlike Cloud Shell, Drive, and Colab (which need **no credit card**), Google Cloud Compute Engine requires an active **Billing Account (card verification)** on your GCP project before `vm.sh create` will work—even for Always Free `e2-micro` VMs. If you don't have a card, stick to `shell`, `drive`, `colab`, and `research`.
- **Always Free Rules (Avoid Accidental Billing):** Only `e2-micro` in `us-west1`, `us-central1`, or `us-east1` with `pd-standard` <= 30 GB (and <= 1 GB/month egress) qualifies for the Always Free tier. `vm.sh create` blocks non-free zones by default unless `FORCE_NON_FREE_ZONE=1` is set.

## Disclaimer & Privacy

- **Independent Project:** Not affiliated with, sponsored by, or endorsed by Google LLC. Uses official Google CLIs and standard OAuth flows within each user's own account and free-tier quotas.
- **Your Credentials Stay Private & Local:** No API keys, OAuth client secrets, or tokens are bundled in this plugin. Every user authenticates locally on their own device (`~/.config/gcloud` for `shell`/`vm`/`preview`, and `~/.config/rclone/rclone.conf` for `drive`).
- **7-Day Testing Token vs. Published App (Your Choice):**
  - **Stay in *Testing* (simpler setup):** No Branding setup required, but Google expires refresh tokens roughly every **7 days**. Just run `rclone config reconnect gdrive:` (or `wizard.sh --auth-drive`) to re-tap in seconds.
  - **Click *Publish app* ("In production" — recommended for daily use):** Fill in the basic **Branding** fields (App name + your email) and click **Publish app** on **Audience** (no Google verification review needed for personal use under the 100-user cap). This removes the 7-day expiry permanently—on first sign-in, tap **Advanced → Go to \<app\> (unsafe) → Continue**.


