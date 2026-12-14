# Z3 gate review: front end, IR and gate honesty (657625fc..29819665)

I reviewed the code in the worktree at 29819665. All behaviour below was checked by running both prebuilt binaries:
- zxsh: .work/main-build/bin/zxsh and zxsht
- Rust: ~/.xsh-z2-2c92eebef/.../verification/xsh and xsht, target 2c92eebef

Native-test witnesses were staged under tests/ so that Rust xsht discovers them. The witness files are under .work/tmp/w/. Exit and output pairs come from those runs; the exe path is shown as <exe>.

## Demonstrated defects

### 1. [high] A failed `run` inside a Result-returning proc is fatal in zxsh; Rust returns Err to the caller
- **Where:** apps/zxsh/src/eval.zig:6212-6220 builds `observed_error` only for `.worker_fault`, `.assertion` and `.propagated` (ordinary). `.command` and `.process` fall to `else => null`, so `routeFailure` (eval.zig:6387-6398) treats them as fatal. `recoverable` (6165-6176) does handle them.
- **Rust rule:** src/runtime/run.rs:13-23, `RunErrorBoundary::propagates`. A failed plain or status run propagates as Err out of the Result boundary.
- **Witness:**
  ```
  proc f() -> Result[Unit] {
    run false
    Ok()
  }
  match f() { Ok(_) => print "ok"; Err(e) => print "err" }
  ```
- **Rust:** exit 0, prints `err`.
- **zxsh:** exit 3, prints "err: `false` exited 1 ... call path: 1. proc f".
- **Other forms that differ the same way:**
  - `let r = f()`
  - `f() is Err(_)`
  - `f()?` inside another Result proc. Rust prints "err `false` exited with status 1 / cwd / argv: false".
  - `run.text false`
  - all of the above inside with, cd or env scopes and under defer
- **Forms that work:** `fail "x"` and `g()?`.
- **Related:** `proc f() { run false }` is not inferred fallible. zxsh gives check.pattern-type, while Rust prints "err".
- **Origin:** the code predates the base (f8237148/78ba24fb). It still breaks Z3's "Result conditions / typed-error propagation" scope for run forms.

### 2. [high] The raw command-word scanner accepts bytes that Rust's lexer rejects
- **Where:** apps/zxsh/src/parser.zig:3350-3360. The `else =>` arm appends any byte to the word. `isWordEnd` is at parser.zig:6259-6264.
- **Rust rule:** src/syntax/lexer.rs:320-345. A byte outside the token set is lex.unexpected-character. Line continuation is at lexer.rs:360-395.
- **Witnesses** (in every case Rust exits 2 and zxsh exits 0 and prints the text):

| Witness | Rust error |
|---|---|
| `run echo a^b`, `print a^b`, `print a ^ b` | lex.unexpected-character at `^` |
| `run echo ~`, `run echo ~/x`, `print ~` | lex.unexpected-character |
| `run echo a\b`, `print a\b` | "a `\` continues a command only as the last character of its line" |
| `run echo héllo` | lex error at 1:11 |
| `run echo =x` | parse.expected-command-arg |

- **Origin:** the scanner predates the base (706c61e6) and was modified in 4b078925. Z3 routes every run form through it.

### 3. [high] Inside brackets or call arguments, zxsh ends run-form words at `]` and `)`; Rust does not
- **Where:** apps/zxsh/src/parser.zig:3335-3336 and 3346. The word breaks when `run_capture_head != null and bracket_depth > 0`. This came in with Z3 commits b2ba446b and d00ec437.
- **Rust rule:** a run form's words run to the end of the line, so the bracket is never closed (parser parse.expected-token).
- **Witnesses:**

| Source | Rust | zxsh |
|---|---|---|
| `let xs = [run.text echo a]` then `print ${xs.len()}` | exit 2, parse.expected-token "expected `]` after list" at 2:1 | exit 0, prints `1` |
| `[run.status true, run.status false]` | exit 2 | exit 0 |
| `print ${ok(run.status true)}` | exit 2, parse.expected-token at 2:28 | exit 0, prints `true` |
| `[x for x in [1, 2] if run.status true]` | exit 2 | exit 0, prints `2` |

- `(run.status true)` matches in both.

### 4. [high] zxsh accepts interpolation in expression strings
- **Where:** no rule exists. An rg for a parse.expr-string-interpolation equivalent in apps/zxsh/src finds nothing. This predates the base.
- **Rust rule:** src/syntax/parser/expr.rs:1657-1676, ParseExprStringInterpolation when `flags.has_interpolation`.
- **Witness:** `let s = "a ${1}"` then `print $s`.
- **Rust:** exit 2, parse.expr-string-interpolation at 1:9.
- **zxsh:** exit 0, prints `a ${1}`.
- **Also differs:** in call arguments and lists, and in `fail "x ${1}"`, where zxsh exits 3 with "validation: x ${1}".

### 5. [high] Match-arm alias `as _` is accepted
- **Where:** apps/zxsh/src/parser.zig:1666, `if (!self.isIdent("_")) alias = ...`, which silently drops `_`. It predates the base (d1f5fea5). The other pattern path (parser.zig:2380) correctly emits parse.pattern-alias-name, and the `if let` path refuses as unsupported.
- **Rust rule:** src/syntax/parser/pattern.rs:270, ParsePatternAliasName.
- **Witness:** `let v: Int? = 1` then `match v { 1 as _ => print "a"; else => print "b" }`.
- **Rust:** exit 2, parse.pattern-alias-name at 2:16.
- **zxsh:** exit 0, prints `a`.

### 6. [medium] A non-block `fail` match arm in a Unit-typed tail is rejected
- **Where:** apps/zxsh/src/check.zig:9059 (checkMatchArm), `if (expected) |want| return self.checkArgType(expression, want, .branch_value)`.
- **Rust rule:** `fail` diverges and satisfies any arm type. Rust accepts and runs these witnesses.
- **Witness:**
  ```
  proc g() {
    let r: Result[Int] = Ok(1)
    match r { Ok(c) => fail "code"; Err(e) => fail "y" }
  }
  g()
  ```
- **Rust:** exit 3, "validation: code".
- **zxsh:** exit 2, check.type-mismatch "expected Unit, found Result[<unknown>, Error]" at 3:22 and 3:45.
- **Other failing forms:**
  - the scalar match `match x { 1 => fail "one"; else => fail "other" }`
  - the mixed form `Ok(c) => print "ok"; Err(e) => fail "y"` (Rust exits 0 and prints "ok")
  - the same forms inside `test t { ... }` (Rust 0, zxsh 2). This rejects the whole test file.
- **Impact:** three Rust test files contain `=> fail `: tests/xsh/fail.xsh, tests/xsh/stdlib/source_locks.xsh and tests/xsh/parser-diagnostics.xsh.

### 7. [medium] Nested mixed value-if, and value tails after `return`, are rejected
- **Where:** apps/zxsh/src/check.zig, `isValueIf` at 25136-25155 and `ifValueExpected` at 18360-18424 (unsupported at 18405).
- **Witness 1:** `pure f(n: Int) -> Int { if n > 0 { if n > 5 { return 1 } else { 2 } } else { 3 } }`
  - Rust: exit 0, prints "1 2 3".
  - zxsh: exit 2, check.ignored-result at 1:65 and 1:78, plus check.missing-return.
- **Witness 2:** `pure f(flag: Bool) -> Int { if flag { return 1; 5 } else { 6 } }`
  - Rust: exit 0, prints `1`.
  - zxsh: exit 2, check.ignored-result at 1:49.
- **Weakened test:** the tests.zig test "a value conditional with no completing branch is named as unsupported" was changed from asserting `diagnostics[0]` to "any diagnostic". That change hides two spurious check.ignored-result errors on the same source. Rust accepts that source and prints 1, so the refusal is also a gap rather than a correct rejection.

### 8. [medium] `process.run` with a missing executable differs, and a changed test encodes zxsh's order
- **Where:** apps/zxsh/src/tests.zig:7763-7767, test `redirection_failure` (changed in 6ffb3b29). It uses `p"/bin/true"`, which does not exist on macOS. The test therefore encodes zxsh's order: the redirect is opened before the executable is looked up.
- **Rust rule:** src/runtime/process.rs:4345-4348 (`validate_executable`, not-found) and 4769-4773 (`missing_executable`, "executable not found: {target:?}").
- **Rust xsht on that test:** fails with Err "executable not found: \"/bin/true\"".
- **With `p"/bin/sh"`:** both binaries give "No such file or directory (os error 2)". The old assertion also failed under Rust test mode.
- **Script mode, missing executable plus an unopenable redirect:** Rust returns Ok(status) whose exit_code is Err "status was not an exit" (src/runtime/eval/lowered_ops.rs:2422). zxsh returns Err "No such file or directory (os error 2)".
- **xsht mode, missing executable with or without a bad redirect:** Rust gives Err "executable not found: \"/does-not-exist\"". zxsh gives Ok(non-exit) or ENOENT. The unchanged `missing` test at tests.zig:7748 relies on this divergence too.
- **Fix:** use /bin/sh in `redirection_failure`, and match Rust's lookup-first order.

### 9. [medium] Wrong diagnostic codes or locations
- `proc f() -> Int { print "x" }`: Rust gives check.type-mismatch at 1:19; zxsh gives check.missing-return at 1:17. The same happens with `-> Result[Int]`. (Rust: src/sema/check/stmt.rs:4912-4919)
- `pure f() -> Int { let h = spawn run true; 1 }`: Rust gives check.pure-run, "`spawn` forms are not allowed" (src/sema/check/expr.rs:620). zxsh gives check.pure-command plus check.try-context.
- Line continuation without a space: Rust gives lex.unexpected-character; zxsh gives parse.line-continuation.
- `fs.mkdir`: Rust gives check.removed-fs-function; zxsh gives check.unknown-module-api.
- check.match-value-exhaustive (Rust: src/sema/check/pattern.rs:1272):
  - Scalar match at a function tail: Rust reports at the subject (1:31), zxsh at `match` (1:25).
  - Enum match: Rust reports the whole match (3:9), zxsh the subject (3:15).

## Supported risks

1. **[medium] A nested `xsht check` that partly rests on a refusal is counted as passed.**
   - Since 7f5830b8, refusals from a nested `xsht check` are recorded only when every failure is unsupported.
   - The self-test control check-preparation-mixed_files (apps/zxsh/parity/cases/bpoz202/check-preparation.xsh) expects 'passed' for `xsht check lookup.xsh invalid.xsh`. Here zxsh refused lookup.xsh (dns.lookup), and invalid.xsh's real type error supplies the exit 2.
   - Such a test enters the passing ratchet even though half its subject was never checked.
   - This is inconsistent with nested script runs, where a mixed outcome counts as refused (2a91dae9).
   - captured_differences does not replay nested `xsht check`.
2. **[medium] Refusals where Rust rejects score 'unsupported', not 'differ'.**
   - Affected: env-scope-migration, `run.textual`, duplicate run option, with-else-handler, and the `as` errors.
   - judge() never checks the reference exit status, so a construct Rust rejects can stay "unsupported" indefinitely instead of failing. This is pre-existing.
3. **[medium] Structural comparison misses message text and span ends.** This hides the divergences listed in risk 6. That is by design, but Z3 added many new messages.
4. **[low] Verifier gaps for process calls.**
   - apps/zxsh/src/verify.zig:2001: `.wait_timeout` checks args.len, args[1] (a duration) and an optional result. It does not check that args[0] is a List[ProcessHandle], or the payload's record shape.
   - verify.zig:2000: `.signal` checks only that the result is a record, not its fields.
   - The verifier is otherwise exhaustive over the new ops.
5. **[low] Two refusal tests in tests.zig use constructs Rust rejects, so they codify missed rejections.**
   - The replacement case in "capitalized patterns on Any" uses `B =>` on a payload variant. Rust gives check.pattern-capitalized-binding; zxsh refuses as unsupported.
   - `atomically {}` is used as a refusal example, but in Rust it is parse.expected-expression, not an accepted construct.
6. **[low] Message and span text differences** (not visible to the parity runner):
   - the not-found runtime message lacks `: "name"`
   - the with-resource message
   - the `as` label
   - the inferred-variant message
   - `.Count` vs `Count` in the arity message
   - spawn and wait types printed as Result[..., Error] instead of ProcessError
   - the assert span end (13 vs 12 characters)

## Gate honesty
- `python3 -I scripts/zxsh-parity.py --self-test` with the Rust reference and zxsht native: exit 0, "all 111 controls produced their expected verdicts".
- **Not covered by controls:**
  - xsht-trace mode: no control checks that a differing trace summary is 'differ', or covers a missing trace tool.
  - Inheritance of the preparation-observation fd through a non-zxsh intermediary or a grandchild process.
  - The pre-existing 'failed' heuristic (`'err[zxsh.unsupported]' in detail` becomes unsupported).
- **Checked and sound:**
  - file_rejected "unsupported" is emitted only at preparation (main_xsht.zig runFile 563-680).
  - An unfinished file becomes 'rejected', and timed_out becomes 'differ'.
  - A preparation refusal always yields unsupported, never passed.
  - Trace comparison got stricter.
  - The sweep ignores xsht-trace cases.
  - Provenance (source_state/run_class) controls hold.
  - Native tools map xsht/xsh to zxsht/zxsh.
- **Ratchet:** the files were not regenerated in Z3. Only 303f533f touched progress: frontier 4933 to 4930, passing +17, as the roadmap status declares.

## Changed tests.zig assertions, checked against Rust
- **Env scope tail (410d9f4a/47166c37):** the "stale assertion" claim is correct. Rust exits 2 with a single check.type-mismatch at 2:3, "expected Int, found Result[Unit, Error]". The new assertion matches and is stronger.
- **Also match Rust:**
  - cli GNU status 256 code and message
  - dynamic GNU status 125 and stderr
  - enum wire display "wire" and check.display-conversion
  - non-text message F.B/G.Only
  - Unit data and `!=` assertion output
  - typed Result map iteration and check.try-error
  - glob argv-conversion and pure-effect
  - module try-block (Rust now accepts)
  - `Err("x")` fresh hole
  - multiple `with` bindings
  - value-branch early return
  - Unit bare statements
  - typed assert-false check.try-error
- **Legitimate refusal replacements** (Rust accepts): negative-Result pure, `Err(Err("x"))`, Unit in records, `run printf @g`, `run.stream --text`.
- **Weakened or wrong:** the value-conditional test (defect 7) and `redirection_failure` (defect 8).

## Pins and closing sets
`git diff 657625fc..29819665 -- apps/zxsh/compat/pins.json apps/zxsh/compat/inventory 'apps/zxsh/compat/progress/*.closing.txt'` is empty. Under compat, only frontier.tsv and passing.txt changed.

## Areas checked and found sound
- Scopes as values (cd, env and `with` values), nested env restore, and break/continue/return through scopes and defer ordering all match Rust.
- Guards and Result conditions in procs match Rust, except for run failures (defect 1).
- Target-typed variants match Rust.
- spawn: kind and shape checks, wait-target, and wait in pure match Rust.
- Glob literals match Rust: basic, sorted, hidden, dot-dir, `**`, char class, escape, symlink loop, inside cd, interpolated, bad pattern, typed List[Str].
- Redirections and quoting in run forms match Rust when the executable exists.
- The accept-policy checks match Rust.
- The verifier switch is exhaustive, and each new op (register_hook through time_millis, verify.zig 765-2269) has a shape check, apart from risk 4.
- The zxsht trace refusal path matches on check errors and refuses execution as unsupported.

## Not covered
- lower.zig rules in depth.
- How `within` and `retry` interact with run failures.
- Linux behaviour.
- The full selection, the native sweep and the gates (prohibited).
- Rust source citations for completion typing. That was checked against the Rust binary only.
- Base-vs-head attribution for defects 1, 4, 5, 6 and 7, because no base binary was built. Blame puts the code for 1, 2, 4 and 5 before the base; defect 3 is Z3.
