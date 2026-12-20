test fake_group { |ctx|
  let dir = test.temp_dir(ctx)?
  let log = fp"{dir}/calls"
  test.unix_fake(ctx, {log: log})
  test.error_kind(unix.kill_process_group(0, ""), "pid-range")?
  unix.kill_process_group(2147483648, " TERM ")?
  let text = log.read_text()?
  assert "kill_process_group" in text
  assert "2147483648" in text
  assert " TERM " in text
}

