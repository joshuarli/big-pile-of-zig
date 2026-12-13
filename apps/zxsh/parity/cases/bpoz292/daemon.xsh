let command = process.command_argv("sh", ["sh", "-c", "exit 23"])
let status = unix.daemon_start(command, ["HUP", "TERM"])?
assert status != null
if status != null { assert status.exited_with(23) }
let worker = process.command_argv("sh", ["sh", "-c", r"""eval "printf x >&$NOTIFY_FD" """])
assert unix.daemon_start(worker, [])? == null
