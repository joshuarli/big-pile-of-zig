p"child".mkdir()?
p"child/marker".write("inner")?
cd (p"child") {
  let plan = process.command_argv(p"/bin/cat", ["cat", "marker"])
  let replacement: Map[Str, Str] = {}
  unix.exec_env(plan, replacement)?
}
