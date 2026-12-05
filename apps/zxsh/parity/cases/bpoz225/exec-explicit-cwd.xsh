p"child/sub/bin".mkdir()?
p"child/sub/marker".write("explicit")?
p"child/sub/bin/probe".write("#!/bin/sh\n/bin/cat marker\n")?
p"child/sub/bin/probe".chmod(0o755)?
cd (p"child") {
  let plan = process.command_argv("probe", ["probe"], cwd: p"sub", stdout: p"output")
  let replacement: Map[Str, Str] = {PATH: "bin"}
  unix.exec_env(plan, replacement)?
}
