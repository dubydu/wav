# Sourced by the shell scripts here: the settings from config.env and a few shared helpers.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# A variable that is already set in the environment wins over config.env.
while IFS= read -r line || [[ -n "$line" ]]; do
  [[ "$line" =~ ^([A-Z_]+)=(.*)$ ]] || continue
  key="${BASH_REMATCH[1]}"
  value="${BASH_REMATCH[2]%$'\r'}"
  value="${value%"${value##*[![:space:]]}"}"   # no spaces at the end
  [[ -n "${!key+set}" ]] || printf -v "$key" '%s' "$value"
done < "$ROOT/config.env"
unset line key value
: "${MODEL:?MODEL is missing from config.env}" "${NUM_CTX:?NUM_CTX is missing from config.env}"
: "${OLLAMA_ADDR:?OLLAMA_ADDR is missing from config.env}" "${THINK:=true}"

# setup.sh installs Ollama into OLLAMA_DIR. An ollama that is already on the PATH works too.
OLLAMA_DIR="${OLLAMA_DIR:-$HOME/.local/ollama}"
if [[ -z "${OLLAMA_BIN:-}" ]]; then
  OLLAMA_BIN="$OLLAMA_DIR/bin/ollama"
  [[ -x "$OLLAMA_BIN" ]] || OLLAMA_BIN="$(command -v ollama || echo "$OLLAMA_BIN")"
fi
# Downloads wait here until they are installed.
DOWNLOADS="${WAV_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/wav}"
export MODEL NUM_CTX THINK OLLAMA_ADDR OLLAMA_DIR OLLAMA_BIN DOWNLOADS

die() { echo "$(basename "$0"): $*" >&2; exit 1; }

# at_least 22.18.0 26.15.1: is the second version the first one or newer?
at_least() { [[ "$(printf '%s\n' "$1" "$2" | sort -V | head -n 1)" == "$1" ]]; }

# fetch <url> <file> <sha256>: download a file and check it. A finished file is kept, and an
# interrupted download resumes on the next run.
fetch() {
  local url="$1" file="$2" sha="$3" rc=0
  if [[ -f "$file" ]]; then echo "have $(basename "$file")"; return; fi
  mkdir -p "$(dirname "$file")"
  echo "downloading $(basename "$file")"
  # -C - resumes a .part file. A .part that is already complete makes the server answer
  # "range not satisfiable", which curl reports as a failure, so the checksum decides.
  # --speed-limit gives up on a connection that went silent (a network or VPN change leaves it
  # hanging with no error), so that the retry can pick the download up again.
  curl -fL -C - --speed-limit 20000 --speed-time 30 --retry 8 --retry-all-errors --retry-delay 5 \
    --progress-bar -o "$file.part" "$url" || rc=$?
  echo "checking $(basename "$file")"
  if echo "$sha  $file.part" | sha256sum -c --status - 2>/dev/null; then
    mv "$file.part" "$file"
  elif [[ "$rc" != 0 ]]; then
    die "the download stopped (curl exit $rc); run this again to resume"
  else
    die "$(basename "$file") does not match its checksum; delete $file.part and run this again"
  fi
}
