# zxsh

A Zig implementation of XSH (`laputa-systems/xsh`), ported against the
compatibility target in `compat/pins.json`. The campaign, its milestones and
its completion claims are in `docs/roadmap.md`.

`zxsh` is an application. It depends on public BPOZ libraries (`process`,
`zio`) and no library depends on it. It owns syntax, checking, indexed IR,
verification, evaluation, values and XSH diagnostics.

## Command

`zxsh [--] SCRIPT [ARG...]` runs a script. `ARG`s become the predeclared
`args: List[Str]`.

| Exit status | Meaning |
| --- | --- |
| 0–255 | the script finished; a final top-level `Int` or `exit N` chooses it |
| 2 | the script was rejected before any of it ran, or could not be read |
| 3 | a runtime failure, reported with XSH's traceback |
| 70 | internal error: lowering produced IR the verifier refused |

## Pipeline

Each stage accepts the whole program before the next starts, so a program
with an error anywhere has no effects at all.

1. `parser.zig` builds the arena program. Command arguments (`print`,
   `eprint`, `run`) are scanned as words, not tokens. Statement-level
   recovery reports every syntax error.
2. `check.zig` decides names, types, purity and grouping. It publishes
   facts keyed by expression id and does not mutate the tree.
3. `lower.zig` builds indexed IR (`ir.zig`) from those facts alone:
   fixed-size instruction rows over typed slots, with side pools for
   constants, operand lists, spans and assertions.
4. `verify.zig` authenticates the IR independently of the checker: operand
   ranges, slot types, call signatures, jump targets, terminators, purity,
   and a must-initialize dataflow pass so no slot is read before it is
   written on any path.
5. `eval.zig` runs only verified IR. It decodes without re-checking and
   keeps frames on one value stack, with XSH's limit of 100,000 open calls.

## Supported subset (Z1)

- Statements: `let`, `var`, `const`, the discard `let _ =`, assignment and
  `+= -= *= /= %=`, `if`/`else if`/`else`, `while`, `for NAME in args`,
  `break`, `continue`, `guard ... else`, `return`, `assert` (with an
  optional message), `exit`, and top-level `pure` and `proc` declarations
  with typed parameters and an optional return type.
- Expressions: `Int`, `Bool` and `Str` literals with the standard escapes;
  `f"..."` display strings; names; calls; `if` expressions; prefix `!` and
  `-`; `+ - * / %` with checked overflow and truncating division; ordering
  and equality; short-circuit `and`/`or`. An `if` statement whose branches
  all end in a value is a value at the tail of a body.
- Commands: `print` and `eprint` with words built from bare text, quoted
  strings, `$name`, `${expr}`, typed arguments `(expr)`, `f"..."` and
  unspaced calls; `run` with the same words, which asserts success.
- Types: `Int`, `Bool`, `Str`, `Unit`, and `List[Str]` for `args`.
- The final top-level `Int` value is the exit status.

Anything else is refused at check time with `zxsh.unsupported` and exit
status 2. zxsh never guesses at syntax it does not implement: a name that
XSH's registry defines (`src/xsh_names.txt`) or a capitalized constructor is
unsupported, not unresolved.

## Differences from XSH

- Everything outside the subset above is unsupported.
- Strings created while a script runs live until it exits; there is no
  value ownership yet, so a long loop that builds strings grows memory.
- `run` inherits the script's stdin, stdout and stderr and starts the child
  in a new process group; capture, timeouts and pipelines are unsupported.
- An unreadable or non-UTF-8 script is reported with zxsh's own message.

## Verification

- `./zig build test-unit -Dmodule=zxsh` runs `src/tests.zig`. It covers a
  lowered program verifying, the verifier refusing fourteen kinds of
  malformed IR before execution, whole-program rejection before a print and
  a `run`, reporting every syntax error, and refusing unsupported syntax.
- `./zig build zxsh-parity` runs `scripts/zxsh-parity.py`. It first runs
  negative controls: candidates that give a wrong result or status, hang,
  invoke an interpreter through `PATH`, leave a process or a file behind,
  or name a missing case must each fail, and Rust XSH compared with itself
  must pass. It then runs every case in `parity/selection.tsv` under Rust
  XSH, built at the compatibility target, and under zxsh, and compares the
  exit status, normalized stdout and stderr, the files left in the
  directory, and process cleanup. Last it sweeps every `.xsh` file at the
  target that is safe to run as a script: documentation snippets, runtime,
  syntax and sema fixtures, code-mode checks, and the native test files under
  `tests/xsh` and `core/tests` (1,556 files). Each must match Rust XSH, or be
  refused before running with `zxsh.unsupported`, exit 2 and no effects while
  Rust XSH finishes cleanly. A file zxsh runs or rejects differently fails
  the sweep. Core commands, dev tooling, examples and showcases act on the
  host when run without arguments and are not swept.
- `./zig build gate-z0` builds zxsh from its exported package closure in a
  sandbox that cannot read this checkout, with fresh caches, then relocated,
  and runs a script that checks, verifies, runs a command and prints.

The selection holds unchanged XSH files at the target that are inside the
subset, and the authored witnesses under `parity/cases/`.

The runner is portable. On Linux arm64, in XSH's pinned test image
(`oci.17166969.xyz/xsh/test`, `dev/images.lock` at the target), with XSH
built for `aarch64-unknown-linux-musl` and zxsh cross-compiled with
`-Dtarget=aarch64-linux-musl`, it gives the same results: every control
verdict, 68 of 68 cases, and a sweep of 1,556 files with 52 matches, 1,504
refusals and no divergence. Pass both binaries with `--reference` and `--candidate`, and
`XSH_REPO` pointing at an XSH clone that has the target.
