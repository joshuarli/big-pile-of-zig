# BPOZ-17: explicitly retained deinit postconditions

Source-only overlay `0dbae98e20c889ac00005228f892232b45619850`, based on `9decd4a6cbade1e78235ef3d85b0fccfa15f2ba6`.
Apply this independently of the SSH and StdX cleanup branches; it adds only the
two scoped declaration-line explanations and a linter regression test.
No destructor body, test expectation, or public API changed.

The existing lint rule Z030 assumes every pointer-receiver deinit ends the
receiver's lifetime. Two actual tested public contracts differ:

- SSH SshzImpl.deinit leaves a defined terminal, scrubbed endpoint and allows
  repeated deinit. Existing scrub and deadline tests inspect cleared fields
  and call deinit repeatedly.
- StdX SizeClassPool.deinit resets the caller-owned backing and remains usable.
  The existing SizeClassPool test creates and destroys a block after the reset.

The previous exact scoped lint arms for each unannotated candidate each
reported exactly one generic Z030; there was no early-return, after-destroy
or deferred-after-destroy invalidation diagnostic masked by these comments.
The existing single-line, single-rule `ziglint-ignore: Z030` on the declaration
line names the specific contract/test. No range, wildcard or package-wide
ignore is introduced.

## Actual scoped controls

The retained ziglint binary from exact source
`d5d78f073c26db562b1b0c82d12f43aa2776ed2f` has SHA-256
`e78e339e68e398ce6a66841e0636e73072740b35d9e1ef50adf1fef043c67954`;
its pinned Zig 0.17.1 compiler payload tree SHA-256 is
`aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051`.

Applied each exact declaration-line overlay to the previously linted source
candidates:

| Scope | Before | After |
| --- | --- | --- |
| SSH, 28 files, source 6b7dba34 | 1 generic Z030 | exit 0, no findings |
| StdX, 98 files, source dc833b3b | 1 generic Z030 | exit 0, no findings |

Both use every rule, no CLI ignores, explicit pinned standard library,
no simple-lint fallback. Raw combined stdout/stderr SHA-256:

```text
83fe9ced25d57b99020707618e6090afc8e0f609ec55659b3ec6fbe77f038157  SSH before
f7eaacf6f6822bee3f53798c1ecc9b001d0c13e133e4d9285e262b26423c09fe  SSH after
95ee3535fd346e66dc6d2ad9eadf8e0ad91405669d1eca6045f5c34f5da605f0  StdX before
b949e0b1ca09b2c2edfebc8c85e31f25ec0625a81abae1f158ca26c2797cc0e5  StdX after
```

The executable synthetic control (the code embedded in the new Z030 regression
test) was separately linted with `--only Z030 --only Z031`. It reports three
Z030 findings: ordinary missing invalidation, invalidation after destruction,
deferred invalidation after destruction; plus one unrelated Z031 on the same
line as the annotated declaration. Exit 1, no fallback. A second actual
control used deprecated std.builtin.Endian on the annotated declaration's
signature; Z011 remained visible with the same three Z030 failures.
Raw fixture/lint-log SHA-256 pairs:

```text
5c1c284de35d5d7c7b1a8a7cd6d9435c61addec37b625c7368a4e6f75c5544fc  Z031 fixture
e4c12a8320b053a624da49b7544c5b2280a4f200d149953e8b458258a2227c17  Z031 log
03a476868b0788cf1d9081b02cb2e3e6d825845d28f4b6aa79681a5d60078e2a  Z011 fixture
d995e99f2995b4016da3d2b4b431fab5c0d5b9071f1f2098161f068c8d8d169c  Z011 log
```

The native linter unit suite and native library/peer/platform gates still need
their actual integrated run. The curated catalog stays untouched until then.

## Native focused linter unit qualification

The exact Linter source from this overlay and independent rationale-boundary
source `445f86cd52f7e71e1b72795c1bd8f9bbe2f7b5eb` combine to source blob
`bc4a2faca3963d9eea49503bded72d23ddd35e03`. All other sources and stdx
are exact baseline `9decd4a6cbade1e78235ef3d85b0fccfa15f2ba6`.
The pinned launcher verified Zig 0.17.1 payload before native execution:

```text
./zig test -target x86_64-linux-musl -O Debug \
  --test-filter "inline ignore" --test-filter "Z030" \
  --dep stdx -Mroot=tools/ziglint/src/Linter.zig -Mstdx=libs/stdx/src/root.zig
```

**40/40 tests passed**, including the new declaration-line contract test,
all selected lifetime-diagnostic controls, and prior ignore rules. Static
binary SHA-256 `c6eb4a38835c4246ea66178bc80b87f333a2ebf6080eae719e0cda94471c7626`;
log SHA-256 `fd934216b0f934e2d93f84912fcdb3bc97680eee27e6ecba741c2125d560c2c2`.
The full package and native library verification remain required.
