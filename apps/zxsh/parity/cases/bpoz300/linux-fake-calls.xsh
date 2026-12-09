# Under test.linux_fake each served linux call answers fixed values and
# appends one JSON line to the log.
test t1_served_calls_answer_and_log { |ctx|
  let root = test.temp_dir(ctx, name: "fake")?
  let log = fp"{root}/nested/dir/linux.jsonl"
  test.linux_fake(ctx, {log: log, file_attrs_flags: 250111, file_version: 7, file_project: 3})?
  print (json.encode(linux.file_attrs(p"a \"quoted\"\npath")?)?)
  linux.set_file_attrs(p"rel/x", 4294967295)?
  print (linux.file_version(p"v")?)
  linux.set_file_version(p"v", 0)?
  print (linux.file_project(p"p")?)
  linux.set_file_project(p"p", 77)?
  print (json.encode(linux.partition_table(p"/dev/vdb")?)?)
  linux.write_partition_table(p"/dev/vdb", {label: "gpt"})?
  for file in linux.open_files()?.collect() + linux.open_files(pid: 9)?.collect() {
    print (f"{file.pid} {file.command} {file.fd} {file.fd_label} {file.access} {file.dev ?? -1} {file.type} {file.path} {file.inode} [{file.protocol}] [{file.local}] [{file.remote}]")
  }
  linux.chroot(p"/new/root")?
  print (log.read_text()?)
  assert false, "show the output"
}

test t2_validation_fails_before_logging { |ctx|
  let root = test.temp_dir(ctx, name: "fake")?
  let log = fp"{root}/linux.jsonl"
  test.linux_fake(ctx, {log: log})?
  for flags in [-1, 4294967296] {
    match linux.set_file_attrs(p"f", flags) {
      Ok(_) => assert false, "accepted"
      Err(failure) => {
      test.error_kind(failure, "linux-file-attrs")
      print (failure.message)
    }
    }
  }
  match linux.set_file_version(p"f", -1) {
    Ok(_) => assert false, "accepted"
    Err(failure) => {
      test.error_kind(failure, "linux-file-version")
      print (failure.message)
    }
  }
  match linux.set_file_project(p"f", 4294967296) {
    Ok(_) => assert false, "accepted"
    Err(failure) => {
      test.error_kind(failure, "linux-file-project")
      print (failure.message)
    }
  }
  print (log.exists()?)
  assert false, "show the output"
}

test t3_ipc_is_not_invented { |ctx|
  test.linux_fake(ctx, {})?
  for result in [linux.posix_semaphore_value(b"x"), linux.posix_message_queue_messages(b"/x")] {
    match result {
      Ok(_) => assert false, "invented"
      Err(failure) => {
      test.error_kind(failure, "linux-ipc-observation")
      print (failure.message)
    }
    }
  }
  match linux.system_v_semaphore_element(0, 0) {
    Ok(_) => assert false, "invented"
    Err(failure) => {
      test.error_kind(failure, "linux-ipc-observation")
      print (failure.message)
    }
  }
  assert false, "show the output"
}

test t4_bad_attrs_flags_setting_is_a_result_failure { |ctx|
  test.linux_fake(ctx, {file_attrs_flags: "x"})?
  match linux.file_attrs(p"f") {
    Ok(_) => assert false, "accepted"
    Err(failure) => {
      test.error_kind(failure, "linux-file-attrs")
      print (failure.message)
    }
  }
  test.linux_fake(ctx, {file_attrs_flags: 4294967296})?
  match linux.file_attrs(p"f") {
    Ok(_) => assert false, "accepted"
    Err(failure) => {
      test.error_kind(failure, "linux-file-attrs")
      print (failure.message)
    }
  }
  assert false, "show the output"
}

test t5_bad_version_setting_stops_the_test { |ctx|
  test.linux_fake(ctx, {file_version: "seven"})?
  let _ = linux.file_version(p"f")
  print ("not reached")
  assert false, "show the output"
}

test t6_an_int_project_setting_is_read { |ctx|
  test.linux_fake(ctx, {file_project: 5})?
  let _ = linux.file_project(p"f")
  print ("reached")
  assert false, "show the output"
}

test t7_log_into_a_directory_stops_the_test { |ctx|
  let root = test.temp_dir(ctx, name: "fake")?
  test.linux_fake(ctx, {log: root})?
  let _ = linux.chroot(p"/")
  print ("not reached")
  assert false, "show the output"
}

test t8_log_under_a_file_stops_the_test { |ctx|
  let root = test.temp_dir(ctx, name: "fake")?
  let blocker = fp"{root}/file"
  blocker.write("x")?
  test.linux_fake(ctx, {log: fp"{blocker}/log"})?
  let _ = linux.chroot(p"/")
  print ("not reached")
  assert false, "show the output"
}
