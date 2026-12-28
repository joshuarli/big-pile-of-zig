# Legacy Linux record checker migration (BPOZ-331)

Staged only: the original `check_record.py` remains authoritative and all
call sites are unchanged. This is distinct from `check_sharded_record.py`
and its integration machinery. The XSH version requires no new runtime
bootstrap or Python at execution.

Actual read-only development used the published Linux x86-64 product
`b29303014216eda9e3ec3625f37d1b89d9003c34`, authenticated by SHA-256
`4c98d578490d755316c8922bc7d582004b96dd26af490d204b3b36361b0b016f`.
Both the unchanged Python checker and the actual XSH code evaluated 74
payload fixtures in memory. 64 matched in exit decision and complete
message, including all ordinary valid inputs and expected field-type,
revision, compiler and count refusals. Ten actual CLI probes for usage,
environment and missing/lexically normalized paths also matched exactly
after replacing just the distinct program names in usage text.

The 10 payload divergences are intentionally **not** waived:

- Python accepts a duplicate revision key, a positive signed-i64 sum
  overflow, an out-of-i64 count, and an out-of-i64 unknown JSON field.
  XSH rejects those rather than making an acceptance claim from them.
- Five malformed JSON inputs and a nonstandard NaN count are refused by
  both, but report different parser/error messages.
- An extreme negative sum that cannot execute any profiles retains the
  Python refusal; ordinary signed negative count combinations retain
  legacy semantics.

To reproduce the complete strict comparison using real temporary
`results.json` files on a writable host, pass the already obtained and
authenticated release executable:

```sh
python3 -I tests/gates/linux/test_check_record_port.py "$XSH"
```

The migration test returns nonzero for any mismatch. It does not normalize
parser wording, bless stricter inputs, or silently switch the existing CI
entry points. The full filesystem driver itself remains unrun in the
read-only development environment. Before switching consumers, the owner
must decide whether to adopt the stricter JSON/checked-integer contract
and native diagnostic wording, or preserve the old domain exactly.

## Proposed admissible-record contract

At main `7abd9d1b`, `scripts/gate-linux.sh` supplies a Git HEAD revision,
pinned compiler, nonempty target, native/emulated execution and known
profile names. `tests/gates/linux/results.jq` creates each field once and
all execution/status counts are filtered array lengths: nonnegative and
bounded by the number of profiles. The producer cannot emit duplicate JSON
keys, overflowing profile counts or NaN counts. The CLI can request a profile
more than once; duplicate array entries are distinct from duplicate keys.
The existing gate separately rejects failed and unavailable profiles; this
legacy record checker is not a replacement for that decision or the
sharded-record consistency checker.

Recommend one explicit malformed-record contract shared with the sharded
checker: strict finite JSON with unique object keys and checked i64 integer
bounds (including separately produced capability counters), nonnegative
profile counts, and a positive executed count. A malformed record returns
1 with a stable checker/path prefix and actionable native parser detail;
CPython-specific line/column wording need not be the wire contract. Keep
valid canonical payloads and CLI behavior exactly compatible. These are
proposed constraints, not a changed production policy; coordinate with the
BPOZ-330 owner before switching or removing any caller.
