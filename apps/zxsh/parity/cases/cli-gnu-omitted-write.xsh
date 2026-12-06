# Origin: src/modules/cli/gnu.rs, stop before operand assignment at 2c92eebef
const schema = {gnu: {}, quit: {form: "-q", default: false, stop: true}, one: {form: "ONE"}}
var parsed = cli.parse(args, schema)?
parsed.one = "later"
print ${json.encode(parsed)?}
