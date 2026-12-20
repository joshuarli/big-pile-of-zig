test flag { assert env.get("ZXSH_FRONTIER_FAILURES") is Err(_) }
test child_flag { |ctx| test.expect(ctx, "assert env.get(\"ZXSH_FRONTIER_FAILURES\") is Err(_)", status: 0)? }
test assertion { assert false }
test compare { test.eq(1, 2)? }
test output { |ctx| test.expect(ctx, "print 1", status: 0, stdout: ["not here"])? }
test status { |ctx| test.expect(ctx, "print \"err[zxsh.unsupported]: quoted\"", status: 1)? }
test missing { let _ = p"absent-file".read_text()? }
test command { run zxsh-does-not-exist }
test caught { |ctx|
  assert test.expect(ctx, "exit 1", status: 0) is Err(_)
  assert false
}
test nested { |ctx| let _ = test.run_script(ctx, "let r = rx\"(?i)a{100001}\"\n")? }
test failed { error.fail("err[zxsh.unsupported]: quoted")? }
test skip { test.skip("not here")? }
