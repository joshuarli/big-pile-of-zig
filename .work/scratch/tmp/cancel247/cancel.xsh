on SIGINT [process] { exit 42 }
let script = r"""trap 'exit 0' INT
(sleep 1; echo escaped) &
kill -INT "$PPID"
wait
"""
let child = spawn process.command_argv("sh", ["sh", "-c", script])?
let _ = wait child?
