# Third-party notices

The engine in `vendor/musl-regex` is the `third_party/musl-regex` subtree of
`laputa-systems/xsh` at `88c37ad65c5261e6b0ca11ace62347496119a425`. It is
musl 1.2.5's regex implementation plus XSH's symbol-prefixing shim and
C-locale adapters. Provenance, license hash and included paths are recorded in
`provenance.json`.

- `vendor/musl-regex/COPYRIGHT` — musl's MIT license and contributor list.
- `vendor/musl-regex/regcomp.c`, `regexec.c`, `tre-mem.c` — TRE's permissive
  copyright and redistribution notice in each file header.
- `vendor/musl-regex/README.md` — XSH's description of the upstream edits.

The Zig sources in this package are first-party; they contain no donated code.
