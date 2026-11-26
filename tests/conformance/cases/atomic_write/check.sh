#!/bin/sh
# The independent invariant used by sideeye: the destination must still hold
# one of the two clean-run values. This checker is not taken from either
# implementation under test. sideeye falsifies it before each exploration.
set -eu
key="$SIDEEYE_STATE_DIR/key.json"
[ -f "$key" ] || { printf 'missing key.json\n' >&2; exit 1; }
value=$(cat "$key")
case "$value" in
  'k=1'|'k=2') exit 0 ;;
  *) printf 'bad key content: %s\n' "$value" >&2; exit 1 ;;
esac
