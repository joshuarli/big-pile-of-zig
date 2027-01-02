# Changelog

All notable changes to aho-corasick are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added

- Small pattern sets now use a SIMD prefilter in `Matcher`, `Automaton`, and
  `Dfa`, including with `ascii_case_insensitive`; match results are unchanged.
  Set `Options.prefilter` to `false` to use the ordinary automaton loop.

## [0.1.0] - 2026-11-23

### Added

- `Matcher`, a comptime Aho-Corasick automaton, with `MatchKind`, overlapping
  iteration, `whichMatches`, `replaceAll`, and the raw state machine.
- `Automaton`, the runtime builder for the same tables, with `init` and
  `deinit`.
- `Dfa`, a dense runtime automaton that trades build time and memory for
  search speed.
- `ascii_case_insensitive`: ASCII case folding in both the patterns and the
  haystack, as a byte-class remap rather than extra trie branches.
- `acviz`, a developer tool that prints the automaton's stats, trie, Graphviz
  DOT, or a walk over a haystack (`just viz`).
- The `acviz` terminal view with libvaxis: browse the trie and step a haystack
  through it (`just viz <patterns> -f tui -t <text>`). The tool is a separate
  0.17 package under `tools/`.

### Changed

- The package needs Zig 0.17.0 or newer. Zig 0.16 is no longer supported.
