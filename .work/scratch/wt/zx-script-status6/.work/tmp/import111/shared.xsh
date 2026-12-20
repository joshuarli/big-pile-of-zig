##! Shared state.

let label = p"/home/josh/repos/big-pile-of-zig/.work/wt/zx-script-status6/.work/tmp/import111/label.txt".read_text()?

## The label the importing program read when it initialized this module.
export pure current() -> Str { label }

## A helper no importer reaches.
export pure unused() -> Str { "unused" }
