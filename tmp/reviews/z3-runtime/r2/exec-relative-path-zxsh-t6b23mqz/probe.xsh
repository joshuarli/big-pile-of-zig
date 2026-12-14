p"sub".mkdir()?
p"sub/hello".write("#!/bin/sh\necho selected relative path\n")?
p"sub/hello".chmod(0o755)?
cd (p"sub") {
  let plan = process.command_argv(p"./hello", ["hello"])
  let replacement: Map[Str, Str] = {}
  unix.exec_env(plan, replacement)?
}
