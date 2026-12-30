# BPOZ-291 formatter residual localization

All five exact final600 unsupported formatter IDs already produce the byte-identical Rust b293 CLI layout on the unchanged b149 writer leaf. Nine valid Rust CLI inputs returned zero for both format and its second --check; the three malformed inputs returned 2 and their bytes were untouched. Native leaf tests compare the nine successful outputs and then lay them out a second time, including the original command continuation fixture; two malformed syntax controls refuse without weakening the parser. The third malformed control is a checker/type error and is not a leaf claim.

The native artifact inventories at final600 only retained the unsupported outcome for these five (no formatter child diagnostics). Their formatter/syntax/grouping/layout blobs are identical to b149; parser/AST/IR did change. This evidence does not tell us the full latest product is green. In a later exact-product run, classify original check/preparation refusal, redundant-parentheses source edits, sameProgram (before/after parser AST and written essentials/comments), and checksClean. Preserve all gates; don't rewrite layout to compensate for an unrelated checker refusal.

Reproduction in a fresh isolated directory: fetch the exact Zig source blobs named in receipt.json and the two harnesses. Decode oracle.json input/output strings to the file names used by @embedFile, retaining bytes exactly:

```sh
jq -r '.[].name' oracle.json | while IFS= read -r name; do
  jq -j --arg name "$name" '.[] | select(.name == $name) | .input' oracle.json >"$name.in.xsh"
  jq -j --arg name "$name" '.[] | select(.name == $name) | .output' oracle.json >"$name.oracle.xsh"
done
zig test baseline.zig -target x86_64-linux-musl -O Debug
zig test negative.zig -target x86_64-linux-musl -O Debug
```

No formatter implementation or live CI ref was changed. This is evidence for a future focused product gate, not parity or canonical promotion.
