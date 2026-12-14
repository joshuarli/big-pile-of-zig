let trailer = ["three", "four"]
let script = "printf '%s\\n' \"$0 $*\""
let first = process.command_argv(p"/bin/sh", ["child", "-c", script, p"one", "two", @trailer])
let child = spawn first?
let _ = process.wait_timeout([child], 1s)?
let second = process.command_argv(p"/bin/sh", [p"child", "-c", script, "five", p"six"])
let _ = process.run(second)?
