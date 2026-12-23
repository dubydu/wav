# Recipe for qwen4-fable. lib.sh reads this when MODEL=qwen4-fable.
#
# The model is https://huggingface.co/banyohavlusu23/Qwen4-35B-A3B-Fable-5-Coding-Distilled-GGUF
# (Qwen4-35B-A3B fine-tuned on coding and debugging traces). It is two files: a build of the
# model, and the big embedding table of Qwen4-35B-A3B (the "engram" table) that every build
# leaves out. llama takes the table with --ple.
#
#   QUANT     download
#   Q4_K_M    22.0 GB    the default here
#   IQ4_XS    19.7 GB
#   Q3_K_M    17.4 GB
#   IQ2_XS    14.7 GB
#   IQ2_XXS   13.7 GB
# Every build also needs the 11.5 GB engram table. What doesn't fit on the GPU runs from system
# RAM, slower. For another build, add a line such as QUANT=IQ4_XS to config.env and run
# ./setup.sh.
#
# Why Q4_K_M: the model card suggests Q3_K_M for a 16 GB GPU, and it is faster there (about 75
# tokens a second against 55). But on a long coding answer Q3_K_M failed in 7 of 8 runs,
# whatever the settings: it went in circles until it was cut off, or wrote gibberish. Q4_K_M
# did neither in 2 runs (2026-12-22, RTX 5060 Ti 16 GB). The smaller builds were not tried.
#
# A recipe for another model sets the same three things: MODEL_FILES (what has to be on disk),
# MODEL_ARGS (how llama loads it, with the settings its makers recommend) and model_fetch (get
# what is missing; ./setup.sh calls it). One with more than one build also sets QUANTS, the
# builds it knows: ./web offers each of them that is on disk.

QUANTS="Q8_0 Q6_K Q4_K_M IQ4_XS Q3_K_M IQ2_XS IQ2_XXS"
QUANT="${QUANT:-Q4_K_M}"

# Everything is pinned to a commit and checked against a sha256, so a later change to either
# Hugging Face repo can't alter what gets loaded.
HF="https://huggingface.co"
MODEL_REPO="banyohavlusu23/Qwen4-35B-A3B-Fable-5-Coding-Distilled-GGUF"
MODEL_REV="bc7cb792152134294667bfa476e4144360b59ab1"
ENGRAM_REPO="unsloth/Qwen4-35B-A3B-GGUF"
ENGRAM_REV="3260a77d6f04ad2a5b227b1915b6a1d148140fad"
ENGRAM_FILE="Qwen4-35B-A3B-engram-IQ4_NL.gguf_file"
ENGRAM_SHA="da740466adc6ca45106b7bb1612a6f47be3c0079364be382c299aa001287ba2b"

case "$QUANT" in
  Q8_0)    QUANT_SHA="ea0c8acee4956d221c2f203792110028f823dcc4d6adf0991fff36909cde6fb0" ;;
  Q6_K)    QUANT_SHA="ecd4da3fd81108077b8f48923beaf2a81df18f1574b5000f110eb6e01f68c2a0" ;;
  Q4_K_M)  QUANT_SHA="a4190e24de5923275d6521e2587f9408b363cafb4348f3d8f4f2ab4f203cf00d" ;;
  IQ4_XS)  QUANT_SHA="0b0380138afc7b992d0b6b1be3063d05e8f17a9a126689e6549c0f0d2a71816f" ;;
  Q3_K_M)  QUANT_SHA="3ebea1bd5c59baa17f451a31b018d7f7daa7c7cebb183f036390ea5eade1c327" ;;
  IQ2_XS)  QUANT_SHA="44f7736ceebc7245ad325a9150fac96203b2d034b20aaeea9fc9537aa7b1c18f" ;;
  IQ2_XXS) QUANT_SHA="7005492cfb9ce10ec23e829ee9b6f3b91759ac2a7f606e59b12179029858699b" ;;
  *) die "unknown QUANT '$QUANT' (qwen4-fable has $QUANTS)" ;;
esac
QUANT_FILE="Qwen4-35B-A3B-Fable-5-Coding-Distilled-GGUF-$QUANT.gguf"

MODEL_FILES=("$MODELS_DIR/qwen4-fable/$QUANT_FILE" "$MODELS_DIR/qwen4-fable/$ENGRAM_FILE")
# The sampling settings are the model card's, for answers that are reasoned first.
MODEL_ARGS=(-m "${MODEL_FILES[0]}" --ple "${MODEL_FILES[1]}" --temp 1.0 --top-k 20 --top-p 0.95 --min-p 0)

model_fetch() {
  fetch "$HF/$ENGRAM_REPO/resolve/$ENGRAM_REV/engram/$ENGRAM_FILE" "${MODEL_FILES[1]}" "$ENGRAM_SHA"
  fetch "$HF/$MODEL_REPO/resolve/$MODEL_REV/$QUANT_FILE" "${MODEL_FILES[0]}" "$QUANT_SHA"
}
