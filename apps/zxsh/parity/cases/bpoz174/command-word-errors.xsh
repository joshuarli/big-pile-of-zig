let _ = process.command_argv(p"/bin/echo", [])
let _ = process.command_argv(p"/bin/echo", ["child", 42])
let values = [1, 2]
let _ = process.command_argv(p"/bin/echo", values)
let _ = process.command_argv(p"/bin/echo", argv: false)
proc test_one(x: Any, xs: List[Any]) [process] {
  let _ = process.command_argv(p"/bin/echo", [x])
  let _ = process.command_argv(p"/bin/echo", xs)
  let _ = process.command_argv(p"/bin/echo", x)
}
