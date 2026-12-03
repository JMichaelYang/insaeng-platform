#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

failures=0
checked=0

while IFS= read -r -d '' file; do
  [[ -f "$file" ]] || continue
  checked=$((checked + 1))
  while IFS= read -r doc; do
    echo "FAIL $file: document $doc is a Secret without a top-level sops: key" >&2
    failures=$((failures + 1))
  done < <(awk '
    function finish() {
      if (secret && !sops) print doc
      secret = 0
      sops = 0
    }
    BEGIN { doc = 1 }
    /^---([[:space:]]|$)/ { finish(); doc++; next }
    /^kind:[[:space:]]*["'\'']?Secret["'\'']?[[:space:]]*$/ { secret = 1 }
    /^sops:/ { sops = 1 }
    END { finish() }
  ' "$file")
done < <(git ls-files -z --cached --others --exclude-standard -- '*.yaml' '*.yml')

if [[ $failures -gt 0 ]]; then
  echo "$failures unencrypted Secret documents found in $checked YAML files" >&2
  exit 1
fi

echo "no unencrypted Secrets in $checked YAML files"
