# Origin: src/modules/cli/gnu.rs, short and long option tables at 2c92eebef
pure dynamic(value: Record) -> Record { value }
pure message(result: Result[Record]) -> Str {
  match result { Ok(_) => "ok", Err(failure) => failure.message }
}
let duplicates = dynamic({gnu: {}, one: {form: "-a --all"}, two: {form: "-a --all"}})
print ${message(cli.applet([], duplicates))}
print ${message(cli.applet(["-z"], {gnu: {}}, command: "/bin/demo/./"))}
