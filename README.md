# big-pile-of-zig

A maintained, offline Zig 0.17.1 monorepo consolidating the Baskingspot ecosystem
(`baskingspot/bs` is out of scope).

Start with:

```
./zig version
./zig build check
./zig build test-unit
VERIFY_EXECUTION=native ./zig build verify
```

`./zig` extracts the bundled compiler into `.work/toolchain/`; it never falls back
to a system Zig and never downloads at build time. `verify` requires an explicit
execution attestation — `VERIFY_EXECUTION=native` on an ordinary native host,
`emulated` under Rosetta or another translator — and runs every required offline
gate, including a fresh relocated checkout with a failing external `zig`
sentinel and an isolated external-consumer build.

Key references:

- [Architecture and dependency graph](docs/architecture.md)
- [Commands and verified results](docs/commands.md)
- [Test accounting and dispositions](docs/testing.md)
- [External consumer packages](docs/consumer-export.md)
- [Toolchain and launcher](docs/toolchain.md)
- [Lint dogfooding](docs/lint.md)
- [Provenance and immutable commits](docs/provenance.md)
- [Remaining blockers](work/tickets)
- [Roadmap: XSH prerequisite campaign](docs/roadmap.md)
