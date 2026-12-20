const schema = {gnu: {}, brief: {form: "--brief", default: false}}
let full = cli.parse_full(["--brief"], schema)?
let short = cli.applet(["--brief"], schema)?
let parsed = cli.commands(["b", "x"], {b: {positionals: ["two"]}})?
print ${parsed.command} $short.brief $full.values.brief
