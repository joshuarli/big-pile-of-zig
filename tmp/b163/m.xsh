let opts = cli.applet(["-a", "x", "-b"], {a: {form: "-a V", repeated: true}, b: {form: "-b", default: false}})?
let values: List[Str] = opts.a
print ${values.len()}
