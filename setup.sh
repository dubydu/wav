#!/usr/bin/env bash
# Gets this project ready on a Linux machine, without sudo:
#   1. Ollama, the program that runs the model   -> ~/.local/ollama
#   2. Node, which runs the code in src/         -> ~/.local/node
#   3. the model                                 -> Ollama's own store, ~/.ollama
# The commands (ollama, node, npm, npx) are linked into ~/.local/bin.
# A step that is already done is skipped, and an interrupted download resumes.
#
#   ./setup.sh               the model named in config.env
#   ./setup.sh gemma3:12b    another model, which then becomes the project's model
#
# A model that Ollama can fetch by name is pulled: a name from https://ollama.com/library, or
# hf.co/<user>/<repo>:<quant> for a GGUF file on Hugging Face. A model that needs more than a
# pull has a recipe, models/<name>.sh, which is run instead: see models/qwen4-fable.sh.
set -euo pipefail
source "$(dirname "$(readlink -f "$0")")/lib.sh"

# What gets installed when it is missing. Both downloads are pinned to a release and checked
# against that release's published sha256, so the script installs the same thing every time.
OLLAMA_VERSION="0.40.25"
OLLAMA_SHA_X64="48dae470e2cf4a5d42d36dcf8a9364facef4bd277bf2a7a5e7518a9991d4ef99"
OLLAMA_SHA_ARM64="cdc2e8b70f6550fc42979eafc2dc1b8d1d2ed9343f430660696bb0a81027c373"
NODE_VERSION="26.15.1"   # an LTS release
NODE_SHA_X64="382e7f8a496c242fcfa2063d23d7904cb5b0629a6cb059e26548f047511e41ae"
NODE_SHA_ARM64="47740c479c839dec174bfffccda8207540211c4d33031759fa168472f2fa6420"
NODE_MIN="22.18.0"       # the first Node that runs TypeScript files as they are
NODE_DIR="${NODE_DIR:-$HOME/.local/node}"
BIN_DIR="${BIN_DIR:-$HOME/.local/bin}"

case "${1:-}" in -h|--help) sed -n '2,/^set -euo/{/^set -euo/d;s/^# \{0,1\}//;p}' "$0"; exit 0 ;; esac
[[ $# -le 1 ]] || die "usage: ./setup.sh [model]"
want="${1:-$MODEL}"
[[ "$want" =~ ^[A-Za-z0-9._:/-]+$ ]] || die "'$want' does not look like a model name"

for tool in curl sha256sum tar; do
  command -v "$tool" >/dev/null || die "$tool is needed and not installed"
done
case "$(uname -sm)" in
  "Linux x86_64")  ARCH=x64 ;;
  "Linux aarch64") ARCH=arm64 ;;
  *) ARCH="" ;;   # nothing can be installed here, but what is already installed still works
esac
need_linux() { [[ -n "$ARCH" ]] || die "this script can install $1 on Linux only ($(uname -sm) here). Install it yourself, then run this again."; }

# Commands are linked into BIN_DIR. When that is not on the PATH, it is for the rest of this
# run, and the last line of the output says how to make it so for good.
case ":$PATH:" in
  *":$BIN_DIR:"*) BIN_ON_PATH=yes ;;
  *) BIN_ON_PATH=""; export PATH="$BIN_DIR:$PATH" ;;
esac

# ---- 1. Ollama ----------------------------------------------------------------------------

if [[ -x "$OLLAMA_BIN" ]]; then
  echo "Ollama: $("$OLLAMA_BIN" --version 2>&1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | tail -n 1) at $OLLAMA_BIN"
else
  need_linux Ollama
  command -v zstd >/dev/null || die "zstd is needed to unpack Ollama (sudo apt install zstd)"
  if [[ "$ARCH" == x64 ]]; then asset=ollama-linux-amd64.tar.zst sha="$OLLAMA_SHA_X64"; else asset=ollama-linux-arm64.tar.zst sha="$OLLAMA_SHA_ARM64"; fi
  echo "Ollama: installing $OLLAMA_VERSION into $OLLAMA_DIR (a big download: it brings its own GPU libraries)"
  fetch "https://github.com/ollama/ollama/releases/download/v$OLLAMA_VERSION/$asset" "$DOWNLOADS/$asset" "$sha"
  mkdir -p "$OLLAMA_DIR"
  zstd -dc "$DOWNLOADS/$asset" | tar -x -C "$OLLAMA_DIR"
  rm -f "$DOWNLOADS/$asset"
  OLLAMA_BIN="$OLLAMA_DIR/bin/ollama"
  [[ -x "$OLLAMA_BIN" ]] || die "Ollama was unpacked, but $OLLAMA_BIN is not there"
  echo "Ollama: installed at $OLLAMA_BIN"
fi
# The command itself, for `ollama list` and `ollama rm`.
if ! command -v ollama >/dev/null; then
  mkdir -p "$BIN_DIR"
  ln -sfn "$OLLAMA_BIN" "$BIN_DIR/ollama"
  echo "Ollama: the command 'ollama' is now in $BIN_DIR"
fi

# ---- 2. Node ------------------------------------------------------------------------------

node_version() { node --version 2>/dev/null | sed 's/^v//'; }
if command -v node >/dev/null && at_least "$NODE_MIN" "$(node_version)"; then
  echo "Node: $(node_version) at $(command -v node)"
else
  need_linux Node
  command -v xz >/dev/null || die "xz is needed to unpack Node (sudo apt install xz-utils)"
  if [[ "$ARCH" == x64 ]]; then sha="$NODE_SHA_X64"; else sha="$NODE_SHA_ARM64"; fi
  name="node-v$NODE_VERSION-linux-$ARCH"
  echo "Node: installing $NODE_VERSION into $NODE_DIR"
  fetch "https://nodejs.org/dist/v$NODE_VERSION/$name.tar.xz" "$DOWNLOADS/$name.tar.xz" "$sha"
  mkdir -p "$NODE_DIR" "$BIN_DIR"
  rm -rf "${NODE_DIR:?}/$name"   # left over from an interrupted run
  tar -xJf "$DOWNLOADS/$name.tar.xz" -C "$NODE_DIR"
  rm -f "$DOWNLOADS/$name.tar.xz"
  # "current" is what the links in BIN_DIR point at, so a later version only moves this one link.
  ln -sfn "$name" "$NODE_DIR/current"
  for tool in "$NODE_DIR/current/bin/"*; do ln -sfn "$tool" "$BIN_DIR/$(basename "$tool")"; done
  hash -r
  at_least "$NODE_MIN" "$(node_version)" \
    || die "Node $NODE_VERSION is installed in $NODE_DIR, but 'node' still runs $(command -v node) ($(node_version)). Put $BIN_DIR first on your PATH."
  echo "Node: installed, $(node_version) at $(command -v node)"
fi

# TypeScript, for `npm run typecheck`. Running the code needs no packages at all.
if [[ ! -d "$ROOT/node_modules" ]]; then
  echo "Node: installing the project's development packages"
  ( cd "$ROOT" && npm install --no-fund --no-audit --loglevel=error )
fi

# ---- 3. the model -------------------------------------------------------------------------

"$ROOT/server" start quiet
export OLLAMA_HOST="$OLLAMA_ADDR"
recipe="$ROOT/models/${want%%:*}.sh"
if "$OLLAMA_BIN" show "$want" >/dev/null 2>&1; then
  echo "Model: $want is in Ollama"
elif [[ "$want" != */* && -f "$recipe" ]]; then
  echo "Model: $want is imported by models/$(basename "$recipe")"
  MODEL_NAME="$want" bash "$recipe"
else
  echo "Model: fetching $want"
  "$OLLAMA_BIN" pull "$want" \
    || die "Ollama could not fetch '$want'. Check the name: one from https://ollama.com/library, or hf.co/<user>/<repo>:<quant> for a GGUF file on Hugging Face."
fi

# A model that was asked for by name becomes the project's model.
current="$(sed -n 's/^MODEL=//p' "$ROOT/config.env" | tail -n 1)"
if [[ $# -eq 1 && "$current" != "$want" ]]; then
  sed -i "s|^MODEL=.*|MODEL=$want|" "$ROOT/config.env"
  echo "Model: config.env now says MODEL=$want (it was $current)"
fi

echo "Ready. Talk to $want with ./chat"
[[ -n "$BIN_ON_PATH" ]] || echo "One more step: $BIN_DIR is not on your PATH. Add this line to your shell's start file: export PATH=\"$BIN_DIR:\$PATH\""
