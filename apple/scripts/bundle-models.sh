#!/usr/bin/env bash
# Copies CoreML Stable Diffusion model folders into apple/BundledModels so the iOS app ships with
# them and works offline from first launch (nothing to download or import).
#
#   apple/scripts/bundle-models.sh                       # the smallest model in app/models
#   apple/scripts/bundle-models.sh cyberrealistic-6bit.coreml
#   apple/scripts/bundle-models.sh /path/to/model-folder other-folder-in-app-models
#   apple/scripts/bundle-models.sh --clear               # empty BundledModels again
#
# Then build the LocalStudioiOS target in Xcode. Model folders are git-ignored.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APPLE_DIR="$(dirname "$HERE")"
DEST="$APPLE_DIR/BundledModels"
SOURCE_DIR="$(dirname "$APPLE_DIR")/app/models"

# Same test the app uses (ModelLibrary.isCoreMLStableDiffusion)
is_coreml_model() {
  local d="$1"
  [[ -d "$d/TextEncoder.mlmodelc" && -d "$d/VAEDecoder.mlmodelc" && -f "$d/vocab.json" && -f "$d/merges.txt" ]] || return 1
  [[ -d "$d/Unet.mlmodelc" || ( -d "$d/UnetChunk1.mlmodelc" && -d "$d/UnetChunk2.mlmodelc" ) ]]
}

folder_kb() { du -sk "$1" | cut -f1; }

if [[ "${1:-}" == "--clear" ]]; then
  find "$DEST" -mindepth 1 -maxdepth 1 ! -name .gitkeep -exec rm -rf {} +
  echo "BundledModels emptied."
  exit 0
fi

models=()
if [[ $# -eq 0 ]]; then
  smallest=""; smallest_kb=0
  for d in "$SOURCE_DIR"/*/; do
    d="${d%/}"
    is_coreml_model "$d" || continue
    kb=$(folder_kb "$d")
    if [[ -z "$smallest" || $kb -lt $smallest_kb ]]; then smallest="$d"; smallest_kb=$kb; fi
  done
  [[ -n "$smallest" ]] || { echo "No CoreML model found in $SOURCE_DIR. Pass a model folder path." >&2; exit 1; }
  models=("$smallest")
else
  for arg in "$@"; do
    if [[ -d "$arg" ]]; then models+=("${arg%/}"); else models+=("$SOURCE_DIR/$arg"); fi
  done
fi

mkdir -p "$DEST"
for model in "${models[@]}"; do
  is_coreml_model "$model" || { echo "Not a CoreML Stable Diffusion model folder: $model" >&2; exit 1; }
  name="$(basename "$model")"
  echo "Bundling $name ($(du -sh "$model" | cut -f1))..."
  # The safety checker and image encoder are not used by the app, so leave them out to save space
  rsync -a --delete --exclude 'SafetyChecker.mlmodelc' --exclude 'VAEEncoder.mlmodelc' --exclude '.DS_Store' \
    "$model/" "$DEST/$name/"
done

echo
echo "BundledModels now holds $(du -sh "$DEST" | cut -f1). Build the LocalStudioiOS target to ship it inside the app."
