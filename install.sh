#!/usr/bin/env bash
#
# Install shimmer to ~/.shimmer
#
# Use --link to symlink back to this repo (edits take effect immediately).
# Without --link, copies files (for distribution / standalone installs).
# Safe to re-run (idempotent).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SHIMS_DIR="${SHIMMER_DIR:-$HOME/.shimmer}"
LINK_MODE=false

for arg in "$@"; do
  case "$arg" in
    --link) LINK_MODE=true ;;
  esac
done

echo "Installing shimmer to $SHIMS_DIR"
$LINK_MODE && echo "  (link mode: symlinks to $SCRIPT_DIR)"
echo ""

# Create directory structure
mkdir -p "$SHIMS_DIR/rules"

# Install the shimmer script
if $LINK_MODE; then
  ln -sf "$SCRIPT_DIR/bin/shimmer" "$SHIMS_DIR/shimmer"
  echo "  Linked shimmer -> $SCRIPT_DIR/bin/shimmer"
else
  cp "$SCRIPT_DIR/bin/shimmer" "$SHIMS_DIR/shimmer"
  chmod +x "$SHIMS_DIR/shimmer"
  echo "  Copied shimmer"
fi

# Install example rules (won't overwrite existing customized rules)
if ls "$SCRIPT_DIR/examples/"*.json &>/dev/null; then
  for rules_file in "$SCRIPT_DIR/examples/"*.json; do
    cmd=$(basename "$rules_file" .json)
    if [[ ! -f "$SHIMS_DIR/rules/$cmd.json" ]]; then
      if $LINK_MODE; then
        ln -sf "$rules_file" "$SHIMS_DIR/rules/$cmd.json"
        echo "  Linked rules for: $cmd"
      else
        cp "$rules_file" "$SHIMS_DIR/rules/$cmd.json"
        echo "  Copied example rules for: $cmd"
      fi
    else
      echo "  Kept existing rules for: $cmd"
    fi

    # Create symlink if it doesn't exist
    if [[ ! -L "$SHIMS_DIR/$cmd" ]]; then
      ln -s shimmer "$SHIMS_DIR/$cmd"
      echo "  Created symlink: $cmd -> shimmer"
    fi
  done
fi

echo ""

# Check if shims dir is in PATH
if echo "$PATH" | tr ':' '\n' | grep -q "^${SHIMS_DIR}$"; then
  echo "PATH already includes $SHIMS_DIR"
else
  echo "Add this to your shell profile (~/.zshrc or ~/.bashrc):"
  echo ""
  echo "  [[ \":\$PATH:\" != *\":$SHIMS_DIR:\"* ]] && export PATH=\"$SHIMS_DIR:\$PATH\""
  echo ""
fi

echo "Done. Managed commands:"
"$SHIMS_DIR/shimmer" list 2>/dev/null || echo "  (none yet — use 'shimmer add <command>')"
