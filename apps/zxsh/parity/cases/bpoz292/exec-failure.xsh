let command = process.command_argv(p"/definitely-not-an-executable-bpoz292", ["missing"])
let result = unix.exec(command)
if let Err(failure) = result { print (failure.message) }
result?
