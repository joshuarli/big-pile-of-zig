type Options = {jobs: Int, verbose: Bool}
proc main(...argv: List[Str]) [error] {
  let {jobs, verbose}: Options = cli.parse(argv, {jobs: {kind: "Int", default: 4, help: "Int, default: 4"}, verbose: {kind: "Bool", default: false, help: "Bool, default: false"}})?
  let shown = Options(jobs:, verbose:)
  print $shown.jobs $shown.verbose
}
