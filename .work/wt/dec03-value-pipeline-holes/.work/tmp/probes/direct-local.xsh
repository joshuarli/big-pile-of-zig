type Row = {name: Str}
pure read(row: Row) -> Any { if "version" in row { let x = row.version; x } else { null } }
