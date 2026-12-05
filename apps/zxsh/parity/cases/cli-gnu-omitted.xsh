# Origin: src/modules/cli/gnu.rs, stop before operand assignment at 2c92eebef
const schema = {gnu: {}, quit: {form: "-q", default: false, stop: true}, one: {form: "ONE"}}
let parsed = cli.parse(args, schema)?
print ${json.encode(parsed)?}
match parsed.get("one") {
  Ok(value) => print $value
  Err(failure) => print ${failure.message}
}
print ${parsed.one}
