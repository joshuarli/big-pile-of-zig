const defaults = {jobs: 4, delay: 20ms, verbose: false, tags: [1, 2]}
cli main(jobs = defaults.jobs + 1, delay = defaults.delay, verbose = defaults.verbose, tags = defaults.tags) [] {
  let checked_jobs: Int = jobs
  let checked_delay: Duration = delay
  let checked_verbose: Bool = verbose
  let checked_tags: List[Int] = tags
  print $checked_jobs $checked_delay $checked_verbose ${[f"{tag}" for tag in checked_tags].join(",")}
}
