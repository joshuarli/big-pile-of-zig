# Origin: BPOZ-183, XSH 2c92eebef crates/xsht/src/xsht/test.rs: a test that
# outlives its limit is canceled where its body stood and reported as a
# timeout, while the test beside it runs to the end.
test a_times_out { |ctx|
  test.timeout(ctx, 1950ms)
  print "started"
  time.sleep(10s)
}

test b_passes { |ctx|
  assert true
}
