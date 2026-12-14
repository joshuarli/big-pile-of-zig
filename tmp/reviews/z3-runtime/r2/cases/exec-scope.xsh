p"child".mkdir()?
cd (p"child") {
  let plan = process.command_argv(p"/bin/sh", ["sh", "-c", "if test -d child; then echo outer; else echo inner; fi"])
  let replacement: Map[Str, Str] = {}
  unix.exec_env(plan, replacement)?
}
