#!/usr/bin/env bash
# Checks the design and the Python and web code: format, lint, palettes, tokens, contrast, ADR links, specimen pages.
# `--shard K/N` splits the specimen pages between N runs, and only shard 1 runs the other checks.
# Needs uv and Node. Once: uv run --with playwright==1.64.1 playwright install chromium
# `uvx ruff@0.17.3 format`, `npx prettier@3.9.10 --write` and `npx @biomejs/biome@2.6.3 lint --write` fix most findings.
set -euo pipefail
cd "$(dirname "$0")/../.."

specimen_check() {
  uv run --no-project --with playwright==1.64.1 design/scripts/specimen_check.py "$@"
}

if [[ "${1:-}" == --shard && "${2:-}" != 1/* ]]; then
  specimen_check "$@"
  exit
fi

uvx ruff@0.17.3 format --check scripts design
uvx ruff@0.17.3 check scripts design
npx --yes prettier@3.9.10 --check "design/**/*.{html,css,js,json}"
npx --yes @biomejs/biome@2.6.3 lint --error-on-warnings
uv run --no-project design/scripts/palette.py --check
uv run --no-project design/scripts/tokens.py --check
uv run --no-project scripts/layout_tokens.py --check
uv run --no-project python -m unittest discover -s scripts -p "test_layout.py"
uv run --no-project design/scripts/check.py
uv run --no-project design/scripts/test_specimen_images.py
specimen_check "$@"
echo "design lint: pass"
