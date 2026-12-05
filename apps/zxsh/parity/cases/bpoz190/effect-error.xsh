# Origin: XSH's process effect requirement for unix.exec_env.
proc replace(command: Command, environment: Map[Str, Str]) [fs] {
  let _ = unix.exec_env(command, environment)
}
let command = process.command_argv(p"/bin/sh", ["sh"])
let environment: Map[Str, Str] = {}
replace(command, environment)
