# Third party

`aho-corasick` is MIT. See `LICENSE`. These pieces shaped it.

## Rust `aho-corasick`

The API shape comes from BurntSushi's Rust crate: a `Match` with a pattern id
and a span, the three `MatchKind` variants, and the method names `find`,
`find_iter`, `find_overlapping_iter`, `replace_all`, and
`which_overlapping_matches`. The small-set SIMD prefilter also follows the
crate's `packed` module and Slim Teddy design: eight bucket bits selected by
low- and high-nibble table lookups over one to three fingerprint bytes. No
code is copied. The crate is Unlicense or MIT.

## Rust `memchr`

The one-, two-, and three-initial-byte prefilter tiers follow BurntSushi's
Rust `memchr` crate: compare a SIMD chunk with each needle, reduce the result
to a lane bitmask, and let the automaton verify each candidate. No code is
copied. The crate is Unlicense or MIT.
