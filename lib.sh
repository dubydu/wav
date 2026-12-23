# Sourced by the scripts here: the settings from config.env, and how llama loads the model.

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
: "${MODEL:?MODEL is missing from config.env}" "${CTX:?CTX is missing from config.env}"
: "${THINK_BUDGET:?THINK_BUDGET is missing from config.env}" "${NO_REPEATS:=on}" "${MULTILINE:=on}" "${TOOLS:=}" "${MCP:=}"

# llama is llama.cpp's own command (https://llama.app). setup.sh installs it.
LLAMA="${LLAMA:-$(command -v llama || echo "$HOME/.local/bin/llama")}"
# The files of a model that has a recipe in models/ are kept here.
MODELS_DIR="${WAV_MODELS:-${XDG_DATA_HOME:-$HOME/.local/share}/wav/models}"
# The helper programs that mcp.json names are installed here, by setup.sh.
HELPERS_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/wav/helpers"

die() { echo "$(basename "$0"): $*" >&2; exit 1; }

# load_model: sets MODEL_ARGS, the options that make llama load MODEL, MODEL_FILES, the files
# that have to be on disk for that, and MODEL_NAME, what the browser chat calls the model.
load_model() {
  MODEL_ARGS=() MODEL_FILES=() QUANTS=
  if [[ -f "$ROOT/models/$MODEL.sh" ]]; then
    source "$ROOT/models/$MODEL.sh"       # a recipe: it knows its files and its settings
    MODEL_NAME="$MODEL${QUANTS:+-$QUANT}"   # the page shows a build that ends a name as a tag
  elif [[ "$MODEL" == *.gguf ]]; then
    [[ -f "$MODEL" ]] || die "the model file $MODEL is not there"
    MODEL_ARGS=(-m "$MODEL") MODEL_NAME="$(basename "$MODEL" .gguf)"
  elif [[ "$MODEL" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+(:[A-Za-z0-9._-]+)?$ ]]; then
    MODEL_ARGS=(-hf "$MODEL") MODEL_NAME="$MODEL"   # a Hugging Face repo: llama downloads and keeps it
  else
    die "MODEL=$MODEL is not a name from models/, a Hugging Face repo (user/repo or user/repo:quant) or a .gguf file"
  fi
}

# llama_args: sets SETTINGS, the options that config.env stands for, and ARGS, what ./chat
# starts llama with: MODEL, then SETTINGS.
llama_args() {
  [[ -x "$LLAMA" ]] || die "llama is not installed yet; run ./setup.sh"
  load_model
  local file
  for file in "${MODEL_FILES[@]}"; do
    [[ -f "$file" ]] || die "$file is not there yet; ./setup.sh fetches it"
  done
  SETTINGS=(-c "$CTX" --reasoning-budget "$THINK_BUDGET")
  # llama's DRY sampler, set to leave alone everything but a word-for-word repeat of more than
  # 64 tokens (a few lines) from the last 1024.
  if [[ "$NO_REPEATS" == on ]]; then
    SETTINGS+=(--dry-multiplier 0.8 --dry-allowed-length 64 --dry-penalty-last-n 1024 --dry-sequence-breaker none)
  fi
  ARGS=("${MODEL_ARGS[@]}" "${SETTINGS[@]}")
  busy_gpu_note
}

# model_list: prints the models that ./web offers, as a file for llama's --models-preset. First
# SETTINGS, for all of them. Then every build that is on disk, of every recipe in models/, and
# MODEL if it has no recipe. llama loads MODEL as it starts. Call llama_args first.
model_list() {
  local first="$MODEL_NAME" recipe
  echo "[*]"
  preset_lines "${SETTINGS[@]}"
  for recipe in "$ROOT"/models/*.sh; do
    (
      MODEL="$(basename "$recipe" .sh)" QUANT=
      load_model                # for QUANTS, the builds that this recipe knows
      builds=($QUANTS)
      (( ${#builds[@]} )) || builds=("")
      for QUANT in "${builds[@]}"; do
        load_model
        for file in "${MODEL_FILES[@]}"; do
          [[ -f "$file" ]] || continue 2
        done
        model_entry "$first"
      done
    )
  done
  [[ -f "$ROOT/models/$MODEL.sh" ]] || model_entry "$first"
}

# model_entry <name>: one model of that file. The model called <name> is the one to load first.
model_entry() {
  printf '\n[%s]\n' "$MODEL_NAME"
  preset_lines "${MODEL_ARGS[@]}"
  [[ "$MODEL_NAME" != "$1" ]] || echo "load-on-startup = true"
}

# preset_lines <options>: llama's options as lines of that file: --temp 1.0 is "temp = 1.0".
preset_lines() {
  local name
  while (( $# )); do
    name="${1#-}"
    name="${name#-}"
    shift
    if (( $# )) && [[ "$1" != -* || "$1" =~ ^-[0-9.]+$ ]]; then
      echo "$name = $1"
      shift
    else
      echo "$name = true"       # an option that takes no value
    fi
  done
}

# What doesn't fit on the GPU runs on the CPU, several times slower, and llama doesn't say why.
busy_gpu_note() {
  command -v nvidia-smi >/dev/null || return 0
  local used total
  IFS=', ' read -r used total < <(nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader,nounits 2>/dev/null | head -n 1) || return 0
  [[ "$used" =~ ^[0-9]+$ && "$total" =~ ^[0-9]+$ ]] || return 0
  if (( used * 2 > total )); then
    echo "note: other programs hold $(( used / 1024 )) of the GPU's $(( total / 1024 )) GB (nvidia-smi lists them), so the model will be slow until they let go" >&2
  fi
}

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
