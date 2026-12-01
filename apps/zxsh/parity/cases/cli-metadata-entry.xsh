const HELP = "custom help"
cli main(input: Str, count: Int = 1) with {name: "runner", help: HELP, parameters: {input: {form: "FILE"}, count: {form: "-c --count N"}}} {
  print $input $count
}
