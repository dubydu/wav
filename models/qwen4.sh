# Recipe for qwen4. lib.sh reads this when MODEL=qwen4.
#
# The model is https://huggingface.co/Qwen/Qwen4-35B-A3B, Qwen's own Qwen4-35B-A3B, the model
# that qwen4-fable was fine-tuned from. Qwen publishes it only as safetensors, which llama
# cannot load, and has no GGUF repo of its own. So the files are Unsloth's conversion of it,
# https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF, the repo that qwen4-fable's engram table
# is from. It is two files: a build of the model, and the engram table at the precision that
# Unsloth pairs with that build. llama takes the table with --ple.
#
#   QUANT      build      engram table       together
#   Q8_0       38.2 GB    Q8_0, 21.8 GB      60.0 GB
#   Q6_K       29.2 GB    Q8_0, 21.8 GB      51.0 GB    the default here
#   Q5_K_M     27.0 GB    Q5_1, 15.4 GB      42.4 GB
#   Q4_K_M     23.7 GB    IQ4_NL, 11.5 GB    35.2 GB
#   IQ4_XS     20.5 GB    IQ4_NL, 11.5 GB    32.0 GB
#   Q3_K_XL    19.4 GB    IQ4_NL, 11.5 GB    30.9 GB
# What doesn't fit on the GPU runs from system RAM, slower. llama reads the table from disk as
# it goes, so the table takes neither. For another build, add a line such as QUANT=Q8_0 to
# config.env and run ./setup.sh.
#
# Why Q6_K: on a long coding answer Q6_K wrote 46 tokens a second and Q8_0 37, and Q8_0 pushed
# about 1 GB of other programs' memory to swap (2026-12-23, RTX 5060 Ti 16 GB, 30 GB of RAM,
# one run each). qwen4-fable's Q4_K_M wrote 60 on the same question. The other builds were not
# tried.
#
# This model reasons far longer than qwen4-fable. On that question it reasoned for about three
# minutes before it began its answer, close to the whole THINK_BUDGET of 8192 tokens, where
# qwen4-fable had finished its answer in 40 seconds. A lower THINK_BUDGET in config.env, or
# ./chat -rea off, shortens the wait.
#
# models/qwen4-fable.sh says what a recipe has to set.

QUANTS="Q8_0 Q6_K Q5_K_M Q4_K_M IQ4_XS Q3_K_XL"
QUANT="${QUANT:-Q6_K}"

# Everything is pinned to a commit and checked against a sha256, so a later change to the
# Hugging Face repo can't alter what gets loaded.
HF="https://huggingface.co"
REPO="unsloth/Qwen4-35B-A3B-GGUF"
REV="3260a77d6f04ad2a5b227b1915b6a1d148140fad"

# BUILD is Unsloth's name for the build: its folder in the repo, and part of its file name.
case "$QUANT" in
  Q8_0)    BUILD=Q8_0        TABLE=Q8_0    QUANT_SHA="6c05843b3969dfe5cddd363859390cbd3c945442feee71928c03a15ac539ba04" ;;
  Q6_K)    BUILD=UD-Q6_K     TABLE=Q8_0    QUANT_SHA="7a514ffeccea084e8e3713aac9b63f0df1d14c39b2aa806b845ae2645d4d550a" ;;
  Q5_K_M)  BUILD=UD-Q5_K_M   TABLE=Q5_1    QUANT_SHA="c771c1adb2327a9948a272853e727b2e416a2e8f05b1f2dd4dfc73a9cb05db5d" ;;
  Q4_K_M)  BUILD=UD-Q4_K_M   TABLE=IQ4_NL  QUANT_SHA="d37d19099ff3c2eebc58c0bea9e0919fb4a1a4697d61e6081660762489b5f433" ;;
  IQ4_XS)  BUILD=UD-IQ4_XS   TABLE=IQ4_NL  QUANT_SHA="9ac1d6d207656af457571f7acd06896f0af1a71c40cd14ea1c99d2c1d2bd1832" ;;
  Q3_K_XL) BUILD=UD-Q3_K_XL  TABLE=IQ4_NL  QUANT_SHA="8f74f0d5a9dda914c5dc2046249002d529cdbb84155559514921779d68b61810" ;;
  *) die "unknown QUANT '$QUANT' (qwen4 has $QUANTS)" ;;
esac
case "$TABLE" in
  Q8_0)   TABLE_SHA="0d6fdae2bf06db3dc0275cc307f147b2b4f74d0c1406f22713a6ee45ce4e31ec" ;;
  Q5_1)   TABLE_SHA="00cb6246372f4365b26eeda2fbda9c73f3a4292477e856be90e61aaf5759d0ae" ;;
  IQ4_NL) TABLE_SHA="da740466adc6ca45106b7bb1612a6f47be3c0079364be382c299aa001287ba2b" ;;
esac
# In the repo a build is file 1 of 2 and its table is file 2. The table comes from the repo's
# engram folder instead, the same table as a file that --ple takes, so that builds share it.
QUANT_FILE="Qwen4-35B-A3B-$BUILD-00001-of-00002.gguf"
TABLE_FILE="Qwen4-35B-A3B-engram-$TABLE.gguf_file"

MODEL_FILES=("$MODELS_DIR/qwen4/$QUANT_FILE" "$MODELS_DIR/qwen4/$TABLE_FILE")
# The sampling settings are the model card's, for answers that are reasoned first.
MODEL_ARGS=(-m "${MODEL_FILES[0]}" --ple "${MODEL_FILES[1]}" --temp 1.0 --top-k 20 --top-p 0.95 --min-p 0)

model_fetch() {
  fetch "$HF/$REPO/resolve/$REV/$BUILD/$QUANT_FILE" "${MODEL_FILES[0]}" "$QUANT_SHA"
  fetch "$HF/$REPO/resolve/$REV/engram/$TABLE_FILE" "${MODEL_FILES[1]}" "$TABLE_SHA"
}
