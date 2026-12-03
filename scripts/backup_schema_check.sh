#!/usr/bin/env bash
# Checks the example data files against the CUE schema of the Klassik data file. Each backup-valid-* file must pass
# and each backup-invalid-* file must fail, so that a schema that accepts everything also fails. BackupTests runs
# the same files through the app's decoder.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
schema="$root/docs/backup/klassik-data.cue"
folder="$root/KlassikTests/Fixtures/Backup"
failed=0

for file in "$folder"/backup-valid-*.json; do
	if ! out=$(cue vet -c -d '#File' "$schema" "$file" 2>&1); then
		echo "FAIL $(basename "$file") breaks the schema:"
		echo "$out"
		failed=1
	else
		echo "ok   $(basename "$file")"
	fi
done

for file in "$folder"/backup-invalid-*.json; do
	if out=$(cue vet -c -d '#File' "$schema" "$file" 2>&1); then
		echo "FAIL $(basename "$file") passes the schema."
		failed=1
	else
		echo "ok   $(basename "$file") refused: $(echo "$out" | head -n 1)"
	fi
done

exit "$failed"
