let opts = cli.applet(["--a", "x", "--b"], {a: {kind: "Str", repeated: true}, b: {kind: "Bool", conflicts: "a"}})?
let values: List[Str] = opts.a
