test test_ctx_label_evaluates_once_and_failed_label_uses_only_enclosing_context { |ctx|
  let output = test.run_script(
    ctx,
    r"""proc label() -> Str { print "label"; "operation" }
ctx label() { print "body" }
ctx "enclosing" { ctx f"{"not an integer".parse_int()?}" { print "skipped" } }
""",
  )?
  assert ! output.success, output.stderr
  assert output.stdout == """label
body
"""
  assert "ctx: enclosing" in output.stderr
  assert "ctx: operation" not in output.stderr
}

test test_ctx_finishes_defers_before_contextualizing_primary_or_cleanup_failure { |ctx|
  let output = test.run_script(
    ctx,
    r"""ctx "region" {
  defer { print "cleanup" }
  error.fail("primary")?
}
""",
  )?
  assert ! output.success, output.stderr
  assert output.stdout == """cleanup
"""
  assert "primary (ctx: region)" in output.stderr
  let cleanup = test.run_script(
    ctx,
    r"""ctx "cleanup region" {
  defer { print "last" }
  defer { error.fail("cleanup failed")? }
  print "body"
}
""",
  )?
  assert ! cleanup.success, cleanup.stderr
  assert cleanup.stdout == """body
last
"""
  assert "cleanup failed (ctx: cleanup region)" in cleanup.stderr
}

test test_ctx_does_not_convert_abort_into_an_error { |ctx|
  let output = test.expect(
    ctx,
    r"""ctx "abort region" {
  defer { print "cleanup" }
  exit 17
}
""",
    status: 17,
  )?
  assert output.stdout == """cleanup
"""
  assert "ctx: abort region" not in output.stderr
}

test test_ctx_keeps_loop_transfers_and_value_evaluation_before_defers { |ctx|
  let output = test.expect(
    ctx,
    r"""var count = 0
for item in [1, 2, 3] {
  ctx "loop" {
    defer { print f"cleanup:{item}" }
    continue when item == 1
    break when item == 2
    count += item
  }
}
let value = ctx "value" { defer { print "value cleanup" }; 7 }
print $count $value
""",
    status: 0,
  )?
  assert output.stdout == """cleanup:1
cleanup:2
value cleanup
0 7
"""
}

test test_ctx_rejects_non_string_labels_and_keeps_assert_statements { |ctx|
  let wrong = test.run_script(
    ctx,
    """ctx 7 { print "skipped" }
""",
  )?
  assert ! wrong.success, wrong.stderr
  assert "check.type" in wrong.stderr
  let assertion = test.run_script(
    ctx,
    """ctx "assertion" { assert false }
""",
  )?
  assert ! assertion.success, assertion.stderr
  assert "AssertionError" in assertion.stderr
  assert "ctx: assertion" in assertion.stderr
  let value = ctx "predicate data" {
    false
  }
  assert ! value
}

test test_ctx_secondary_cleanup_diagnostics_keep_enclosing_region { |ctx|
  let output = test.run_script(
    ctx,
    r"""ctx "outer" { ctx "inner" {
  defer { error.fail("cleanup")? }
  error.fail("primary")?
} }
""",
  )?
  assert ! output.success, output.stderr
  assert "primary (ctx: inner) (ctx: outer)" in output.stderr
  assert "cleanup (ctx: inner) (ctx: outer)" in output.stderr
}

test test_ctx_callee_cleanup_failures_keep_callers_regions { |ctx|
  let output = test.run_script(
    ctx,
    r"""proc fail() [error] -> Result[Unit] {
  defer { error.fail("cleanup")? }
  return error.fail("primary")?
}
ctx "outer" { ctx "inner" { fail()? } }
""",
  )?
  assert ! output.success, output.stderr
  assert "primary (ctx: inner) (ctx: outer)" in output.stderr
  assert "cleanup (ctx: inner) (ctx: outer)" in output.stderr
}
