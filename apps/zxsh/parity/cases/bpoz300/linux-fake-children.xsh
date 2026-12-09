# A fake installed by test.linux_fake also serves the scripts the test runs
# through test.run_script, test.run_xsh and test.expect.
test t1_run_script_sees_the_fake { |ctx|
  let root = test.temp_dir(ctx, name: "fake")?
  let log = fp"{root}/linux.jsonl"
  test.linux_fake(ctx, {log: log, file_attrs_flags: 16})?
  let result = test.run_script(ctx, "print (linux.file_attrs(p\"seed\")?.immutable)\nprint (args[1])", ["one", "two"])?
  print (result.status)
  print (result.stdout)
  print (result.stderr)
  print (log.read_text()?)
  assert false, "show the output"
}

test t2_run_xsh_and_expect_see_the_fake { |ctx|
  test.linux_fake(ctx, {file_version: 12})?
  let a = test.run_xsh(ctx, "print (linux.file_version(p\"x\")?)")?
  print (a.stdout)
  let b = test.expect(ctx, "print (linux.file_project(p\"x\")?)", 0, stdout: ["0"])?
  print (b.stdout)
  assert false, "show the output"
}

test t3_a_child_without_a_fake_reaches_the_platform { |ctx|
  let result = test.run_script(ctx, "print (linux.file_version(p\"x\")?)")?
  print (result.status)
  print (result.stdout)
  assert false, "show the output"
}

test t4_a_child_log_failure_is_reported { |ctx|
  let root = test.temp_dir(ctx, name: "fake")?
  test.linux_fake(ctx, {log: root})?
  let failed = test.run_script(ctx, "let _ = linux.chroot(p\"/\")")?
  print (failed.success)
  print ("linux-fake-log" in failed.stderr)
  assert false, "show the output"
}

test t5_a_bad_version_setting_fails_the_child { |ctx|
  test.linux_fake(ctx, {file_version: "x"})?
  let failed = test.run_script(ctx, "print (linux.file_version(p\"x\")?)")?
  print (failed.status)
  print ("linux-file-version" in failed.stderr)
  assert false, "show the output"
}
