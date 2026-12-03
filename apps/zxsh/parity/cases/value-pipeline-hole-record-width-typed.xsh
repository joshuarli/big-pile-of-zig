error Trouble = Bad
type Row = {name: Str}
let rich = {name: "x", version: Trouble.Bad()}
let row: Row = rich
assert row.name == "x"
