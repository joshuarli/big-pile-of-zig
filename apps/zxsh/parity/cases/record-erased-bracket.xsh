pure inspect(row: Record) -> Any { row["name"] }
assert inspect({name: 3}) == 3
