proc parse_options(argv: List[Str]) [error] {
  let options = cli.parse(argv, {jobs: {kind: "Int", default: 4}, verbose: {kind: "Bool", default: false}}, command: "runner")?
  print $options.jobs
}
proc main(...argv: List[Str]) [error] {
  parse_options(argv)?
}
