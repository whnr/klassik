#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
for target in Klassik KlassikEngine; do
  mapfile -t files < <(grep "^$target/" probe/foundation-files.txt)
  log="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/probe-$target.log"
  if swiftc -swift-version 6 -typecheck -module-name "$target" "${files[@]}" > "$log" 2>&1; then
    echo "$target: all Foundation-only files typecheck"
  else
    echo "$target: Foundation-only inventory fails typecheck"
    grep -m 18 'error:' "$log" || true
  fi
done
cat > "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/observation-probe.swift" <<'SWIFT'
import Foundation
import Observation
import Synchronization

@MainActor @Observable
final class State {
    var count = 0
}

@MainActor func increment(_ state: State) {
    state.count += 1
}
SWIFT
swiftc -swift-version 6 -typecheck "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/observation-probe.swift"
echo 'Observation and Synchronization imports and explicit MainActor typecheck'
log="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/probe-localization.log"
if swiftc -swift-version 6 -typecheck Klassik/Localization.swift > "$log" 2>&1; then
  echo 'Localization typechecks'
else
  echo 'Localization fails typecheck'
  grep -m 12 'error:' "$log" || true
fi
