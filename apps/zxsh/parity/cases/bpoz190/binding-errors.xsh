# Origin: XSH's standard API signatures for unix.exec_env.
let command = process.command_argv(p"/bin/sh", ["sh"])
let environment: Map[Str, Bytes] = {}
let missing = unix.exec_env(command)
let extra = unix.exec_env(command, environment, null, ["TERM"], false)
let unknown = unix.exec_env(command, environment, bogus: "sh")
let duplicate = unix.exec_env(command, environment, command: command)
let missing_slot = unix.exec_env(command, argv0: null)
