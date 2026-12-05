# Origin: src/modules/cli/gnu.rs, Scan::finish and Scan::assign at 2c92eebef
const schema = {gnu: {}, need: {form: "--need", default: false, required: true}, flag: {form: "--flag", default: false, requires: "other"}, other: {form: "--other", default: false}, quit: {form: "--quit", stop: true, default: false}, one: {form: "ONE"}}
let parsed = cli.parse(args, schema)?
print ${parsed.quit}
