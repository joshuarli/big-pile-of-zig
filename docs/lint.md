# Lint dogfooding

`./zig build lint` builds `ziglint` from `tools/ziglint/src` in this tree and uses
that binary to check maintained first-party source. The linter's build does not
depend on a successful lint run, so there is no bootstrap cycle.

## Scope

Maintained production source is linted: `build.zig`, `build/`, `tests/`, and the `src/` tree of
every cataloged library, tool and app (`zzdoc` keeps its sources at its root). Excluded by policy:

- `vendor/` (immutable third-party code),
- generated docs and `zig-out/`,
- benchmark, test-fixture and site subtrees that contain deliberately invalid
  Zig snippets used by docgen/ziglint tests,
- upstream brand assets (deleted, see `docs/provenance.md`).

## Rule baseline

The imported upstream sources carry conventions that the house style flags
(524 line-length findings, plus deprecation and test-idiom findings). The required
gate uses a curated rule set that the maintained tree satisfies today:

`Z002 Z005 Z007 Z010 Z014 Z015 Z017 Z018 Z022 Z025 Z026 Z027 Z029 Z030 Z031 Z034`

These cover duplicate imports, malformed declarations and structural mistakes.
The remaining rules stay available through `ziglint --only Z0xx` for incremental
cleanup; disabling them in the gate is a documented migration exception, not a
claim that the code follows every rule. Formatting is deliberately not a gate.
Parse errors (Z003) and source-loading failures fail lint regardless of rule
selection or suppression.

## Compiler discovery

`ziglint` no longer searches `PATH` for `zig`. Its build passes `b.graph.zig_exe`
as a `build_options` value, and discovery runs that exact executable with the
matching standard library. `zigdoc` uses the same mechanism. This is exercised by
`offline-check`, which puts a failing `zig` sentinel first on `PATH`.

Root lint passes named imports from the configured build graph to ziglint.
A mapping applies inside the importing module's source directory. If modules
with the same source scope use an alias for different roots, ziglint leaves
that alias unresolved.

## Wiring proof

`./zig build lint-proof` places duplicate-import fixtures under a library and
the linter, then requires Z007 in both and Z003 in a standalone malformed file.
It removes the fixtures and checks that root lint passes again.
