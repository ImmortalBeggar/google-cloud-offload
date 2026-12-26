#!/usr/bin/env bash
# research.sh — Starter researcher utilities: resumable fetch (aria2c/curl),
# fast search (rg/grep), and encrypted SSH tunnels via Always Free e2-micro VM.
set -euo pipefail

ACTION="${1:-help}"
shift || true

find_gcloud() {
  if command -v gcloud >/dev/null 2>&1; then
    command -v gcloud
  elif [ -x "$HOME/google-cloud-sdk/bin/gcloud" ]; then
    echo "$HOME/google-cloud-sdk/bin/gcloud"
  else
    echo ""
  fi
}

case "$ACTION" in
  fetch)
    TEXT_MODE=0
    if [ "${1:-}" = "--text" ]; then
      TEXT_MODE=1; shift
    fi
    URL="${1:?Usage: research.sh fetch [--text] <url> [out_file]}"
    OUT="${2:-}"
    if [ "$TEXT_MODE" = "1" ]; then
      curl -fsSL --retry 3 --connect-timeout 15 "$URL" | python3 -c '
import html.parser, re, sys
class TextExtractor(html.parser.HTMLParser):
    def __init__(self):
        super().__init__()
        self.skip = False
        self.parts = []
    def handle_starttag(self, tag, attrs):
        if tag in ("script", "style", "noscript"):
            self.skip = True
    def handle_endtag(self, tag):
        if tag in ("script", "style", "noscript"):
            self.skip = False
        if tag in ("p", "div", "br", "li", "h1", "h2", "h3", "tr"):
            self.parts.append("\n")
    def handle_data(self, data):
        if not self.skip:
            self.parts.append(data)
p = TextExtractor()
p.feed(sys.stdin.read())
txt = re.sub(r"[ \t]+", " ", "".join(p.parts))
txt = re.sub(r"\n{3,}", "\n\n", txt).strip()
print(txt[:12000])
'
    elif command -v aria2c >/dev/null 2>&1; then
      if [ -n "$OUT" ]; then
        aria2c -c -x 4 -s 4 -d "$(dirname "$OUT")" -o "$(basename "$OUT")" "$URL"
      else
        aria2c -c -x 4 -s 4 "$URL"
      fi
    else
      if [ -n "$OUT" ]; then
        curl -fL -C - --retry 3 -o "$OUT" "$URL"
      else
        curl -fL -C - --retry 3 -O "$URL"
      fi
    fi
    ;;
  search)
    PATTERN="${1:?Usage: research.sh search <pattern> [dir]}"
    DIR="${2:-.}"
    if command -v rg >/dev/null 2>&1; then
      rg -n --max-count 50 "$PATTERN" "$DIR"
    else
      grep -rn --exclude-dir=.git --exclude-dir=build --exclude-dir=node_modules "$PATTERN" "$DIR" | head -n 80
    fi
    ;;
  tunnel)
    DIR="${1:?Usage: research.sh tunnel <reverse|local> <local_port> <remote_port> [vm_name] [zone]}"
    LPORT="${2:?Missing local_port}"
    RPORT="${3:?Missing remote_port}"
    VM_NAME="${4:-antigem-free-vm}"
    ZONE="${5:-us-west1-b}"
    GC="$(find_gcloud)"
    [ -n "$GC" ] || { echo "ERROR: gcloud not found." >&2; exit 2; }
    ACC="${GSHELL_ACCOUNT:-${GCLOUD_ACCOUNT:-}}"
    ACC_FLAG=()
    [ -n "$ACC" ] && ACC_FLAG=(--account="$ACC")
    case "$DIR" in
      reverse)
        echo "Starting reverse SSH tunnel: VM($VM_NAME):$RPORT -> localhost:$LPORT (Ctrl+C to stop)"
        "$GC" "${ACC_FLAG[@]}" compute ssh "$VM_NAME" --zone="$ZONE" -- -N -R "${RPORT}:127.0.0.1:${LPORT}"
        ;;
      local)
        echo "Starting local SSH forward: localhost:$LPORT -> VM($VM_NAME):$RPORT (Ctrl+C to stop)"
        "$GC" "${ACC_FLAG[@]}" compute ssh "$VM_NAME" --zone="$ZONE" -- -N -L "${LPORT}:127.0.0.1:${RPORT}"
        ;;
      *)
        echo "Usage: research.sh tunnel <reverse|local> <local_port> <remote_port> [vm_name] [zone]" >&2
        exit 2
        ;;
    esac
    ;;
  net-check)
    URL="${1:-https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip}"
    stats=""
    rc=0
    stats="$(curl -fsSL -r 0-65535 --max-filesize 131072 -o /dev/null --max-time 6 -w '%{time_connect} %{speed_download}' "$URL" 2>/dev/null)" || rc=$?
    if [ "$rc" -ne 0 ] || [ -z "$stats" ]; then
      echo "NET_MODE=OFFLINE"
      echo "RECOMMENDATION: Network unreachable. Use offline/local AntiGem tools; avoid Cloud calls and browser OAuth."
      return 10
    fi
    python3 - "$stats" <<'PY'
import sys
t_conn, spd = map(float, sys.argv[1].split())
kb_s = spd / 1024.0
if t_conn > 1.2 or kb_s < 32.0:
    print(f"NET_MODE=LOW_2G connect_s={t_conn:.2f} speed_kbs={kb_s:.1f}")
    print("RECOMMENDATION: Slow 2G link detected. Avoid heavy browser OAuth pages; use GSH_TIMEOUT=90, 'vm.sh bg' for long tasks, 'drive.sh push-tar' for archives, 'research.sh fetch --text', or fall back to offline AntiGem.")
else:
    print(f"NET_MODE=GOOD connect_s={t_conn:.2f} speed_kbs={kb_s:.1f}")
PY
    ;;
  help|*)
    cat <<'EOF'
Usage: research.sh <action> ...
  net-check [url]                     Tiny (<10 KB) network speed check (OFFLINE / LOW_2G / GOOD)
  fetch [--text] <url> [out_file]     Resumable download (aria2c/curl) or clean text fetch
  search <pattern> [dir]              Fast code/text search (rg/grep)
  tunnel <reverse|local> <lp> <rp> [vm] [zone]
                                      Encrypted SSH port-forward via Always Free e2-micro VM
EOF
    ;;
esac
