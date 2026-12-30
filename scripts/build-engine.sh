#!/bin/bash
# Fetches the pinned TinyASR source and the two bundled models, then builds the static library.
source "$(dirname "$0")/env.sh"

if ! command -v cargo >/dev/null; then
  echo "Rust is missing. Install it with: brew install rust" >&2
  exit 1
fi

SRC=vendor/tinyasr
if [ ! -d "$SRC/.git" ]; then
  mkdir -p vendor
  git clone --filter=blob:none --no-checkout "$TINYASR_REPO" "$SRC"
  git -C "$SRC" sparse-checkout set --cone src include
fi
if [ "$(git -C "$SRC" rev-parse HEAD)" != "$TINYASR_COMMIT" ] || [ ! -f "$SRC/Cargo.toml" ]; then
  git -C "$SRC" checkout --quiet "$TINYASR_COMMIT"
fi
cmp -s "$SRC/include/tinyasr.h" Sources/CTinyASR/include/tinyasr.h || {
  echo "Sources/CTinyASR/include/tinyasr.h does not match the pinned engine." >&2
  exit 1
}
if [ ! -f "$SRC/target/release/libtinyasr.a" ]; then
  (cd "$SRC" && cargo build --release --features c-api)
fi

# name, SHA-256 of the gzipped file at the pinned revision
fetch_model() {
  local out="vendor/models/$1"
  [ -f "$out" ] && return
  mkdir -p vendor/models
  curl -fL --progress-bar "$MODELS_REPO/resolve/$MODELS_REVISION/models/$1.gz" -o "$out.gz"
  echo "$2  $out.gz" | shasum -a 256 -c - >/dev/null || { rm -f "$out.gz"; echo "Bad hash: $1" >&2; exit 1; }
  gunzip -c "$out.gz" > "$out.part" && mv "$out.part" "$out"
}
fetch_model en-ru-uk.tzf 5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53
fetch_model silero_vad.onnx 4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13
