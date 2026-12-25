#!/usr/bin/env bash
set -euo pipefail

PATCH_DIR=".github/patches"

if [ ! -d "$PATCH_DIR" ]; then
  echo "No patch directory found at $PATCH_DIR, skipping."
  exit 0
fi

shopt -s nullglob
patches=("$PATCH_DIR"/*.patch)
if [ ${#patches[@]} -eq 0 ]; then
  echo "No .patch files found in $PATCH_DIR, skipping."
  exit 0
fi

for patch in "${patches[@]}"; do
  echo "==> Checking patch: $patch"
  if git apply --check --ignore-whitespace --whitespace=nowarn "$patch"; then
    git apply --ignore-whitespace --whitespace=nowarn "$patch"
    echo "    Applied: $patch"
  elif git apply --reverse --check --ignore-whitespace --whitespace=nowarn "$patch" 2>/dev/null; then
    echo "    Already applied (possibly merged upstream): $patch"
  else
    echo "::error::Failed to apply patch $patch — upstream code may have changed or fixed this issue. Check .github/patches/INDEX.md"
    exit 1
  fi
done

echo "All patches processed successfully."
