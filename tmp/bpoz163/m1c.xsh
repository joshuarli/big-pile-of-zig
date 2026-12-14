let opts = cli.applet(["-a", "x", "-b"], {a: {form: "-a V", repeated: true}, b: {form: "-b", conflicts: "a"}})?
assert opts.a.len() == 0
