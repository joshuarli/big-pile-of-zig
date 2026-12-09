# Origin: BPOZ-183, XSH 2c92eebef crates/xsht/src/xsht/test.rs: `xsht test`
# runs a file's tests at once, so the slow first test finishes last, and
# reports each failure with its captured output after the results.
test a_slow_first { |ctx|
  time.sleep(1500ms)
  print "slow done"
}

test b_passes { |ctx|
  assert 1 + 1 == 2
}

test c_fails { |ctx|
  print "before the failure"
  test.eq(1, 2)?
}

test d_skipped { |ctx|
  test.skip("needs a fixture this case never has")
}

test e_passes { |ctx|
  assert "a" != "b"
}
