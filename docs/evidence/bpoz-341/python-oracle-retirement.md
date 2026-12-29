# BPOZ-341 Python oracle retirement

Prepared against exact integrated predecessor
`fe029b59d81c135c7fe1119ddf5acb331f6fc94e` (#240).
This is a retirement-only change: wait for #240 to merge with native and
aggregate qualification before opening the follow-up PR. The follow-up
must pass its normal source CI before closing the ticket; this receipt does
not claim that unexecuted successor CI passed.

## Caller census

A full tracked-file grep of ancestor `f95f0d4047e7d72aabe1813d836346b7701e498c`
looked for all seven Python basenames/extensions and module import forms.
The complete Git compare through #240 is 38 commits, 95 changed paths; all
50 changed nonhistorical paths were read at the exact predecessor and
searched for the same names, imports and stale state wording. The only
remaining executable references are between the seven files being removed.
Their current source blobs are:

| Retired file (under `tests/gates/linux/`) | Exact predecessor blob |
| --- | --- |
| `capabilities.py` | `d48473ef63e0225bc19d9aa269d0f47193036ad3` |
| `probe.py` | `02bb72e48343a497404894ab023c9c46bc4710a0` |
| `qualification_image.py` | `b3691cdd8023c937d65340c28b0bf3b4079c6f89` |
| `test_qualification_image.py` | `ca71ad30e770489bd678043100f2b98d7c267d91` |
| `check_record.py` | `723930429f5318201558a6e2787c9145744fbbac` |
| `check_sharded_record.py` | `cc8d92b02699b26514314e33aa838a7c2c0c2ef7` |
| `test_check_sharded_record.py` | `10a53993fbe46647650caa689ef6537819d0417e` |

All image load/save, direct/OCI isolation and capability consumers, and
single/sharded record validation route to the actual maintained XSH
helpers. The anonymous AF_UNIX socketpair is checked independently by the
existing Zig isolation consumer, not replaced by the named-stream probe.
The former test oracle behaviors are maintained in
`test_check_record.xsh` (93), `test_check_sharded_record.xsh` (53 + six actual
native artifact controls) and `test_qualification_image.xsh` (21), as
recorded in [oracle-suite-equivalence.md](oracle-suite-equivalence.md).
The production sharded checker and actual shard validation are unchanged.

The former classifier witness mentioned `check_record.py` only as a
path string; it now names `check_record.xsh`. Maintained command and migration
docs now distinguish the live XSH entrypoints from the historical record-checker
experiment. The old real-file comparison harness remains retrievable from
its exact historical commit, not a current command. TODO BPOZ-341 remains
open pending this deletion candidate and is deliberately unchanged.
Historical evidence under docs/evidence, previous Git revisions and the
unrelated CPython TLS/drift fixtures are retained.

## Actual classifier control

Exact Buildlib v0.16.1 commit
`c15befa75a744f5b6f6e3b48de2b0691a8894096` was materialized in private
scratch, using its actual `ci-filter/run`, bootstrap, runtime lock and
`ci_filter.xsh` blobs. Its pinned native x86-64 XSH executable
`88bad0d59cdda37b04ee8ba4f6c0cccbb165cc59` was downloaded directly, checked
at 32,240,512 bytes and SHA-256
`20b5d5536a6cb688aaba0efe5d5adfe7e552b29a70aa2622bc300efd42e238f8`;
startup succeeded. The actual candidate classifier test script blob
`fdb778d0664964c17e91e01078dee583e878547b`, SHA-256
`e4f7c60471fa298fd67f8cb19a3ca72fe0ce7b2257af8b4b3d6ffd619db29b22`,
and unchanged table blob `c8a974e65637fff239f71f42029c0e0bf569ea59`
were executed with the real pinned classifier and isolated environment:

- `sh -n` succeeded; all 34 actual path controls passed, status 0 and stdout
  `test-table: ok` (SHA-256
  `8c60a8aae3519418340b2477860a2a78603e349ad31d48144147808ea1332375`).
- CI without `CI_FILTER`: status 2, empty stdout, exact missing-filter diagnostic.
- Outside CI without `CI_FILTER`: status 0, explicit skip notice.
- Real classifier on all seven deleted paths plus the new XSH witness and
  test script returned `code=true`, `groups={"code":true}`.

All XSH implementation edits are header comments only. No workflow, gate
invocation, fixture, executable helper body, donor lock, TLS/drift source,
or existing historical evidence changes. No new native build or CI run was
triggered for this isolated successor.
