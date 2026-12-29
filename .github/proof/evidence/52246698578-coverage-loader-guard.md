# Correct coverage loader embedded-source guard

Exact future graph 4874d0894f0ccd8f36e209575541c275896757c2, actual run52246698578 job161568303436 failed to compile coverage_child_run.zig:70 and Coverage.zig:344 due to the obsolete `embedded_template` member.

Exact loader.zig blob586cf3fa9800fa39591e379b8624d15df79820b0 defines `File.embedded: ?Embedded = null` and Embedded = {template, sqlite}; appendEmbedded sets the actual enum for every embedded source. Source guards now reject **all non-null embedded sources** rather than referring to a nonexistent Boolean field. Existing checks for imports, source count, malformed/invalid UTF-8, loader diagnostics and dynamic image dispatch remain untouched. No unmeasured embedded source can be silently counted as a physical file.

Two source-token corrections only; subsequent exact graph build is needed before claiming native application parity. Current frozen reference proof, canonical pins and selection untouched.
