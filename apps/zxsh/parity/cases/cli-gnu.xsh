# Origin: tests/xsh/stdlib/cli_gnu.xsh at 2c92eebef
const schema = {
  gnu: {prog: "demo", status: 125, unsupported: {"--selinux": "no contexts", "-Z": "no contexts"}},
  all: {form: "-a --all", default: false},
  almost: {form: "-A --almost-all", default: false},
  short: {form: "-1", default: false, conflicts: "verbose"},
  verbose: {form: "-v --verbose", default: false, conflicts: "short"},
  lines: {form: "-n --lines N", kind: "Int", numeric: true, default: 10},
  color: {form: "-C --color --colour[=WHEN]", default: "never", optional_default: "always"},
  ignore: {form: "-I --ignore PATTERN", repeated: true},
  version: {form: "-V --version", default: false, stop: true},
  paths: {form: "...FILE"},
}
let opts = cli.applet(args, schema)?
print ${opts.all} ${opts.almost} ${opts.short} ${opts.verbose} ${opts.lines} ${opts.color} ${opts.version}
for item in opts.ignore { print ignore $item }
for item in opts.paths { print path $item }
