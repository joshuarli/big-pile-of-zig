# Exact native test identity leaf receipt

Source-only candidate `8376953b3e66f83503f5ffc987bea09e5886146d`, main_xsht blob `39045811593ad26b87084194f2a61171f8146469`, test_identity leaf `f14568476042d764f955331620079f11e5f675b0`, reused source.zig `060555f25856acf3a21b6f0733771bf4fb2c5168`. All materialized source bytes independently verified by git hash-object against the exact repository blob.

Actual pinned launcher Zig 0.17.1, x86_64-linux-musl ReleaseSafe, payload SHA-256 `aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051`.

```sh
./zig test test_identity.zig -O ReleaseSafe -target x86_64-linux-musl
./zig ast-check main_xsht.zig
./zig fmt --check test_identity.zig
```

All four tests passed (3 new identity controls and 1 existing source scalar control); both AST and leaf format returned 0. Exact test log SHA-256 `964e6ef198e1a74cb3210d6bb317a5442b00c83fd1c76523dfb1d84237f1e658`; empty AST/format logs SHA-256 `e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855`. No integrated application compile or coverage/performance claim. Future product must replay unchanged four actual selector/event tests and all protected IDs.
