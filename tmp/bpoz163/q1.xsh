let s = {a: {form: "-a V", repeated: true}, b: {form: "-b", default: false, conflicts: "a"}}
let none = cli.applet(["-b"], s)?
let before = cli.applet(["-a", "x"], s)?
let after = cli.applet(["-a", "x", "-b"], s)?
print ${none.a == null} ${before.a == null} ${after.a == null}
print ${before.a.require(List[Str])?.len()}
print ${none.a.require(List[Str])?.len()}
