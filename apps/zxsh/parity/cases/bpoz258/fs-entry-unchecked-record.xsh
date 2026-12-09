# Origin: BPOZ-258, XSH 2c92eebef tests/xsh/stdlib/record.xsh:23-49: an unchecked Record passed where FsEntry or a declared record is expected is a dynamic boundary.
type Named = {name: Str}
proc named(entry: Named) -> Str {
  return entry.name
}
proc entry_name(entry: FsEntry) -> Str {
  return entry.name
}
let raw: Record = {name: "demo"}
print ${named(raw)}
print ${entry_name(raw)}
let e: FsEntry = raw
