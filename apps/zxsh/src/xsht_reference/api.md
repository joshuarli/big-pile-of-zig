# XSH API reference

The registry and standalone guides come from Linux xsht at the compatibility
target `6aa5a740ab1fb218bad6ec161c96edbfda9d99c8`. Use the reference binary
from the inventory procedure in `docs/commands.md` as `$xsht`. From this
directory, regenerate the files together.

```sh
"$xsht" api > api-intro.txt
"$xsht" api --format jsonl > api-intro.json
"$xsht" api summary > api-summary.txt
"$xsht" api summary --format jsonl > api-summary.json
"$xsht" api --format jsonl search:. \
  enum:archive enum:fs enum:net enum:sqlite enum:ssh \
  error:ProcessError error:NetError error:AssertionError error:CodecError \
  error:ArchiveError error:SshError error:SqliteError |
  jaq -sc '[.[].matches[]] | sort_by(.id)[]' > api.jsonl
jaq -s -e 'length == 1095 and (unique | length == 1095)' api.jsonl
```

Each searchable ID contains a dot. The 1,075 matches for `search:.` cover
the summary's entire queryable registry. The 13 enums and seven error
families are separate selectors in `crates/xsht/src/api.rs`. Check the
module prefixes and family names against `crates/xsh-registry/src/enums.rs`
and `errors.rs` when updating the pin. The final sort in Rust's `select`
orders all matches by ID, including search results. Four different constructors
share the ID `method.FsRoot.constructor`. The Zig reader preserves
that order and writes each compact item unchanged for JSONL.
