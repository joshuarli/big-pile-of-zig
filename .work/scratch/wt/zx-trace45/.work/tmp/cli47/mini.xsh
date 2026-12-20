proc main(...argv: List[Str]) [error] {
  let options = cli.parse(argv, {jobs: {kind: "Int", default: 4}})?
  print $options.jobs
}
