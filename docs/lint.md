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

## Rules

The gate runs every rule ziglint has: `ziglint --list-rules` names them and
`ziglint --explain Z0xx` says why each exists. A rule that the gate cannot
require is deleted, not kept as an option.

| Rules | What they catch |
| --- | --- |
| Z003 | source that does not parse; no ignore comment suppresses it |
| Z007 Z013 Z037 | duplicate and unused imports, unused private declarations |
| Z011 | any use of a declaration that the pinned std, or the tree, documents as deprecated |
| Z039 | operators that Zig 0.18 no longer orders, such as `a orelse b == c` and `x << 1 \| y` |
| Z025 Z026 | `catch \|err\| return err`, `catch {}`, and a deferred `flush() catch {}`, which cuts output short |
| Z012 Z015 | public signatures that name a type the caller cannot |
| Z005 Z009 Z010 Z014 Z016 Z018 Z027 Z030 Z031 Z034 | names, redundant types and casts, compound asserts, instance access to declarations, `deinit` that leaves a usable value, literal print arguments |

A package that does not meet a rule yet lists it as `lint_debt` in
`build/catalog.zig`, and lint skips that rule for that package alone. Today
seven packages owe some: `extract`, `posix-regex`, `process`, `regex`, `ssh`,
`stdx` and `zxsh`. Delete an entry with the last finding; a new package gets
none. See what is left with, for example:

```sh
./zig build lint # builds the linter as well
ziglint --only Z011 apps/zxsh/src
```

`ziglint --fix --only Z039` adds the parentheses that keep the meaning 0.17
gives an expression. An exception on one line is
`// ziglint-ignore: Z0xx -- reason`. Formatting is deliberately not a gate.
Source-loading failures fail lint regardless of rule selection.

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
the linter and a deprecated std name under the library, then requires Z007 and
Z011 there and Z003 in a malformed file that tries to suppress it.
It removes the fixtures and checks that root lint passes again.
