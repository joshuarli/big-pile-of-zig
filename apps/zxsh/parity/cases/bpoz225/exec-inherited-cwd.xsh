p"marker".write("outer")?
let plan = process.command_argv(p"/bin/cat", ["cat", "marker"])
let replacement: Map[Str, Str] = {}
unix.exec_env(plan, replacement)?
