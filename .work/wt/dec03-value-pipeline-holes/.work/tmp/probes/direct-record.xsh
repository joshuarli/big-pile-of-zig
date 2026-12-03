type Row = {name: Str}
pure read(row: Row) -> Any { if "version" in row { row.version } else { null } }
