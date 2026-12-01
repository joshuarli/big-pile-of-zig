pure inspect(row: Record) -> Any { row["missing"] }
assert inspect({name: 3}) == 3
