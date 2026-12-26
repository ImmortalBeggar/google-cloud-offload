---
name: google-cloud-offload
description: >-
  Offload heavy Android Gradle builds, Compose @Preview rendering, storage,
  Python/ML workloads, and persistent lightweight tasks from AntiGem/Termux to
  Google's free-tier services: Cloud Shell (shell), Google Drive (drive),
  Google Colab (colab), and GCP Always Free e2-micro VMs (vm). Includes an
  interactive setup wizard with workload profiles and 2G recovery tools.
---

# google-cloud-offload

Token-efficient, free-tier cloud offload for mobile/Termux developers.

## Setup Wizard (Run First)

1. Check environment status non-interactively (low token output):
   `bash skills/google-cloud-offload/scripts/wizard.sh --check`
2. If prompting the user to pick modules via `ask_question`, use clean unnumbered labels with **All of them (Recommended)** first (`All of them (Recommended)`, `Cloud Shell`, `Google Drive`, `Google Colab`, `GCP Always Free VM`), and optionally ask their primary workload profile (`android`, `ml-llm`, `scraping`, `general`) to pre-install matching cloud tools.
3. After user approval, install missing packages in one sitting and run one-time browser OAuth:
   - `bash skills/google-cloud-offload/scripts/wizard.sh --install-deps`
   - `bash skills/google-cloud-offload/scripts/wizard.sh --profile <android|ml-llm|scraping|general>`
   - `bash skills/google-cloud-offload/scripts/wizard.sh --auth-gcloud`
   - `bash skills/google-cloud-offload/scripts/wizard.sh --auth-drive`

## Submodules

- **`shell`** (Cloud Shell — Android builds & CLI):
  `probe` | `setup` | `setup-profile <type>` | `accounts` | `build-debug` | `build-release` (`ALLOW_REMOTE_KEYSTORE=1`) | `fetch-latest` | `find-pull <name> [dir]` | `preview --list` | `preview --fqn=<Fqn>` | `custom <gradle args...>` | `stop` | `clean-remote`
  Script: `bash skills/google-cloud-offload/scripts/shell.sh <action>`
- **`drive`** (Google Drive via `rclone`):
  `status` | `push <src> [dest]` | `push-tar <dir> [dest]` | `pull <src> [dest]` | `pull-tar <arc> [dest]` | `ls [dir]`
  Script: `bash skills/google-cloud-offload/scripts/drive.sh <action>`
- **`colab`** (Google Colab notebooks):
  `status` | `new-notebook [--gpu] <script.py> [out.ipynb]` | `push [--gpu] <file> [remote_dir]`
  Script: `bash skills/google-cloud-offload/scripts/colab.sh <action>`
- **`vm`** (GCP Always Free `e2-micro` VM — supports 2G detached jobs):
  `status` | `create [name] [zone]` | `start [name] [zone]` | `stop [name] [zone]` | `ssh [name] [zone]` | `exec <cmd> [name] [zone]` | `bg <job> <cmd> [name] [zone]` | `job-status <job> [name] [zone]` | `job-log <job> [name] [zone]`
  Script: `bash skills/google-cloud-offload/scripts/vm.sh <action>`
- **`research`** (Low-net check, resumable fetch, search & VM tunnels):
  `net-check` (<10 KB `OFFLINE`/`LOW_2G`/`GOOD`) | `fetch [--text] <url> [out]` (`aria2c -c`/`curl -C -`) | `search <pattern> [dir]` | `tunnel <reverse|local> <lp> <rp> [vm] [zone]`
  Script: `bash skills/google-cloud-offload/scripts/research.sh <action>`

## Agent Efficiency & Offline-First Fallback Rules

1. **Offload is optional—prefer offline on failure:** If `shell.sh` / `drive.sh` / `vm.sh` fails on 2G or prints `OFFLOAD_ERR=NETWORK | AUTH_OR_POLICY | QUOTA_EXCEEDED | DISK_FULL`, **stop immediately**. Explain the exact cause to the user, recommend doing the task with **offline/local AntiGem** tools (`./gradlew`, local Termux/chroot) to save tokens and data, and only offer Cloud recovery options (`GSHELL_ACCOUNT=...`, `shell.sh clean-remote`, `wizard.sh --auth-gcloud`, or retry later) if they want to retry Cloud.
2. **Low-network awareness:** If network feels sluggish, run `research.sh net-check` (<10 KB). On `LOW_2G`, avoid triggering browser OAuth (`--auth-gcloud`/`--auth-drive` load heavy JS pages—prefer pre-authed tokens, published Drive apps, or Service Account keys for `vm`/`drive`), use `GSH_TIMEOUT=90`, `vm.sh bg`, and `drive.sh push-tar`. On `OFFLINE`, stay offline.
3. **Probe once (with optional 2G cap):** Run `GSH_TIMEOUT=90 shell.sh probe` before `setup`. Skip `setup` if SDK is already present.
4. **Never read full logs:** On build failure, `shell.sh` prints the last 40 lines. Only inspect `./build/remote-outputs/last-build.log` with `tail -40` or `grep -E "ERROR|FAILURE"`.
5. **Never poll Cloud Shell:** Each `gcloud cloud-shell ssh` opens a tunnel. Run one build/command and wait. On a dropped 2G connection, run `shell.sh stop` then `shell.sh fetch-latest` (or `vm.sh bg` + `vm.sh job-status` for long tasks).
6. **Stop retry loops:** On OOM (`exit 137`), retry once with `shell.sh custom assembleDebug --no-daemon`; after 2 failures, switch to offline AntiGem or ask the user.

## Critical Warnings & Common Pitfalls

- **NEVER run heartbeat, keep-alive, or persistent server apps on Cloud Shell:** Doing so silently drains the user's ~50 hr/week free quota (locking them out for the week), risks account/Cloud Shell suspension for ToS abuse, and leaves zombie processes that cause Gradle OOMs. Always use `vm` (`e2-micro`) for persistent/always-on workloads.
- **Cloud Shell `$HOME` full / VM recycling:** `$HOME` (5 GB) is often 100% full; `shell.sh` routes all SDK/Gradle data to `/tmp` (~30 GB+ free). `/tmp` wipes when the VM recycles—re-run `shell.sh setup`. Rotate accounts with `GSHELL_ACCOUNT=<email>`.
- **Drive OAuth `Error 403: rate_limit_exceeded` / `access_denied`:** `rclone`'s shared global Client ID hit Google's sign-in rate limit (not a user limit). Fix permanently with a free GCP **Desktop app** OAuth client (enable Google Drive API + add your Gmail under **Audience → Test users** to avoid `access_denied`), then pass `GDRIVE_CLIENT_ID=... GDRIVE_CLIENT_SECRET=... wizard.sh --auth-drive`. All credentials stay local on each user's device (`~/.config/rclone`, `~/.config/gcloud`). **Testing vs. Published:** Testing mode expires refresh tokens after ~7 days (`rclone config reconnect gdrive:`); filling **Branding** + clicking **Publish app** on **Audience** (personal use, <100 users, click **Advanced → Continue** once) removes the 7-day expiry permanently.
- **Drive small-file throttling:** Always use `drive.sh push-tar` for directories instead of uploading many tiny files.
- **Colab & VM limits:** Colab disconnects after ~90 min idle / 12 hr max (save outputs to Drive). `shell`, `drive`, and `colab` require **no credit card**; `vm` (`e2-micro`) is Always Free in `us-west1`, `us-central1`, `us-east1` (`pd-standard` <= 30 GB) but requires GCP billing/card verification once on your project. `vm.sh create` blocks non-free zones unless `FORCE_NON_FREE_ZONE=1`.
