let opts = cli.applet(["--b"], {a: {kind: "Str", repeated: true}, b: {kind: "Bool", conflicts: "a"}})?
let values: List[Str] = opts.a
assert values == []
