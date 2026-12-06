# test.linux_fake reads its settings in key order and rejects unknown keys,
# values that are not Str, Int or Path, and a file_project outside u32.
test t1_unknown_key_is_rejected { |ctx|
  match test.linux_fake(ctx, {dry_run: "1", log: "x"}) {
    Ok(_) => assert false, "an unknown setting was accepted"
    Err(failure) => {
      test.error_kind(failure, "test-linux-fake")
      print (failure.message)
    }
  }
  assert false, "show the output"
}

test t2_value_types_are_checked { |ctx|
  for result in [test.linux_fake(ctx, {log: true}), test.linux_fake(ctx, {sysctl_value: 1.5}), test.linux_fake(ctx, {root_device: ["a"]})] {
    match result {
      Ok(_) => assert false, "a setting of the wrong type was accepted"
      Err(failure) => {
        test.error_kind(failure, "test-linux-fake")
        print (failure.message)
      }
    }
  }
  assert false, "show the output"
}

test t3_first_bad_key_in_order_is_reported { |ctx|
  match test.linux_fake(ctx, {zzz: "1", file_project: "4294967296", aaa: true}) {
    Ok(_) => assert false, "bad settings were accepted"
    Err(failure) => print (failure.message)
  }
  assert false, "show the output"
}

test t4_file_project_must_fit_u32 { |ctx|
  for value in ["4294967296", "-1", "1_0", "", "abc"] {
    match test.linux_fake(ctx, {file_project: value}) {
      Ok(_) => print (f"accepted {value}")
      Err(failure) => print (f"{value}: {failure.message}")
    }
  }
  test.linux_fake(ctx, {file_project: "+42"})?
  print (linux.file_project(p"x")?)
  assert false, "show the output"
}

test t5_accepted_values_take_effect { |ctx|
  test.linux_fake(ctx, {file_attrs_flags: 16, file_version: "9", file_project: 4294967295})?
  let attrs = linux.file_attrs(p"seed")?
  print (json.encode(attrs)?)
  print (linux.file_version(p"seed")?)
  print (linux.file_project(p"seed")?)
  assert false, "show the output"
}

test t6_a_rejected_call_keeps_the_installed_fake { |ctx|
  test.linux_fake(ctx, {file_attrs_flags: 32})?
  let _ = test.linux_fake(ctx, {bogus: 1})
  print (linux.file_attrs(p"seed")?.append_only)
  assert false, "show the output"
}

test t7_empty_settings_install_defaults { |ctx|
  test.linux_fake(ctx)?
  print (linux.file_attrs(p"seed")?.flags)
  print (linux.file_version(p"seed")?)
  print (linux.file_project(p"seed")?)
  assert false, "show the output"
}
