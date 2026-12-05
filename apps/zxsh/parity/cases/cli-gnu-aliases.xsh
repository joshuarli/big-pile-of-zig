# Origin: tests/xsh/stdlib/cli_gnu.xsh at 2c92eebef
const schema = {
  gnu: {},
  moment: {form: "--time", default: false},
  style: {form: "--time-style WHEN", default: "short"},
  color: {form: "--color --colour[=WHEN]", default: "never", optional_default: "always"},
  switch: {form: "-h --help", default: false},
}
let opts = cli.parse(args, schema)?
print ${opts.moment} ${opts.style} ${opts.color} ${opts.switch}
