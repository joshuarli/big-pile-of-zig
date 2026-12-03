test test_private_pure_inference_pattern_captures_do_not_create_recursive_dependencies { |ctx|
  for source in [
    "pure selected(outcome: Result[Int]) { if let Ok(selected) = outcome { selected + 1 } else { 0 } }\n",
    "pure selected(outcome: Result[Int]) { let value = if let Ok(selected) = outcome { selected + 1 } else { 0 }; value }\n",
    "pure selected(outcome: Result[Int]) { var value = 0; while let Ok(selected) = outcome { value += selected; break }; value }\n",
    "pure recovered(outcome: Result[Str]) { outcome ?? { |recovered| recovered.message } }\n",
  ] {
    let accepted = test.expect(ctx, source, status: 0)?
    assert accepted.stderr == "", f"{source}: {accepted.stderr}"
  }

  test.expect(
    ctx,
    "pure selected(outcome: Result[Int]) { if let Ok(selected) = selected(outcome) { selected } else { 0 } }\n",
    status: 2,
    stderr: ["[check.type-mismatch]"],
  )?
  let recursive = test.expect(
    ctx,
    "pure selected(outcome: Result[Int]) { if let Ok(selected) = outcome { selected } else { selected(outcome) } }\n",
    status: 0,
  )?
  assert recursive.stderr == "", recursive.stderr
}
