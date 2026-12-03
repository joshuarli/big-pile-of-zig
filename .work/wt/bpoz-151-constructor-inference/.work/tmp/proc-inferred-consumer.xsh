test test_default_parameters_inferred_types_constrain_arguments_spreads_and_bodies { |ctx|
  let declaration = r"""const defaults = {jobs: 4, timeout: 30s}
proc build(jobs = defaults.jobs, timeout = defaults.timeout) -> Str { f"{jobs} {timeout}" }
"""
  let accepted = test.expect(
    ctx,
    declaration + r"""pure optional(jobs: Int? = defaults.jobs) -> Int { jobs ?? 0 }
let options = {jobs: 8, timeout: 5s}
print ${build()} ${build(...options)} ${build(timeout: 1s)} ${optional()} ${optional(null)}
""",
    status: 0,
  )?
  assert accepted.stdout == """4 30s 8 5s 4 1s 4 0
"""
  for source in [
    """let _ = build("many")
""",
    """let _ = build(null)
""",
    """let bad = {jobs: "8"}
let _ = build(...bad)
""",
    """pure render(timeout = defaults.timeout) -> Str { timeout }
""",
  ] {
    let rejected = test.run_script(ctx, declaration + source)?
    assert ! rejected.success, source
    assert "check.type-mismatch" in rejected.stderr, rejected.stderr
  }
}

