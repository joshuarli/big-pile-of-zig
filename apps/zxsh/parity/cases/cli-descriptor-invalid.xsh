const schema = {first: "Str", count: {kind: "Int", default: "x"}}
let _ = cli.parse([], schema)
