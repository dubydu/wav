#!/usr/bin/env bash
# Gets this machine ready to chat, without sudo:
#   1. llama, llama.cpp's own command (https://llama.app)   -> ~/.local/bin/llama
#   2. the model
#   3. the helper programs for web search and the browser, which mcp.json names
# A step that is already done is skipped, and an interrupted download resumes.
#
#   ./setup.sh            the model named in config.env
#   ./setup.sh <model>    another model, which then becomes the project's model
#
# <model> is a name from models/ (qwen4-fable, qwen4, inkling2-mini), a Hugging Face repo of GGUF
# files (user/repo or user/repo:quant) or the path of a .gguf file.
set -euo pipefail
source "$(dirname "$(readlink -f "$0")")/lib.sh"

case "${1:-}" in -h|--help) sed -n '2,/^set -euo/{/^set -euo/d;s/^# \{0,1\}//;p}' "$0"; exit 0 ;; esac
[[ $# -le 1 ]] || die "usage: ./setup.sh [model]"

# ---- 1. llama ------------------------------------------------------------------------------

if [[ ! -x "$LLAMA" ]]; then
  echo "llama: installing it with its own installer"
  command -v curl >/dev/null || die "curl is needed and not installed"
  curl -LsSf https://llama.app/install.sh | sh
  LLAMA="$HOME/.local/bin/llama"
  [[ -x "$LLAMA" ]] || die "the installer did not leave $LLAMA"
fi
echo "llama: $("$LLAMA" version 2>&1 | head -n 1)  (llama update gets a newer one)"

# ---- 2. the model --------------------------------------------------------------------------

MODEL="${1:-$MODEL}"
[[ "$MODEL" == *.gguf && -f "$MODEL" ]] && MODEL="$(realpath "$MODEL")"
load_model
if declare -F model_fetch >/dev/null; then
  model_fetch
elif [[ "${MODEL_ARGS[0]}" == -hf ]]; then
  "$LLAMA" download "${MODEL_ARGS[@]}" \
    || die "llama could not fetch '$MODEL'. Check the name: a Hugging Face repo that holds GGUF files, as user/repo or user/repo:quant."
fi
for file in "${MODEL_FILES[@]}"; do
  [[ -f "$file" ]] || die "$file is not there"
done

# A model that was asked for by name becomes the project's model.
current="$(sed -n 's/^MODEL=//p' "$ROOT/config.env" | tail -n 1)"
if [[ $# -eq 1 && "$MODEL" != "$current" ]]; then
  sed -i "s|^MODEL=.*|MODEL=$(printf '%s' "$MODEL" | sed 's/[\\&|]/\\&/g')|" "$ROOT/config.env"
  echo "model: config.env now says MODEL=$MODEL (it was $current)"
fi

# ---- 3. helpers for the browser chat -------------------------------------------------------
# mcp.json names them by where they are installed here. A new version: change the number and
# run this again.

SEARCH_HELPER=duckduckgo-mcp-server==0.7.0   # from PyPI: search DuckDuckGo, read a page as text
BROWSER_HELPER=@playwright/mcp@0.0.88        # from npm, by Microsoft: drives a browser

if [[ -n "$MCP" ]]; then
  search="$HELPERS_DIR/search" browser="$HELPERS_DIR/browser"
  if [[ "$(cat "$search/installed" 2>/dev/null)" != "$SEARCH_HELPER" ]]; then
    echo "search helper: installing $SEARCH_HELPER"
    python3 -m venv "$search" || die "python3 with its venv module is needed (on Ubuntu: sudo apt install python3-venv)"
    "$search/bin/pip" install --quiet --disable-pip-version-check "$SEARCH_HELPER"
    echo "$SEARCH_HELPER" > "$search/installed"
  fi
  echo "search helper: $SEARCH_HELPER"
  if [[ "$(cat "$browser/installed" 2>/dev/null)" != "$BROWSER_HELPER" ]]; then
    echo "browser helper: installing $BROWSER_HELPER"
    command -v npm >/dev/null || die "npm (it comes with Node, https://nodejs.org) is needed for the browser helper"
    mkdir -p "$browser"
    npm install --silent --no-fund --no-audit --prefix "$browser" "$BROWSER_HELPER"
    echo "$BROWSER_HELPER" > "$browser/installed"
  fi
  echo "browser helper: $BROWSER_HELPER"
  [[ -x /opt/google/chrome/chrome || -x /snap/bin/chromium ]] || echo "note: the browser helper needs Google Chrome, or Chromium from snap, and this machine has neither"
fi

echo "Ready. Talk to $MODEL with ./chat, or ./web for the browser chat"
