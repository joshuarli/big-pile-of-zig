test test_empty {}

test test_message {
  assert true, "not evaluated"
}

test test_failure {
  fail "coverage boundary"
}
