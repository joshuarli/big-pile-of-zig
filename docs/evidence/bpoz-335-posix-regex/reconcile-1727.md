# Reconciliation against the exact #1727 word-boundary donor

XSH #1727 remains an external owner's draft and is not the production reference.
Observed exact head e4fbdb8ff68b3b7697396f6043442682a757226e. The original source,
tests and evidence are preserved. New branches are source-only:

* Counted-only `codex/xsh-718-counted-on-1727` at
  5bcef0d0a234748c86951cbcd59a2a5e560f8a41 (tree
  507ad40efeb3da18c91a17d52707fc1324c3782e). The #1727 base regcomp.c blob
  fb24556ebe12e33cd07d86a7953e2ce30f45c3b7 is exactly the former donor base;
  counted repair regcomp.c blob remains exactly
  238ff581801f756f17a74ddcfd94a9d4d25a2ac6; prior tests unchanged.
* Combined `codex/xsh-718-nullable-anchors-on-1727` at
  f56cf8187d1a8d770ae0ff21ab7ef28001fdc7fa (child of counted, tree
  9c53d18335ec740872e236e09c5d7192195ff881).
  Combined source blobs regcomp.c 712cccf8b4a94c880fe5b8abb16a860fb8b8940d,
  regexec.c da49872843997b666765eee5164c6d9017370d4d,
  tre.h 145df31567b4c7cd9d2944f8a1c1680c19247a9a. Exact #1727 regex.h
  23bae4fe90a5aed5a7cc12d469cd628cd70d7e06 and Rust wrapper
  3a73b0d66db06e8cc9e49ca0efd3aa647c13d2b2 remain unchanged.

The combined source copies the #1727 runtime word-boundary predicate
and both parallel/backtracking REG_AFTER prior-byte initializations.
Its compile-time conditional-nullable context table uses the same
previous/current ASCII word inequality as the runtime. The outer bit
remains in the 32-context representation for minimal change, but it
does not alter word assertion truth. Existing counted and anchor tests
are unchanged. No production version or BPOZ vendor changes.

## New independent execution plan (not executed yet)

`offset-probe.c` applies the exact new Rust wrapper's C ABI: nonzero
offset points inside the real input, sets REG_NOTBOL/REG_AFTER, and adds
the offset only to participated group spans. All real bytes are kept in
the buffer. The independent GNU ctypes adapter instead uses
REG_STARTEND on the original full input (GNU's unrelated flag numeric 4
does not enter the candidate). The separate finite model enumerates
leftmost-longest endpoints based on ASCII word classification, BOL/EOL,
nullable alternatives, counts and nonempty control. A directed table
adds explicit capture participation, BRE backreferences, empty input,
nonzero offsets, C-locale high bytes, case folding, newline and no-sub
routes. Distinguish GNU/model-disputed rows and report genuine new
model/GNU-agreed discrepancies; do not blindly claim GNU byte parity.

Compile each of the three exact nine-file donor source closures using
the same verified pinned Zig 0.17.1 musl launcher from README:

```sh
set -eu
export LC_ALL=C
# XSH_REPO contains checked refs; ZIG is absolute verified launcher.
# Run inside this evidence directory; scratch WORK must be new.
WORK=$(mktemp -d)
for arm in base-1727 counted-1727 combined-1727; do
  case "$arm" in
    base-1727) rev=e4fbdb8ff68b3b7697396f6043442682a757226e ;;
    counted-1727) rev=5bcef0d0a234748c86951cbcd59a2a5e560f8a41 ;;
    combined-1727) rev=f56cf8187d1a8d770ae0ff21ab7ef28001fdc7fa ;;
  esac
  src="$WORK/$arm"
  mkdir "$src"
  for file in regcomp.c regexec.c regerror.c tre-mem.c locale.c locale_impl.h regex.h tre.h shim.h; do
    git -C "$XSH_REPO" show "$rev:third_party/musl-regex/$file" > "$src/$file"
  done
  "$ZIG" cc -target x86_64-linux-musl -static -std=c11 -Os \
    -fno-builtin -fno-unroll-loops -fPIC -I"$src" -include "$src/shim.h" \
    "$src/regcomp.c" "$src/regexec.c" "$src/regerror.c" \
    "$src/tre-mem.c" "$src/locale.c" offset-probe.c -o "$WORK/$arm-offset-probe"
done
python3 -I offset-controller.py "$WORK" > "$WORK/offset-receipt.txt"
```

Also rerun the existing 22,594 counted and 15,488 independent anchor
whole-span controls, directed capture and GNU discrepant controls, and
resource/performance controls on final exact source. Current Rust owner
must reconcile and qualify final production source and issue a matching
reference before BPOZ can adopt a new vendor closure. All original
four residual contract dispositions remain explicitly outside this
source-only combined claim.
