#!/usr/bin/env bash
# toolkit.sh — Mobile AI researcher utilities:
#   check-deps                              Check optional packages (aria2, ripgrep, jq, mosh)
#   install-deps                            Install missing optional packages (only after user approval)
#   fetch [--text] <url> [out_file]         Resumable download (aria2c/curl) or clean HTML-to-text fetch
#   search <pattern> [dir]                  Fast code/text search (rg/grep)
#   find-pull <pattern> [local_dir]         gfetch-style search & pull across Cloud Shell ~ and /tmp
#   tunnel <reverse|local> <lp> <rp> [vm] [zone]
#                                           Encrypted SSH tunnel via Always Free e2-micro VM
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

resolve_account() {
  local gc="$1" acc="${GSHELL_ACCOUNT:-}"
  if [ -z "$acc" ]; then
    acc="$("$gc" config get-value core/account 2>/dev/null | tail -1 || true)"
  fi
  printf '%s' "$acc"
}

case "$ACTION" in
  check-deps)
    echo "Checking researcher toolkit dependencies:"
    missing=()
    for pair in "aria2c:aria2" "rg:ripgrep" "jq:jq" "mosh:mosh" "curl:curl" "python3:python3"; do
      cmd="${pair%%:*}"; pkg_name="${pair##*:}"
      if command -v "$cmd" >/dev/null 2>&1; then
        echo "  [OK]       $cmd"
      else
        echo "  [OPTIONAL] $cmd (package: $pkg_name)"
        missing+=("$pkg_name")
      fi
    done
    if [ "${#missing[@]}" -gt 0 ]; then
      echo
      echo "Optional packages available to install (ask user first): ${missing[*]}"
      echo "Install with: bash $0 install-deps"
    fi
    ;;
  install-deps)
    pkgs=()
    for pair in "aria2c:aria2" "rg:ripgrep" "jq:jq" "mosh:mosh" "curl:curl" "python3:python3"; do
      cmd="${pair%%:*}"; pkg_name="${pair##*:}"
      command -v "$cmd" >/dev/null 2>&1 || pkgs+=("$pkg_name")
    done
    if [ "${#pkgs[@]}" -eq 0 ]; then
      echo "All optional researcher packages are already installed."
      exit 0
    fi
    if command -v pkg >/dev/null 2>&1; then
      pkg install -y "${pkgs[@]}"
    elif command -v apt-get >/dev/null 2>&1; then
      sudo apt-get update && sudo apt-get install -y "${pkgs[@]}"
    elif command -v brew >/dev/null 2>&1; then
      brew install "${pkgs[@]}"
    else
      echo "Install manually: ${pkgs[*]}" >&2
      exit 2
    fi
    ;;
  fetch)
    TEXT_MODE=0
    if [ "${1:-}" = "--text" ]; then
      TEXT_MODE=1; shift
    fi
    URL="${1:?Usage: toolkit.sh fetch [--text] <url> [out_file]}"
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
        mkdir -p "$(dirname "$OUT")"
        aria2c -c -x 4 -s 4 -d "$(dirname "$OUT")" -o "$(basename "$OUT")" "$URL"
      else
        aria2c -c -x 4 -s 4 "$URL"
      fi
    else
      if [ -n "$OUT" ]; then
        mkdir -p "$(dirname "$OUT")"
        curl -fL -C - --retry 3 -o "$OUT" "$URL"
      else
        curl -fL -C - --retry 3 -O "$URL"
      fi
    fi
    ;;
  search)
    PATTERN="${1:?Usage: toolkit.sh search <pattern> [dir]}"
    DIR="${2:-.}"
    if command -v rg >/dev/null 2>&1; then
      rg -n --max-count 50 "$PATTERN" "$DIR"
    else
      grep -rn --exclude-dir=.git --exclude-dir=build --exclude-dir=node_modules "$PATTERN" "$DIR" | head -n 80
    fi
    ;;
  find-pull)
    PAT="${1:?Usage: toolkit.sh find-pull <filename_or_substring> [local_dir]}"
    DEST="${2:-.}"
    case "$PAT" in
      *\'*|*\"*|*\;*|*\$*) echo "ERROR: invalid characters in search pattern." >&2; exit 2 ;;
    esac
    GC="$(find_gcloud)"
    [ -n "$GC" ] || { echo "ERROR: gcloud not found." >&2; exit 2; }
    ACC="$(resolve_account "$GC")"
    [ -n "$ACC" ] || { echo "ERROR: no gcloud account found. Run: gcloud auth login" >&2; exit 2; }
    PROJ_FLAG=()
    CUR_PROJ="$("$GC" config get-value core/project 2>/dev/null | tail -1 || true)"
    [[ "$CUR_PROJ" =~ ^[0-9]+$ ]] && PROJ_FLAG=(--project="")
    MATCHES="$("$GC" ${PROJ_FLAG[@]+"${PROJ_FLAG[@]}"} cloud-shell ssh --account="$ACC" --authorize-session --command="find ~ /tmp -maxdepth 5 -type f -iname '*${PAT}*' ! -path '*/.git/*' ! -path '*/.cache/*' ! -path '*/node_modules/*' ! -path '*/.gradle/*' -printf '%s\t%p\n' 2>/dev/null | head -n 20" || true)"
    if [ -z "$MATCHES" ]; then
      echo "No remote files matching '$PAT' in ~ or /tmp." >&2
      exit 1
    fi
    COUNT="$(printf '%s\n' "$MATCHES" | wc -l | tr -d ' ')"
    if [ "$COUNT" -eq 1 ]; then
      mkdir -p "$DEST"
      SIZE_B="${MATCHES%%$'\t'*}"
      RFILE="${MATCHES#*$'\t'}"
      FNAME="$(basename "$RFILE")"
      echo "Pulling $RFILE ($SIZE_B bytes)..."
      TMP_B64="${TMPDIR:-/tmp}/.fp_$$.tmp"
      trap 'rm -f "$TMP_B64"' EXIT
      "$GC" ${PROJ_FLAG[@]+"${PROJ_FLAG[@]}"} cloud-shell ssh --account="$ACC" --authorize-session --command="echo @@B64BEGIN@@; base64 -w0 \"$RFILE\"; echo; echo @@B64END@@" > "$TMP_B64"
      python3 - "$TMP_B64" "$DEST/$FNAME" <<'PY'
import base64, sys
src, dst = sys.argv[1], sys.argv[2]
data = open(src, "r", errors="replace").read()
b = "".join(data.split("@@B64BEGIN@@", 1)[1].split("@@B64END@@", 1)[0].split())
open(dst, "wb").write(base64.b64decode(b, validate=False))
print(f"Saved {dst}")
PY
    else
      echo "Multiple matches ($COUNT) [bytes<TAB>path] — re-run with a more specific name:"
      printf '%s\n' "$MATCHES"
    fi
    ;;
  tunnel)
    DIR="${1:?Usage: toolkit.sh tunnel <reverse|local> <local_port> <remote_port> [vm_name] [zone]}"
    LPORT="${2:?Missing local_port}"
    RPORT="${3:?Missing remote_port}"
    VM_NAME="${4:-antigem-free-vm}"
    ZONE="${5:-us-west1-b}"
    GC="$(find_gcloud)"
    [ -n "$GC" ] || { echo "ERROR: gcloud not found." >&2; exit 2; }
    ACC="$(resolve_account "$GC")"
    ACC_FLAG=()
    [ -n "$ACC" ] && ACC_FLAG=(--account="$ACC")
    CUR_PROJ="${CLOUDSDK_CORE_PROJECT:-$("$GC" ${ACC_FLAG[@]+"${ACC_FLAG[@]}"} config get-value core/project 2>/dev/null | tail -1 || true)}"
    if [ -z "$CUR_PROJ" ] || [ "$CUR_PROJ" = "(unset)" ]; then
      echo "ERROR: no GCP project configured for VM tunnel (run: gcloud config set project <PROJECT_ID>)." >&2
      exit 2
    fi
    case "$DIR" in
      reverse)
        echo "Starting reverse SSH tunnel: VM($VM_NAME):$RPORT -> localhost:$LPORT (Ctrl+C to stop)"
        "$GC" ${ACC_FLAG[@]+"${ACC_FLAG[@]}"} compute ssh "$VM_NAME" --zone="$ZONE" -- -N -R "${RPORT}:127.0.0.1:${LPORT}"
        ;;
      local)
        echo "Starting local SSH forward: localhost:$LPORT -> VM($VM_NAME):$RPORT (Ctrl+C to stop)"
        "$GC" ${ACC_FLAG[@]+"${ACC_FLAG[@]}"} compute ssh "$VM_NAME" --zone="$ZONE" -- -N -L "${LPORT}:127.0.0.1:${RPORT}"
        ;;
      *)
        echo "Usage: toolkit.sh tunnel <reverse|local> <local_port> <remote_port> [vm_name] [zone]" >&2
        exit 2
        ;;
    esac
    ;;
  help|*)
    sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'
    ;;
esac
