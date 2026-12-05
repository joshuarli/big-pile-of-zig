# Origin: src/modules/cli.rs, ArgParseState::set_option_value at 2c92eebef
proc value() [io] -> Str { print argument; "x" }
let parsed = cli.parse_full(args, {gnu: {}, item: {form: "-I VALUE", repeated: true}, clear: {form: "-c", default: false, conflicts: "item"}})?
let options = parsed.values.item
print ${json.encode(options)?}
print ${options.push(item: value()).join(",")}
print ${options.get(0)?}
