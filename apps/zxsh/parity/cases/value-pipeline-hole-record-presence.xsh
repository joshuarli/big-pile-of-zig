type Row = {name: Str}
pure project(value: Any) -> Any { value }
pure version(row: Row) -> Any { if "version" in row { row.version |> project(_) } else { null } }
let rich = {name: "present", version: 7}
let row: Row = rich
assert version(row) == 7
assert version({name: "absent"}) == null
pure version_not(row: Row) -> Any { if "version" not in row { null } else { row.version |> project(_) } }
assert version_not(row) == 7
assert version_not({name: "absent"}) == null
