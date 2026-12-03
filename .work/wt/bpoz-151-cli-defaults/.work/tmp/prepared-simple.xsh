const defaults = {jobs: 4, delay: 20ms, verbose: false, tags: [1, 2]}
cli main(jobs = defaults.jobs + 1, delay = defaults.delay, verbose = defaults.verbose, tags = defaults.tags) [] {
  print $jobs $delay $verbose
}
