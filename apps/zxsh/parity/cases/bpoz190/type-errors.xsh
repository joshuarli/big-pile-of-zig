# Origin: XSH tests/xsh/full-inference-bodies.xsh, unix.exec_env overload errors.
let command = process.command_argv(p"/bin/sh", ["sh"])
let environment: Map[Str, Str] = {}
let wrong: Map[Str, Int] = {NUMBER: 1}
let bad_command = unix.exec_env(1, environment)
let bad_environment = unix.exec_env(command, wrong)
let bad_argv0 = unix.exec_env(command, environment, argv0: false)
let bad_signals = unix.exec_env(command, environment, block_signals: "TERM")
let bad_record = unix.exec_env(command, {NAME: "value"})
let unchecked: Any = "name"
let bad_dynamic_argv0 = unix.exec_env(command, environment, argv0: unchecked)
