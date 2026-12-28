use coverage_outer

test test_calls_outer {
  assert coverage_outer.probe(2) == 4
}
