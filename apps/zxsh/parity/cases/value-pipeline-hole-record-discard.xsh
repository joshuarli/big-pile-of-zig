type Row = {name: Str}
pure read(row: Row) -> Any { if "version" in row { let _ = row.version; "ok" } else { "absent" } }
let rich = {name: "x", version: 7}
let row: Row = rich
let _ = read(row)
print "ok"
