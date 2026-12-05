# Origin: src/modules/cli.rs, ArgParseState::set_option_value at 2c92eebef
let parsed = cli.parse_full(args, {gnu: {}, item: {form: "-I VALUE", repeated: true}, clear: {form: "-c", default: false, conflicts: "item"}})?
print ${json.encode(parsed)?}
