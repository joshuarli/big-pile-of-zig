type Options = {jobs: Int, verbose: Bool}

cli main(jobs = 4, verbose = false) [error] {
  let shown = Options(jobs:, verbose:)
  print $shown.jobs $shown.verbose
}
