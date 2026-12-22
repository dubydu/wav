#!/usr/bin/env bash
# Recipe for qwen4-fable: ./setup.sh runs this when the model is not in Ollama yet.
#   ./setup.sh qwen4-fable
#   QUANT=IQ2_XS ./setup.sh qwen4-fable    another build, see the table below
#
# The model is https://huggingface.co/banyohavlusu23/Qwen4-35B-A3B-Fable-5-Coding-Distilled-GGUF
# (Qwen4-35B-A3B fine-tuned on coding and debugging traces). `ollama pull hf.co/...` can't load
# it: Qwen4-35B-A3B keeps a big embedding table (the "engram" table) that these GGUF files leave
# out, and Ollama can't take it from a second file. So this downloads a build and the table,
# joins them into one split GGUF with the model repo's make_ollama.py (it rewrites the headers
# only) and imports the pair with `ollama create`.
#
#   QUANT     download   the model card suggests it for
#   Q4_K_M    22.0 GB    24 GB GPU
#   IQ4_XS    19.7 GB    20 GB GPU
#   Q3_K_M    17.4 GB    16 GB GPU (default)
#   IQ2_XS    14.7 GB    12-16 GB GPU
#   IQ2_XXS   13.7 GB    12-16 GB GPU
# Every build also needs the 11.5 GB engram table. Whatever doesn't fit on the GPU runs from
# system RAM, slower. The import needs about three times the download in free disk space for a
# while; the downloads are deleted at the end (KEEP_DOWNLOADS=1 keeps them).
#
# A recipe for another model follows the same contract: the Ollama server is running at
# OLLAMA_ADDR, and the recipe ends with the model in Ollama under the name MODEL_NAME.
set -euo pipefail
source "$(dirname "$(readlink -f "$0")")/../lib.sh"

QUANT="${QUANT:-Q3_K_M}"
MODEL_NAME="${MODEL_NAME:-qwen4-fable}"
CACHE="$DOWNLOADS/qwen4-fable"
OLLAMA_MIN="0.40.21"   # the first Ollama that reads Qwen4

# Everything is pinned to a commit and checked against a sha256, so a later change to either
# Hugging Face repo can't alter what gets imported, or the script that is run here.
HF="https://huggingface.co"
MODEL_REPO="banyohavlusu23/Qwen4-35B-A3B-Fable-5-Coding-Distilled-GGUF"
MODEL_REV="bc7cb792152134294667bfa476e4144360b59ab1"
ENGRAM_REPO="unsloth/Qwen4-35B-A3B-GGUF"
ENGRAM_REV="3260a77d6f04ad2a5b227b1915b6a1d148140fad"
ENGRAM_FILE="Qwen4-35B-A3B-engram-IQ4_NL.gguf_file"
ENGRAM_SHA="da740466adc6ca45106b7bb1612a6f47be3c0079364be382c299aa001287ba2b"
PAIR_SCRIPT_SHA="1b02b6d788ef7d314d6583f4f533befa94fd5452909dbd2b58d43e81ec571dd9"

case "$QUANT" in
  Q8_0)    QUANT_SHA="ea0c8acee4956d221c2f203792110028f823dcc4d6adf0991fff36909cde6fb0" ;;
  Q6_K)    QUANT_SHA="ecd4da3fd81108077b8f48923beaf2a81df18f1574b5000f110eb6e01f68c2a0" ;;
  Q4_K_M)  QUANT_SHA="a4190e24de5923275d6521e2587f9408b363cafb4348f3d8f4f2ab4f203cf00d" ;;
  IQ4_XS)  QUANT_SHA="0b0380138afc7b992d0b6b1be3063d05e8f17a9a126689e6549c0f0d2a71816f" ;;
  Q3_K_M)  QUANT_SHA="3ebea1bd5c59baa17f451a31b018d7f7daa7c7cebb183f036390ea5eade1c327" ;;
  IQ2_XS)  QUANT_SHA="44f7736ceebc7245ad325a9150fac96203b2d034b20aaeea9fc9537aa7b1c18f" ;;
  IQ2_XXS) QUANT_SHA="7005492cfb9ce10ec23e829ee9b6f3b91759ac2a7f606e59b12179029858699b" ;;
  *) die "unknown QUANT '$QUANT' (Q8_0, Q6_K, Q4_K_M, IQ4_XS, Q3_K_M, IQ2_XS or IQ2_XXS)" ;;
esac
QUANT_FILE="Qwen4-35B-A3B-Fable-5-Coding-Distilled-GGUF-$QUANT.gguf"

# ---- checks, before 29 GB of downloads -----------------------------------------------------

command -v python3 >/dev/null || die "python3 is needed to join the model's files and is not installed"
[[ -x "$OLLAMA_BIN" ]] || die "Ollama is not installed yet; run ./setup.sh"
have="$("$OLLAMA_BIN" --version 2>&1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | tail -n 1)"
at_least "$OLLAMA_MIN" "$have" || die "Ollama $have is too old for Qwen4; $OLLAMA_MIN or newer is needed"
export OLLAMA_HOST="$OLLAMA_ADDR"
curl -s -m 2 "http://$OLLAMA_ADDR/api/version" >/dev/null || die "the Ollama server is not running; start it with ./server start"
if "$OLLAMA_BIN" show "$MODEL_NAME" >/dev/null 2>&1; then
  echo "$MODEL_NAME is already in Ollama. To import it again, first run: $OLLAMA_BIN rm $MODEL_NAME"
  exit 0
fi

# ---- download ------------------------------------------------------------------------------

fetch "$HF/$MODEL_REPO/resolve/$MODEL_REV/make_ollama.py" "$CACHE/make_ollama.py" "$PAIR_SCRIPT_SHA"
fetch "$HF/$ENGRAM_REPO/resolve/$ENGRAM_REV/engram/$ENGRAM_FILE" "$CACHE/$ENGRAM_FILE" "$ENGRAM_SHA"
fetch "$HF/$MODEL_REPO/resolve/$MODEL_REV/$QUANT_FILE" "$CACHE/$QUANT_FILE" "$QUANT_SHA"

# ---- join and import -----------------------------------------------------------------------

# One copy for the joined files and one for Ollama's own store.
need=$(( 2 * ($(stat -c %s "$CACHE/$QUANT_FILE") + $(stat -c %s "$CACHE/$ENGRAM_FILE")) ))
free=$(df --output=avail -B1 "$CACHE" | tail -n 1)
(( free >= need )) || die "the import needs $(( need / 1000000000 )) GB free on disk, $(( free / 1000000000 )) GB is free"

JOINED="$CACHE/joined-$QUANT"
rm -rf "$JOINED"   # left over from an interrupted run
python3 -I "$CACHE/make_ollama.py" "$CACHE/$QUANT_FILE" "$CACHE/$ENGRAM_FILE" "$JOINED" >/dev/null
echo "importing into Ollama as $MODEL_NAME (it copies and hashes the files, which takes a few minutes)"
( cd "$JOINED" && "$OLLAMA_BIN" create "$MODEL_NAME" -f Modelfile )
rm -rf "$JOINED"
if [[ -z "${KEEP_DOWNLOADS:-}" ]]; then rm -f "$CACHE/$QUANT_FILE" "$CACHE/$ENGRAM_FILE"; fi
echo "$MODEL_NAME ($QUANT) is in Ollama"
