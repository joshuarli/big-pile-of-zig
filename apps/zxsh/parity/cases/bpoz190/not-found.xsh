# Origin: XSH unix.exec_env executable resolution with the replacement PATH.
let command = process.command_argv("sh", ["sh"], env: {PATH: "/bin:/usr/bin"})
let environment: Map[Str, Str] = {}
let result = unix.exec_env(command, environment)
if let Err(failure) = result { print (failure.message) }
result?
