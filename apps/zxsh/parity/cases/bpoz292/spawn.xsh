let command = process.command_argv("sh", ["ignored", "-c", "exit 0"])
let child = unix.spawn_process_group(command)?
assert child.pid > 0 and child.detach and child.ignore_hup
assert child.command == "sh" and child.argv == ["ignored", "-c", "exit 0"]
assert child.notify_fd == -1 and ! child.new_session
unix.notify_close(child.notify_fd)?
let next = unix.spawn_process_group(command, notify: true, new_session: true)?
assert next.new_session and next.notify_fd >= 0
unix.notify_close(next.notify_fd)?
