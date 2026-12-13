let command = process.command_argv("sh", ["sh", "-c", "echo service; echo error >&2"])
let child = unix.spawn_process_group_log(command, p"logs/output", notify: true)?
assert child.pid > 0 and child.notify_fd >= 0
unix.notify_close(child.notify_fd)?
let logger = process.command_argv("sh", ["sh", "-c", "cat > received"])
let pair = unix.spawn_logged_process_group(command, logger)?
assert pair.log_pid > 0 and pair.pid != pair.log_pid
for _ in range(200) {
  if p"received".exists()? and p"received".read_text()? == "service\nerror\n" and p"logs/output".read_text()? == "service\nerror\n" { break }
  time.sleep(5ms)?
}
assert p"logs/output".read_text()? == "service\nerror\n"
assert p"received".read_text()? == "service\nerror\n"
