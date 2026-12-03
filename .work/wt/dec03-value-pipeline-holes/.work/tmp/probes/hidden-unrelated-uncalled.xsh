error Trouble = Bad
type Row = {name: Str}
pure read(row: Row) -> Any { if "version" in row { row.version } else { null } }
let rich = {name: "x", version: Trouble.Bad()}
let typed: Row = rich
assert typed.name == "x"
let safe_rich = {name: "y", version: 7}
let safe: Row = safe_rich
assert safe.name == "y"
