# Origin: src/modules/cli/gnu.rs, Scan::finish at 2c92eebef
const schema = {gnu: {}, input: {form: "FILE", long: "input"}}
let opts = cli.parse(args, schema)?
print ${opts.input}
