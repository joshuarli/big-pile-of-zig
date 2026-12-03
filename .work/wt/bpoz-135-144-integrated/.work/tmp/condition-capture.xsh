test test_private_pure_inference_condition_and_fallback_capture_shadowing { |ctx|
  let result = test.run_script(
    ctx,
    """
pure selected(outcome: Result[Int]) { if let Ok(selected) = outcome { selected + 1 } else { 0 } }
pure expression(outcome: Result[Int]) { let value = if let Ok(expression) = outcome { expression + 1 } else { 0 }; value }
pure looped(outcome: Result[Int]) { var value = 0; while let Ok(looped) = outcome { value += looped; break }; value }
pure recovered(outcome: Result[Str]) { outcome ?? { |recovered| recovered.message } }
print selected(Ok(2)) expression(Ok(3)) looped(Ok(5)) recovered(Ok("ready"))
""",
    [],
    {},
    b"",
    "inferred-capture-shadowing.xsh",
  )?
  {
    let {success: assertion_condition, stderr: assertion_message, ..} = result
    assert assertion_condition, assertion_message
  }
  assert result.stdout == """3 4 5 ready
"""
}

