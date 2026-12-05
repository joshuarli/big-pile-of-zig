# Origin: tests/xsh/stdlib/cli_gnu.xsh at 2c92eebef
const schema = {gnu: {permute: false}, verbose: {form: "-v", default: false}, first: {form: "N", kind: "Int"}, rest: {form: "...FILE"}}
let parsed = cli.parse_full(args, schema, command: "/bin/demo")?
print ${parsed.values.verbose} ${parsed.values.first} ${parsed.sources.get("first")?.require(Str)?}
for item in parsed.values.rest { print $item }
