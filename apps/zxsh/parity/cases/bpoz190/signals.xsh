# Origin: XSH tests/xsh/stdlib/process_prims.xsh, blocking named signals.
let command = process.command_argv(p"/bin/sh", ["sh", "-c", "kill -USR1 $$; printf 'blocked\\n'"])
let environment: Map[Str, Str] = {}
unix.exec_env(command, environment, block_signals: [" sigusr1 "])?
