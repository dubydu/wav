# Recipe for inkling2-mini. lib.sh reads this when MODEL=inkling2-mini.
#
# The model is https://huggingface.co/thinkingmachines/Inkling-2-Mini, Thinking Machines Lab's
# small model for text and pictures (26.4B parameters, of which a token uses 3.4B, with the
# middle 12 of its 24 layers run three times). Thinking Machines publishes it as safetensors,
# which llama cannot load. So the files are the llama.cpp team's conversion of it,
# https://huggingface.co/ggml-org/Inkling-2-Mini-GGUF, which the model card links to. It is two
# files: a build of the model, and the part that reads pictures, which llama takes with
# --mmproj.
#
#   QUANT      build
#   Q8_0       27.8 GB
#   NVFP4      17.6 GB    the default here
#   IQ4_NL     17.6 GB
# Every build also needs the 0.35 GB picture part. What doesn't fit on the GPU runs from system
# RAM, slower. For another build, add a line such as QUANT=Q8_0 to config.env and run
# ./setup.sh.
#
# A picture goes in with:  MODEL=inkling2-mini ./chat --image photo.png -p "What is in this?"
# In ./web, add the picture to a message with the + beside the message box.
#
# Why NVFP4: it keeps the 4-bit weights that Thinking Machines released, where IQ4_NL converts
# them again, and by the llama.cpp team's numbers it stays as close to the full-precision
# model as Q8_0 does. Only NVFP4 was tried here.
#
# CTX sets its speed more than it does for the Qwen models, because every pass through the
# repeated layers keeps its own memory of the conversation. Tokens a second on the first 500
# tokens of a coding answer (2026-12-24, RTX 5060 Ti 16 GB, 30 GB of RAM, one run each):
#
#   CTX        tokens a second
#   131072     28
#   65536      39
#   32768      41
#   8192       45
# The whole answer at CTX=131072 came at 28 tokens a second and took 5 minutes, about half of
# them spent on reasoning. Its code passed its own 22 tests. qwen4-fable wrote 60 tokens a
# second on that question and qwen4 46, both at CTX=131072.
#
# Left out: Unsloth's drafter for this model (dspark-Inkling-2-Mini-Q8_0.gguf, 0.5 GB, with
# --spec-type draft-dspark). On this GPU it ran out of memory at CTX=131072 until llama was
# told to leave 2.5 GB free (-fitt 2500), and then wrote 27 tokens a second there, 36 at 65536
# and 45 at 32768: slower than without it at the two larger sizes.
#
# models/qwen4-fable.sh says what a recipe has to set.

QUANTS="Q8_0 NVFP4 IQ4_NL"
QUANT="${QUANT:-NVFP4}"

# Everything is pinned to a commit and checked against a sha256, so a later change to the
# Hugging Face repo can't alter what gets loaded.
HF="https://huggingface.co"
REPO="ggml-org/Inkling-2-Mini-GGUF"
REV="0bdc580634ceac4c4d921f452777bf44228de9af"

case "$QUANT" in
  Q8_0)   QUANT_SHA="d57542f8aea5d7639beba5fc4ae7f584754916f63ac5d5a69328c27f652f45da" ;;
  NVFP4)  QUANT_SHA="d4fcaf47c7f3efbbe057bcf2e516076b7a517017308284b2032c92851edfbd37" ;;
  IQ4_NL) QUANT_SHA="cbdf3fa9dc50a4124977980f37da4f1fa764b0cfe800d275cd43d26ce2a81af4" ;;
  *) die "unknown QUANT '$QUANT' (inkling2-mini has $QUANTS)" ;;
esac
QUANT_FILE="Inkling-2-Mini-$QUANT.gguf"
EYE_FILE="mmproj-Inkling-2-Mini-Q8_0.gguf"
EYE_SHA="233287272ec5ac39b4168677aba54a4c024f202410f5629fac1830e1059f8abb"

MODEL_FILES=("$MODELS_DIR/inkling2-mini/$QUANT_FILE" "$MODELS_DIR/inkling2-mini/$EYE_FILE")
# The model's own generation settings give only the temperature. The rest is what Unsloth's
# guide to the model recommends: plain sampling, with nothing cut off.
MODEL_ARGS=(-m "${MODEL_FILES[0]}" --mmproj "${MODEL_FILES[1]}" --temp 1.0 --top-k 0 --top-p 1.0 --min-p 0)

model_fetch() {
  fetch "$HF/$REPO/resolve/$REV/$QUANT_FILE" "${MODEL_FILES[0]}" "$QUANT_SHA"
  fetch "$HF/$REPO/resolve/$REV/$EYE_FILE" "${MODEL_FILES[1]}" "$EYE_SHA"
}
