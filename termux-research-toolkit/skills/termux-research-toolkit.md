---
name: termux-research-toolkit
description: >-
  Mobile AI researcher starter toolkit: resumable aria2c/curl downloads,
  clean HTML-to-text fetching (--text), fast code/doc search (rg/grep),
  gfetch-style Cloud Shell file finder/pull (find-pull), and encrypted SSH
  tunnels over GCP Always Free e2-micro VMs. Checks and asks before installing
  optional dependencies (aria2, ripgrep, jq, mosh).
---

# termux-research-toolkit

Modular researcher starter tools for mobile/Termux coding.

## Optional Dependencies (Ask User First)

1. Check what optional tools are installed (`aria2c`, `rg`, `jq`, `mosh`):
   `bash skills/termux-research-toolkit/scripts/toolkit.sh check-deps`
2. If the user wants the missing optional packages installed, run after approval:
   `bash skills/termux-research-toolkit/scripts/toolkit.sh install-deps`
   *(Note: `fetch` and `search` gracefully fall back to `curl` and `grep` even without optional packages.)*

## Commands

- **Resumable download or clean web text (`--text`)**:
  `bash skills/termux-research-toolkit/scripts/toolkit.sh fetch [--text] <url> [out_file]`
- **Fast code/text search**:
  `bash skills/termux-research-toolkit/scripts/toolkit.sh search <pattern> [dir]`
- **`gfetch`-style Cloud Shell file finder & pull**:
  `bash skills/termux-research-toolkit/scripts/toolkit.sh find-pull <filename_or_substring> [local_dir]`
- **Encrypted SSH tunnel via Always Free `e2-micro` VM** *(never use Cloud Shell for tunnels)*:
  `bash skills/termux-research-toolkit/scripts/toolkit.sh tunnel <reverse|local> <local_port> <remote_port> [vm_name] [zone]`
