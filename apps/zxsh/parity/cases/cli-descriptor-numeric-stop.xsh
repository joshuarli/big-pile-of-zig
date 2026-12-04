const schema = {lines: {form: "-n --lines N", kind: "Int", default: 1, numeric: true}, version: {form: "--version", default: false, stop: true}, files: {form: "...FILE"}}
let parsed = cli.applet(["--version", "-n", "3", "tail"], schema)?
print ${parsed.version} ${parsed.lines} ${parsed.files.len()}
let strict = cli.parse(["--version", "--lines=4", "tail"], schema)?
print ${strict.version} ${strict.lines} ${strict.files[0]}
let digits = cli.applet(["-5"], schema)?
print ${digits.lines} ${digits.files[0]}
let unknown = cli.applet(["--version", "--nope"], schema)
let _ = unknown?
