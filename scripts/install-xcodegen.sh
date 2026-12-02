#!/usr/bin/env bash
# Puts the pinned XcodeGen release on the PATH of the later steps of a GitHub Actions job.
# CONSTRAINT: no Homebrew. Its sandbox preflight fails on the xcode-27 runners, and it installs an unpinned version.
# A new version needs the sha256 of its xcodegen.zip.
set -euo pipefail

version=2.48.0
sha256=620c9f0dc10849f94728ab5df52d225ebab8187439dd6fee1925e59e80dff892

dir="$RUNNER_TEMP/xcodegen-$version"
mkdir -p "$dir"
curl -sSfL -o "$dir/xcodegen.zip" \
  "https://github.com/yonaskolb/XcodeGen/releases/download/$version/xcodegen.zip"
echo "$sha256  $dir/xcodegen.zip" | shasum -a 256 -c -
unzip -oq "$dir/xcodegen.zip" -d "$dir"
"$dir/xcodegen/bin/xcodegen" --version
# The binary reads its setting presets from ../share, so the PATH names the unpacked bin directory.
echo "$dir/xcodegen/bin" >> "$GITHUB_PATH"
