let opts = cli.applet(["-a", "x", "-b"], {a: {form: "-a V", repeated: true}, b: {form: "-b", default: false, conflicts: "a"}})?
let values: List[Str] = opts.a
print (values.join(","))
