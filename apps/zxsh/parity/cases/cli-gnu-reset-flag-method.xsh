# Origin: src/modules/cli.rs, ArgParseState::set_option_value at 2c92eebef
let parsed = cli.parse(args, {gnu: {}, item: {form: "-t", kind: "List[Bool]", flag: true}, clear: {form: "-c", default: false, conflicts: "item"}})?
print ${json.encode(parsed.item)?}
print ${parsed.item.len()}
