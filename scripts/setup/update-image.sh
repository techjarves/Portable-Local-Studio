#!/usr/bin/env bash
# Called by linux.sh on every launch. Updates installed image engines (CPU and Vulkan) that are
# older than the release pinned in setup.sh, because existing installs never re-run setup.
# Never blocks launch: failures only warn and the installed engine keeps working.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$(dirname "$SCRIPT_DIR")")"
ENGINE_ROOT="$ROOT_DIR/app/backend/linux"

REQUIRED="$(sed -n 's/^SD_RELEASE="\([^"]*\)"$/\1/p' "$SCRIPT_DIR/setup.sh" | head -n 1)"
[[ -n "$REQUIRED" && -d "$ENGINE_ROOT" ]] || exit 0

STALE=""
for id in cpu vulkan; do
  [[ -x "$ENGINE_ROOT/$id/sd-server-$id" ]] || continue
  installed="$(cat "$ENGINE_ROOT/$id/.backend-version" 2>/dev/null || true)"
  skipped="$(cat "$ENGINE_ROOT/.$id-update-skipped" 2>/dev/null || true)"
  if [[ "$installed" != "$REQUIRED" && "$installed" != source-* && "$skipped" != "$REQUIRED" ]]; then
    STALE="$id"
    break
  fi
done
[[ -n "$STALE" ]] || exit 0

echo ""
echo "  Updating the image engine to $REQUIRED..."
if bash "$SCRIPT_DIR/setup.sh" --image-engine-only; then
  echo "  Image engine is up to date."
else
  echo "  [WARN] Could not update the image engine (offline?). Continuing with the installed version." >&2
fi
exit 0
