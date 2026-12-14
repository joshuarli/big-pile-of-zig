p"child".mkdir()?
cd (p"child") {
  let plan = process.command_argv(p"/bin/echo", ["echo", "hi"], stdout: p"out.txt")
  let replacement: Map[Str, Str] = {}
  unix.exec_env(plan, replacement)?
}
