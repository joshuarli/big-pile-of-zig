#!/bin/sh
# sideeye calls this once per world. It records the crashed state for the
# independent judge, then applies the real invariant above. The corruption
# probe sideeye runs before exploration is deliberately not recorded.
set -eu
key="$SIDEEYE_STATE_DIR/key.json"
if [ -f "$key" ] && grep -q 'sideeye-corruption-probe' "$key" 2>/dev/null; then
  printf 'bad key content: corruption probe\n' >&2
  exit 1
fi
count_file="$BPOZ_CAPTURE_DIR/count"
count=$(cat "$count_file" 2>/dev/null || printf '0')
count=$((count + 1))
printf '%s\n' "$count" > "$count_file"
mkdir -p "$BPOZ_CAPTURE_DIR/world-$count"
cp -R "$SIDEEYE_STATE_DIR/." "$BPOZ_CAPTURE_DIR/world-$count/"
exec "$BPOZ_CASES_DIR/check.sh"
