# BPOZ-336: docgen dependency-cut qualification

- Baseline: `fb9bca395a5b28b263c4e8b0976214c1878f8da9`
- Candidate: `1d945da03c59b59ef6e4c1a0c134a972ae52998c`
- Platform: native Linux x86-64; `x86_64-linux-musl`; ReleaseFast
- Launcher: exact BPOZ `./zig`; stable Zig 0.17.1 payload tree SHA-256
  `aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051`.
  Verified extracted compiler payload via the launcher's explicit candidate-prefix
  mode; not a bundled-archive reinstall test.
- Candidate was built without a `libs/stdx` directory. The package manifest,
  executable imports, and root graph remove one eager `docgen -> stdx` edge.
  The change is +18/−28 LOC, with no public API or exported stdx module change.

## Commands and outcome

Ran the pinned launcher by absolute path, with the docgen directory of each
arm as cwd and separate empty package-local cache and output directories.

```text
./zig build -j1 -Dtarget=x86_64-linux-musl -Doptimize=ReleaseFast --cache-dir LOCAL --prefix OUT
./zig build -j1 -Dtarget=x86_64-linux-musl -Doptimize=ReleaseFast --cache-dir LOCAL --prefix OUT test --summary all
./zig fmt --check tools/docgen/build.zig tools/docgen/build.zig.zon tools/docgen/src/main.zig
```

The second command ran on the candidate. All 5/5 build/test steps succeeded:
20 library tests + 8 CLI tests passed, 0 failed/skipped. Format passed. Both
executables are static ELF64 x86-64 and have no program interpreter.
The separate full repository/hosted matrix is not covered here.

## CLI parity

Each candidate exit code, stdout and stderr matched the baseline byte for
byte. Generated outputs were removed between arms and matched byte for byte
over the same input and output paths.

| Case | Exit | stdout bytes | stderr bytes |
| --- | ---: | ---: | ---: |
| help | 0 | 557 | 0 |
| version | 0 | 13 | 0 |
| missing root | 2 | 0 | 585 |
| missing root value | 2 | 0 | 587 |
| unknown flag | 2 | 0 | 593 |
| unexpected argument | 2 | 0 | 594 |
| unknown format | 2 | 0 | 616 |
| source absent | 1 | 0 | 84 |
| malformed source (long path, one diagnostic line) | 1 | 0 | 181 |
| unwritable output path | 1 | 0 | 82 |
| HTML | 0 | 83 | 0 |
| JSON | 0 | 81 | 0 |

```text
575cd717b7c34a183163d86057569f3354818c094fd05c672ddb7fdb99d4a065  index.html
e05e315e81bca7439737eb8805b117c8a0ae5a2cc6aa536b1e9ebdc688b5b081  api.json
```

Output failure still does not change the underlying command status: help with
stdout redirected to `/dev/full` exited 0 in both arms and an unknown flag
with stderr redirected to `/dev/full` exited 2 in both.

## Artifact observations

| Metric in bytes | Baseline | Candidate |
| --- | ---: | ---: |
| Unstripped on disk | 5,434,616 | 5,433,144 |
| ELF text | 663,237 | 663,677 |
| ELF data | 27,520 | 19,184 |
| ELF BSS | 307,204 | 306,756 |

A single ordered build pair with a shared warm compiler bootstrap observed
42.133s baseline and 28.401s candidate (38.725s and 27.329s user CPU).
The local package caches were fresh, but the pair is neither cold end to end
nor independently repeated. This is not evidence of a general speedup.
