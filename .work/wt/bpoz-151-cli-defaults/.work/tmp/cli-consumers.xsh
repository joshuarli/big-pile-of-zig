test test_default_parameters_cli_uses_checked_inferred_prepared_types { |ctx|
  let source = r"""const defaults = {jobs: 4, delay: 20ms, verbose: false, tags: [1, 2]}
cli main(jobs = defaults.jobs + 1, delay = defaults.delay, verbose = defaults.verbose, tags = defaults.tags) [] {
  let checked_jobs: Int = jobs
  let checked_delay: Duration = delay
  let checked_verbose: Bool = verbose
  let checked_tags: List[Int] = tags
  print $checked_jobs $checked_delay $checked_verbose ${[f"{tag}" for tag in checked_tags].join(",")}
}
"""
  let omitted = test.expect(ctx, source, status: 0)?
  assert omitted.stdout == """5 20ms false 1,2
"""
  let supplied = test.expect(ctx, source, status: 0, args: ["--jobs=9", "--delay=30ms", "--verbose", "--tags=3"])?
  assert supplied.stdout == """9 30ms true 1,2,3
"""
  test.expect(ctx, source, status: 0, stdout: ["Int, default: 5", "Duration, default: 20ms"], args: ["--help"])?
}

# A computed default of a `cli main` option runs after the arguments are
# parsed, and only when the option was not given. Help shows its source text
# and runs nothing.
test test_default_parameters_cli_computes_a_default_only_when_the_option_is_omitted { |ctx|
  let source = r"""proc runtime_default() [io] -> Int { print DEFAULT_EXECUTED; 4 }
cli main(jobs = runtime_default()) [io] { print BODY_EXECUTED }
"""
  let omitted = test.expect(ctx, source, status: 0, args: [])?
  assert omitted.stdout == "DEFAULT_EXECUTED\nBODY_EXECUTED\n"

  let given = test.expect(ctx, source, status: 0, args: ["--jobs=9"])?
  assert given.stdout == "BODY_EXECUTED\n"

  let help = test.expect(ctx, source, status: 0, stdout: ["default: runtime_default()"], args: ["--help"])?
  assert "EXECUTED" not in help.stdout, help.stdout
}

