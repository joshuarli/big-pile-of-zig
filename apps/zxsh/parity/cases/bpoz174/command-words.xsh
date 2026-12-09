let trailer = ["three", "four"]
let first = process.command_argv(p"/bin/echo", ["child", p"one", "two", @trailer])
let child = spawn first?
let _ = process.wait_timeout([child], 1s)?
let second = process.command_argv(p"/bin/echo", [p"child", "five", p"six"])
let _ = process.run(second)?
