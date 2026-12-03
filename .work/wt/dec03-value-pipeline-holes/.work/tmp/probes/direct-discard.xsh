type Row = {name: Str}
pure read(row: Row) -> Any { if "version" in row { let _ = row.version; "ok" } else { null } }
