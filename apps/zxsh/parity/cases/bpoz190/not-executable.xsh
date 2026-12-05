# Origin: XSH unix.exec_env executable resolution of an existing non-executable file.
p"plain-file".write("plain data")
p"plain-file".chmod(0o644)?
let command = process.command_argv(p"./plain-file", ["plain-file"])
let environment: Map[Str, Str] = {}
let result = unix.exec_env(command, environment)
if let Err(failure) = result { print (failure.message) }
result?
