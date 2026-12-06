# Origin: BPOZ-255, XSH 2c92eebef: a proc with no declared return whose
# tail is a test assertion returns its Result[Unit], so it needs no error
# effect and the caller sees the failure.
proc parse_failed(r: Result[Int]) [] {
  test.error_kind(r, "parse-int")
}

proc equal_after_print(left: Int, right: Int) [io] {
  print "comparing"
  test.eq(left, right)
}

proc holds(condition: Bool) [] {
  test.ok(condition)
}

proc differ(left: Str, right: Str) [] {
  test.ne(left, right)
}

test test_kind_matches { |ctx|
  parse_failed("x".parse_int())
}

test test_kind_mismatch_returns_the_failure { |ctx|
  let outcome = parse_failed("1".parse_int())
  assert outcome is Err(_)
}

test test_equal_tail { |ctx|
  equal_after_print(2, 2)
  let outcome = equal_after_print(2, 3)
  assert outcome is Err(_)
}

test test_ok_and_ne_tails { |ctx|
  holds(true)
  differ("a", "b")
  assert holds(false) is Err(_)
  assert differ("a", "a") is Err(_)
}
