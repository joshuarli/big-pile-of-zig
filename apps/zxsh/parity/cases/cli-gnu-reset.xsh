# Origin: src/modules/cli.rs, ArgParseState::set_option_value at 2c92eebef
const schema = {
  gnu: {},
  tags: {form: "-t", kind: "List[Bool]", flag: true},
  value: {form: "-n N", kind: "Int", required: true},
  clear: {form: "-c", default: false, conflicts: ["tags", "value"]},
  quit: {form: "-q", default: false, stop: true},
}
print ${json.encode(cli.parse(args, schema)?)?}
