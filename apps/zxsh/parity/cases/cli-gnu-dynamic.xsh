# Origin: tests/xsh/stdlib/cli_gnu.xsh at 2c92eebef
pure dynamic(value: Record) -> Record { value }
pure message(value: Result[Record]) -> Str {
  match value { Ok(_) => "ok", Err(failure) => failure.message }
}
print ${message(cli.applet([], dynamic({gnu: true})))}
print ${message(cli.applet([], dynamic({gnu: {status: 256}})))}
print ${message(cli.applet([], dynamic({gnu: {extra: true}})))}
print ${message(cli.applet([], dynamic({gnu: {unsupported: {ab: "x"}}})))}
print ${message(cli.applet([], dynamic({gnu: {unsupported: {"--x": 3}}})))}
let result = cli.parse_full(args, dynamic({gnu: {}, mode: {form: "-m --mode", flag: true, kind: "Str"}, tags: {form: "-I --tag S", repeated: true, deprecated: "old"}}))?
print ${json.encode(result)?}
